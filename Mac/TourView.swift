import SwiftUI

/// Tour inside the panel, shaped like Zoundry's WelcomeView:
/// a cover with "Take the Tour", then steps with an illustration and a card (dots, Skip, Next).
struct TourView: View {
    let onDismiss: () -> Void
    @State private var step = 0

    private struct Step {
        let title: String
        let description: String
    }

    private let steps: [Step] = [
        .init(title: "Pick this Mac on your iPhone",
              description: "Open Mando on your iPhone. On the same Wi-Fi, this Mac shows up on its own. Just tap it."),
        .init(title: "Can't find it? Use its IP",
              description: "If it doesn't show up, enter one of the addresses from this menu under Connect by IP. Click one to copy it."),
        .init(title: "Pair once with a code",
              description: "The first time, this Mac shows a 6-digit code to type on your iPhone, so nobody else can control it."),
        .init(title: "Use it away from home",
              description: "Turn on any VPN, like Tailscale or ZeroTier, on both. After connecting once at home, your iPhone finds this Mac on its own."),
        .init(title: "Always in the menu bar",
              description: "Open this menu from the cursor icon. It fills in while an iPhone is connected."),
    ]

    var body: some View {
        ZStack {
            if step == 0 {
                splashView
                    .transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    illustrationCard { illustration }
                    tooltipCard
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: step == 0)
    }

    // MARK: - Cover

    private var splashView: some View {
        VStack(spacing: 20) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            VStack(spacing: 6) {
                Text("Welcome to Mando")
                    .font(.title2)
                    .fontWeight(.bold)
                Text("Control this Mac from your iPhone")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button("Take the Tour") {
                withAnimation(.easeInOut(duration: 0.35)) { step = 1 }
            }
            .buttonStyle(.bordered)
        }
        .multilineTextAlignment(.center)
        .padding(28)
    }

    // MARK: - Illustrations

    @ViewBuilder
    private var illustration: some View {
        switch step {
        case 1:
            HStack(spacing: 10) {
                keycap(systemImage: "laptopcomputer", size: 44)
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
                keycap(systemImage: "iphone", size: 44)
            }
        case 3:
            HStack(spacing: 6) {
                ForEach(Array("482913".enumerated()), id: \.offset) { i, digit in
                    digitKey(String(digit))
                        .padding(.leading, i == 3 ? 8 : 0)
                }
            }
        case 2:
            VStack(spacing: 2) {
                addressMock("Local Network", "192.168.0.12", highlighted: true)
                addressMock("VPN", "10.8.0.2", highlighted: false)
            }
            .padding(6)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
            .frame(width: 230)
        case 4:
            HStack(spacing: 8) {
                targetPill(icon: "iphone", label: "iPhone", accent: false)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                targetPill(icon: "lock.shield", label: "Any VPN", accent: true)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                targetPill(icon: "laptopcomputer", label: "Mac", accent: false)
            }
        default:
            HStack(spacing: 14) {
                menuBarMock(active: false)
                Image(systemName: "arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                menuBarMock(active: true)
            }
        }
    }

    private func illustrationCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack { content() }
            .frame(maxWidth: .infinity)
            .frame(height: 150)
    }

    private func keycap(systemImage: String, size: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(.quaternary)
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .overlay(
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.42, weight: .medium))
                    .foregroundStyle(.primary)
            )
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1.5)
    }

    private func digitKey(_ digit: String) -> some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(.quaternary)
            .frame(width: 28, height: 34)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .overlay(
                Text(digit)
                    .font(.system(size: 16, weight: .semibold, design: .rounded).monospacedDigit())
            )
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1.5)
    }

    private func addressMock(_ network: String, _ ip: String, highlighted: Bool) -> some View {
        HStack {
            Text(network)
                .font(.system(size: 12))
            Spacer()
            Text(highlighted ? "Copied" : ip)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(highlighted ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 8))
    }

    private func targetPill(icon: String, label: String, accent: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .medium))
            Text(label)
                .font(.caption2)
                .fontWeight(accent ? .semibold : .regular)
        }
        .foregroundStyle(accent ? Color.accentColor : .secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Capsule().fill(accent ? AnyShapeStyle(Color.accentColor.opacity(0.15)) : AnyShapeStyle(.quaternary)))
    }

    /// A slice of menu bar with the Mando icon, idle or connected.
    private func menuBarMock(active: Bool) -> some View {
        HStack(spacing: 9) {
            Image(nsImage: mandoGlyph(height: 14, active: active))
                .foregroundStyle(.primary)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(active ? Color.primary.opacity(0.12) : .clear, in: .rect(cornerRadius: 5))
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary, in: Capsule())
    }

    // MARK: - Card

    private var tooltipCard: some View {
        let info = steps[step - 1]
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(info.title)
                    .font(.body)
                    .fontWeight(.semibold)
                Text(info.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                ForEach(0..<steps.count, id: \.self) { i in
                    Circle()
                        .fill(i == step - 1 ? Color.primary : Color.primary.opacity(0.25))
                        .frame(width: 5, height: 5)
                        .animation(.easeInOut(duration: 0.2), value: step)
                }
                Spacer()
                Button("Skip", action: onDismiss)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
                Button(step == steps.count ? "Get Started" : "Next") {
                    if step == steps.count {
                        onDismiss()
                    } else {
                        withAnimation(.easeInOut(duration: 0.25)) { step += 1 }
                    }
                }
                .buttonStyle(.bordered)
                .font(.subheadline)
            }
        }
        .padding(14)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.12), radius: 6, y: -2)
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .padding(.top, 4)
    }
}
