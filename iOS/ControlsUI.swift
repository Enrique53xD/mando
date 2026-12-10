import SwiftUI

/// Floating capsule over the remote screen: keyboard, mode, displays and a menu with more options.
struct FloatingControls: View {
    @EnvironmentObject private var link: PhoneLink
    @ObservedObject var controls: RemoteControls
    let toast: (String) -> Void
    let hide: () -> Void

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 4) {
                button("chevron.backward", "Back") { link.leaveImmersive() }
                Divider().frame(height: 28).padding(.horizontal, 2)
                button(controls.keyboard ? "keyboard.chevron.compact.down" : "keyboard", "Keyboard") {
                    controls.keyboard.toggle()
                }
                // The label names the mode in use.
                button(controls.trackpad ? "rectangle.and.hand.point.up.left" : "hand.tap",
                       controls.trackpad ? "Trackpad" : "Touch") {
                    controls.trackpad.toggle()
                    toast(controls.trackpad ? "Trackpad mode: drag to move the pointer" : "Touch mode: tap where you want to click")
                }
                if link.displays.count > 1 { displayMenu }
                moreMenu
                button("chevron.down", "Hide", action: hide)
            }
            .padding(5)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { item(symbol, label) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }

    /// Icon with its name below: the icons alone weren't clear.
    private func item(_ symbol: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(height: 22)
            Text(label).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(width: 52, height: 44)
        .contentShape(.rect)
    }

    private var displayMenu: some View {
        Menu {
            Picker("Display", selection: Binding(get: { link.currentDisplay }, set: { link.send(.selectDisplay($0)) })) {
                ForEach(link.displays) { d in
                    Text("\(d.name)  \(d.width)×\(d.height)").tag(d.id)
                }
            }
        } label: {
            item("display.2", "Displays")
        }
        .buttonStyle(.plain)
    }

    private var moreMenu: some View {
        // All in horizontal rows. The menu opens upward and puts the first items next to the button:
        // media and volume end up closest to the finger, disconnect at the very top.
        Menu {
            QuickActionsMenu()
        } label: {
            item("ellipsis", "More")
        }
        .buttonStyle(.plain)
    }
}

/// The remote screen's "…" menu: horizontal rows only. The menu opens upward and puts the first
/// items next to the finger.
struct QuickActionsMenu: View {
    @EnvironmentObject private var link: PhoneLink

    var body: some View {
        ControlGroup {
            Button("Previous", systemImage: "backward.fill") { link.send(.key(.previous)) }
            Button("Play/Pause", systemImage: "playpause.fill") { link.send(.key(.playPause)) }
            Button("Next", systemImage: "forward.fill") { link.send(.key(.next)) }
        }
        ControlGroup {
            Button("Vol −", systemImage: "speaker.minus.fill") { link.send(.key(.volumeDown)) }
            Button("Mute", systemImage: "speaker.slash.fill") { link.send(.key(.mute)) }
            Button("Vol +", systemImage: "speaker.plus.fill") { link.send(.key(.volumeUp)) }
        }
        ControlGroup {
            Button("Apps", systemImage: "square.on.square") { link.send(.shortcut(key: "tab", modifiers: [.command])) }
            Button("Search", systemImage: "magnifyingglass") { link.send(.shortcut(key: "space", modifiers: [.command])) }
            Button("Windows", systemImage: "rectangle.3.group") { link.send(.system(.missionControl)) }
        }
        ControlGroup {
            Button(link.audioOn ? "Sound On" : "Sound Off",
                   systemImage: link.audioOn ? "speaker.wave.2.fill" : "speaker.slash") { link.audioOn.toggle() }
            Button("Macs", systemImage: "desktopcomputer") { link.showingPicker = true }
            Button(link.extending ? "Remove Display" : "Extra Display",
                   // With the App Store edition of the Mac app it only explains why it isn't available.
                   systemImage: link.isStoreMac ? "info.circle" : link.extending ? "rectangle.badge.xmark" : "rectangle.badge.plus") { link.toggleExtending() }
        }
    }
}

/// Row of keys attached above the iPhone keyboard (only visible while typing).
struct KeyAccessoryBar: View {
    @ObservedObject var controls: RemoteControls
    let link: PhoneLink

    var body: some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Modifier.allCases, id: \.self) { m in
                        let on = controls.modifiers.contains(m)
                        key(Text(symbol(m)).font(.system(size: 18)), highlighted: on) {
                            if on { controls.modifiers.remove(m) } else { controls.modifiers.insert(m) }
                        }
                    }
                    Divider().frame(height: 24).padding(.horizontal, 2)
                    special("esc", .escape)
                    special("tab", .tab)
                    special(Image(systemName: "arrow.left"), .left)
                    special(Image(systemName: "arrow.up"), .up)
                    special(Image(systemName: "arrow.down"), .down)
                    special(Image(systemName: "arrow.right"), .right)
                    special(Image(systemName: "delete.right"), .forwardDelete)
                    special("home", .home)
                    special("end", .end)
                }
                .padding(.horizontal, 8)
            }
            key(Image(systemName: "keyboard.chevron.compact.down"), highlighted: false) { controls.keyboard = false }
                .padding(.trailing, 8)
        }
        .frame(height: 48)
        .background(.bar)
    }

    private func symbol(_ m: Modifier) -> String {
        switch m {
        case .command: "⌘"
        case .option: "⌥"
        case .control: "⌃"
        case .shift: "⇧"
        }
    }

    private func special(_ title: String, _ k: SpecialKey) -> some View {
        key(Text(title).font(.system(size: 15, weight: .medium)), highlighted: false) { controls.press(k, link: link) }
    }

    private func special(_ image: Image, _ k: SpecialKey) -> some View {
        key(image.font(.system(size: 15, weight: .semibold)), highlighted: false) { controls.press(k, link: link) }
    }

    /// A key styled like the system keyboard's.
    private func key(_ label: some View, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
                .frame(minWidth: 40, minHeight: 36)
                .padding(.horizontal, 4)
                .foregroundStyle(highlighted ? Color.white : Color.primary)
                .background(highlighted ? Color.accentColor : Color(.secondarySystemBackground), in: .rect(cornerRadius: 7))
                .shadow(color: .black.opacity(0.25), radius: 0, y: 1)
        }
        .buttonStyle(.plain)
    }
}
