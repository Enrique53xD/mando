import SwiftUI

/// First-run walkthrough: "Skip" at the top, swipeable pages with an illustration that animates
/// when you reach it, page dots and a big button at the bottom.
struct OnboardingView: View {
    let onFinish: () -> Void
    @State private var page = 0

    private static let pageCount = 4
    private var isLast: Bool { page == Self.pageCount - 1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("Skip", action: onFinish)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .opacity(isLast ? 0 : 1)
                    .disabled(isLast)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            TabView(selection: $page) {
                ForEach(0..<Self.pageCount, id: \.self) { index in
                    OnboardingPage(index: index, isActive: page == index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .sensoryFeedback(.selection, trigger: page)

            VStack(spacing: 22) {
                PageDots(count: Self.pageCount, current: page)
                Button {
                    if isLast { onFinish() } else { withAnimation(.smooth) { page += 1 } }
                } label: {
                    Text(isLast ? "Get Started" : "Next")
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.interpolate)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 32)
        }
        .animation(.smooth, value: isLast)
    }
}

private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                    .frame(width: index == current ? 22 : 8, height: 8)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(current + 1) of \(count)")
    }
}

private struct OnboardingPage: View {
    let index: Int
    let isActive: Bool

    var body: some View {
        VStack(spacing: 28) {
            Spacer(minLength: 0)
            illustration
                .frame(height: 260)
            VStack(spacing: 10) {
                Text(title)
                    .font(.title.bold())
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 32)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var illustration: some View {
        switch index {
        case 0: WelcomeIllustration(isActive: isActive)
        case 1: TrackpadIllustration(isActive: isActive)
        case 2: CodeIllustration(isActive: isActive)
        default: ModesIllustration(isActive: isActive)
        }
    }

    private var title: String {
        switch index {
        case 0: "Welcome to Mando"
        case 1: "A trackpad in your pocket"
        case 2: "Pair once with a code"
        default: "Your whole Mac"
        }
    }

    private var message: String {
        switch index {
        case 0: "Control your Mac from your iPhone. You also need Mando on your Mac, from the Mac App Store or GitHub."
        case 1: "Move the pointer, tap to click and scroll with two fingers. Media keys and shortcuts are a swipe away."
        case 2: "The first time, your Mac shows a 6-digit code. Type it here so nobody else can control your Mac."
        default: "See its screen, use its terminals, or turn your iPhone into a gamepad."
        }
    }
}

// MARK: - Illustrations

/// The cursor from Mando's icon (same geometry as tools/draw-icon-logo.swift).
struct CursorShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width / 11.2, rect.height / 18.4)
        let raw: [(CGFloat, CGFloat)] = [(0, 0), (0, 16), (3.7, 12.6), (6.1, 18.4), (9.0, 17.2), (6.6, 11.6), (11.2, 11.6)]
        let pts = raw.map { CGPoint(x: rect.minX + $0.0 * unit, y: rect.minY + $0.1 * unit) }
        let r = 1.13 * unit
        let radii = [r * 1.3, r, r * 0.35, r * 0.9, r * 0.9, r * 0.35, r]
        var path = Path()
        path.move(to: CGPoint(x: (pts[6].x + pts[0].x) / 2, y: (pts[6].y + pts[0].y) / 2))
        for i in pts.indices {
            path.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: radii[i])
        }
        path.closeSubpath()
        return path
    }
}

private struct WelcomeIllustration: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 40, style: .continuous)
            .fill(.black)
            .frame(width: 180, height: 180)
            .overlay {
                CursorShape()
                    .fill(.white.gradient)
                    .frame(width: 66, height: 108)
                    .offset(x: 4)
            }
            .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            .scaleEffect(isActive || reduceMotion ? 1 : 0.6)
            .opacity(isActive || reduceMotion ? 1 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.6), value: isActive)
    }
}

/// A trackpad with a finger moving back and forth, and the cursor following it on the "screen" above.
private struct TrackpadIllustration: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            screen
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.quaternary)
                .frame(width: 210, height: 130)
                .overlay {
                    if isActive && !reduceMotion {
                        PhaseAnimator([false, true]) { right in
                            Circle()
                                .fill(.tint.opacity(0.35))
                                .frame(width: 34, height: 34)
                                .offset(x: right ? 50 : -50, y: right ? 16 : -12)
                        } animation: { _ in .easeInOut(duration: 1.2) }
                    }
                }
        }
        .opacity(isActive || reduceMotion ? 1 : 0)
        .animation(.smooth(duration: 0.4), value: isActive)
    }

    private var screen: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.quaternary.opacity(0.6))
            .frame(width: 210, height: 100)
            .overlay {
                if isActive && !reduceMotion {
                    PhaseAnimator([false, true]) { right in
                        CursorShape()
                            .fill(.primary)
                            .frame(width: 13, height: 21)
                            .offset(x: right ? 46 : -46, y: right ? 12 : -10)
                    } animation: { _ in .easeInOut(duration: 1.2) }
                } else {
                    CursorShape().fill(.primary).frame(width: 13, height: 21)
                }
            }
    }
}

/// The six code boxes fill in one by one when you reach the page.
private struct CodeIllustration: View {
    let isActive: Bool
    @State private var filled = 0
    private let digits = Array("482913")

    var body: some View {
        HStack(spacing: 8) {
            ForEach(digits.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 42, height: 54)
                    .overlay {
                        if i < filled {
                            Text(String(digits[i]))
                                .font(.system(size: 26, weight: .semibold, design: .rounded))
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.leading, i == 3 ? 10 : 0)
            }
        }
        .sensoryFeedback(.impact(flexibility: .soft), trigger: filled) { _, new in new > 0 }
        .task(id: isActive) {
            filled = 0
            guard isActive else { return }
            for i in 1...digits.count {
                try? await Task.sleep(for: .milliseconds(i == 1 ? 350 : 180))
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { filled = i }
            }
        }
    }
}

/// Screen, terminal and gamepad appearing one after another.
private struct ModesIllustration: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let modes = ["display", "apple.terminal", "gamecontroller"]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(modes.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 84, height: 84)
                    .overlay {
                        Image(systemName: modes[i])
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(.tint)
                    }
                    .scaleEffect(isActive || reduceMotion ? 1 : 0.6)
                    .opacity(isActive || reduceMotion ? 1 : 0)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.65).delay(Double(i) * 0.12),
                               value: isActive)
            }
        }
    }
}
