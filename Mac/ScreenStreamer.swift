import AppKit
import AVFoundation
import ScreenCaptureKit
import VideoToolbox

/// Captures a display with ScreenCaptureKit and encodes it to H.264 with the hardware encoder.
final class ScreenStreamer: NSObject, SCStreamOutput, SCStreamDelegate {
    /// Packed H.264 parameters (sent before each keyframe).
    var onFormat: ((Data) -> Void)?
    /// Encoded frame (AVCC) and whether it's a keyframe.
    var onFrame: ((Data, Bool) -> Void)?
    var onError: ((String) -> Void)?
    /// Mac audio already converted to the network format (WireAudio).
    var onAudio: ((Data) -> Void)?

    private(set) var displayID: CGDirectDisplayID = CGMainDisplayID()

    /// Long side of the video. 1920 looks sharp on the phone and fits comfortably on Wi-Fi.
    private let maxSide = 1920.0
    private let bitRate = 10_000_000

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "macremote.capture", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "macremote.audio", qos: .userInteractive)
    // Only touched inside `queue`.
    private var session: VTCompressionSession?
    private var lastBuffer: CVPixelBuffer?
    private var forceKey = false

    static func displays() async -> [DisplayInfo] {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return [] }
        let names = Dictionary(NSScreen.screens.compactMap { s in
            (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { ($0.uint32Value, s.localizedName) }
        }, uniquingKeysWith: { a, _ in a })
        return content.displays.map {
            DisplayInfo(id: $0.displayID, name: names[$0.displayID] ?? "Display", width: $0.width, height: $0.height)
        }
    }

    func start(display id: CGDirectDisplayID) async {
        await stop()
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
                onError?("No displays found.")
                return
            }
            displayID = display.displayID
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let scale = CGFloat(filter.pointPixelScale)
            let px = CGSize(width: filter.contentRect.width * scale, height: filter.contentRect.height * scale)
            let fit = min(1, maxSide / max(px.width, px.height))
            let width = Int(px.width * fit) & ~1, height = Int(px.height * fit) & ~1

            let cfg = SCStreamConfiguration()
            cfg.width = width
            cfg.height = height
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            cfg.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            cfg.showsCursor = false  // the phone draws its own cursor, without the video lag
            cfg.queueDepth = 5
            cfg.capturesAudio = true
            cfg.sampleRate = Int(WireAudio.sampleRate)
            cfg.channelCount = WireAudio.channels
            cfg.excludesCurrentProcessAudio = true

            try makeEncoder(width: width, height: height)
            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
            try await s.startCapture()
            stream = s
        } catch {
            onError?("Couldn't capture the screen. Turn on Screen Recording for Mando in System Settings and restart the app on the Mac.")
        }
    }

    func stop() async {
        if let s = stream {
            stream = nil
            try? await s.stopCapture()
        }
        queue.sync {
            if let session { VTCompressionSessionInvalidate(session) }
            session = nil
            lastBuffer = nil
        }
    }

    /// Forces a keyframe. A still screen produces no new frames, so it re-encodes the last one.
    func requestKeyFrame() {
        queue.async {
            self.forceKey = true
            if let pb = self.lastBuffer { self.encode(pb, pts: CMClockGetTime(CMClockGetHostTimeClock())) }
        }
    }

    // MARK: SCStreamOutput / SCStreamDelegate

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio {
            if let data = Self.pcm16(sb) { onAudio?(data) }
            return
        }
        guard type == .screen, sb.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pb = sb.imageBuffer else { return }
        lastBuffer = pb
        encode(pb, pts: sb.presentationTimeStamp)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onError?("Capture stopped: \(error.localizedDescription)")
    }

    // MARK: Audio

    /// Converts captured audio (float, usually non-interleaved) to interleaved stereo Int16.
    private static func pcm16(_ sb: CMSampleBuffer) -> Data? {
        guard sb.isValid, let desc = sb.formatDescription else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: desc)
        let frames = AVAudioFrameCount(sb.numSamples)
        guard frames > 0, format.commonFormat == .pcmFormatFloat32,
              let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        pcm.frameLength = frames
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames),
                                                           into: pcm.mutableAudioBufferList) == noErr,
              let ch = pcm.floatChannelData else { return nil }
        let n = Int(frames), channels = Int(format.channelCount), interleaved = format.isInterleaved
        var out = [Int16](repeating: 0, count: n * WireAudio.channels)
        for i in 0..<n {
            for c in 0..<WireAudio.channels {
                let src = min(c, channels - 1)  // mono: same channel on both sides
                let v = interleaved ? ch[0][i * channels + src] : ch[src][i]
                out[i * WireAudio.channels + c] = Int16(max(-1, min(1, v)) * 32767)
            }
        }
        return out.withUnsafeBytes { Data($0) }
    }

    // MARK: Encoder

    private func makeEncoder(width: Int, height: Int) throws {
        try queue.sync {
            var created: VTCompressionSession?
            let spec = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
            let status = VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height),
                                                    codecType: kCMVideoCodecType_H264, encoderSpecification: spec,
                                                    imageBufferAttributes: nil, compressedDataAllocator: nil,
                                                    outputCallback: nil, refcon: nil, compressionSessionOut: &created)
            guard status == noErr, let s = created else { throw NSError(domain: "VTCompression", code: Int(status)) }
            let props: [CFString: Any] = [
                kVTCompressionPropertyKey_RealTime: true,
                kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
                kVTCompressionPropertyKey_AllowFrameReordering: false,  // no B-frames: less latency
                kVTCompressionPropertyKey_ExpectedFrameRate: 60,
                kVTCompressionPropertyKey_AverageBitRate: bitRate,
                kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 4,
            ]
            for (k, v) in props { VTSessionSetProperty(s, key: k, value: v as CFTypeRef) }
            VTCompressionSessionPrepareToEncodeFrames(s)
            session = s
            forceKey = true
        }
    }

    private func encode(_ pb: CVPixelBuffer, pts: CMTime) {
        guard let session else { return }
        let frameProps = forceKey ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        forceKey = false
        VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: pts, duration: .invalid,
                                        frameProperties: frameProps, infoFlagsOut: nil) { [weak self] status, _, sb in
            guard status == noErr, let sb else { return }
            self?.output(sb)
        }
    }

    private func output(_ sb: CMSampleBuffer) {
        let attachments = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]])?.first
        let isKey = !((attachments?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
        if isKey, let fmt = sb.formatDescription {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: 0, parameterSetPointerOut: nil,
                                                               parameterSetSizeOut: nil, parameterSetCountOut: &count,
                                                               nalUnitHeaderLengthOut: nil)
            let sets: [Data] = (0..<count).compactMap { i in
                var ptr: UnsafePointer<UInt8>?
                var size = 0
                guard CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, parameterSetIndex: i, parameterSetPointerOut: &ptr,
                                                                         parameterSetSizeOut: &size, parameterSetCountOut: nil,
                                                                         nalUnitHeaderLengthOut: nil) == noErr,
                      let ptr else { return nil }
                return Data(bytes: ptr, count: size)
            }
            onFormat?(Wire.packParameterSets(sets))
        }
        guard let data = try? sb.dataBuffer?.dataBytes() else { return }
        onFrame?(data, isKey)
    }
}
