import SwiftUI

// Parts for lists where a person picks more than one thing.

/// A round mark that picks a row. It is a button of its own, so a click on the row can do something else.
struct CSMacCheck: View {
    let title: String
    let isOn: Bool
    /// The row under it is lit, so the empty mark needs a stronger fill to show.
    var isLit = false
    let action: () -> Void
    @State private var hover = false
    @CSScale private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button(action: action) {
            Circle().fill(isOn ? CSColor.action : hover || isLit ? CSMac.fillPress : CSMac.fill).frame(width: 20 * scale, height: 20 * scale)
                .overlay {
                    CSIcon("check", .bold, size: 11).foregroundStyle(isOn ? CSColor.onAction : CSMac.icon)
                        .scaleEffect(isOn || hover || reduceMotion ? 1 : 0.5).opacity(isOn ? 1 : hover ? 0.5 : 0)
                }
                .frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())
                .animation(reduceMotion ? nil : CSMac.ease(0.16), value: isOn).animation(CSMac.ease(0.12), value: hover)
        }
        .buttonStyle(CSPressStyle(scale: 0.9)).onHover { hover = $0 }
        .padding(.horizontal, -4)
        .help(isOn ? "Do not pick" : "Pick").accessibilityLabel(title).accessibilityValue(isOn ? "Picked" : "Not picked").accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The light under a row on a card that has more than one button. The row lights up as one, so its buttons do not draw a light of their own.
struct CSMacCardRow: ViewModifier {
    let isLit: Bool
    func body(content: Content) -> some View {
        content.padding(.horizontal, 8).background(isLit ? CSMac.fill : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous)).padding(.horizontal, -8)
            .animation(.easeOut(duration: 0.12), value: isLit)
    }
}

/// The round button at the end of a row that goes into it.
struct CSMacEnter: View {
    let title: String
    var isLit = false
    let action: () -> Void
    @State private var hover = false
    @CSScale private var scale
    var body: some View {
        Button(action: action) {
            CSIcon("caret-right", .bold, size: 11).foregroundStyle(hover ? CSMac.page : CSMac.icon).frame(width: 24 * scale, height: 24 * scale)
                .background(hover ? CSMac.icon : isLit ? CSMac.fillPress : CSMac.fill, in: Circle()).frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())
                .animation(.easeOut(duration: 0.12), value: hover)
        }.buttonStyle(CSPressStyle(scale: 0.9)).onHover { hover = $0 }.help(title).accessibilityLabel(title)
    }
}

/// The folders above the current one. A click goes there.
struct CSMacCrumbs<Item: Identifiable>: View {
    let items: [Item]
    let title: (Item) -> String
    let open: (Item) -> Void
    var body: some View {
        // The deepest folders matter most. The ones before them join in the first mark.
        let shown = items.suffix(3), hidden = items.count - shown.count
        HStack(spacing: 5) {
            if hidden > 0 { crumb("…", isLast: false) { open(items[hidden - 1]) }; mark }
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                if index > 0 { mark }
                crumb(title(item), isLast: index == shown.count - 1) { open(item) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var mark: some View { CSIcon("caret-right", .bold, size: 9).foregroundStyle(CSMac.faint) }
    private func crumb(_ text: String, isLast: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(text).csFont(.body, .semibold).foregroundStyle(isLast ? Color.primary : CSColor.secondary).lineLimit(1).contentShape(Rectangle()) }
            .buttonStyle(CSPressStyle()).disabled(isLast).layoutPriority(isLast ? 1 : 0)
    }
}

/// A bar at the foot of a page, for what the person picked. It stays while the page scrolls.
struct CSMacTray<Words: View, Actions: View>: View {
    @ViewBuilder var words: Words
    @ViewBuilder var actions: Actions
    var body: some View {
        // The words stay whole: in a narrow window the buttons go under them.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { words.frame(maxWidth: .infinity, alignment: .leading); actions }
            VStack(alignment: .leading, spacing: 10) { words; HStack(spacing: 8) { actions } }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 18).padding(.trailing, 12).padding(.vertical, 12)
        .background(CSMac.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, CSMac.margin).padding(.bottom, 14).padding(.top, 8)
        .background(alignment: .bottom) { LinearGradient(colors: [CSMac.page.opacity(0), CSMac.page], startPoint: .top, endPoint: .center) }
    }
}

/// Keep this Mac awake: for a time, until the person turns it off, or by itself while something works.
struct CStateAwakeRow: View {
    let title: String
    let awake: AwakeStatus
    let hasBattery: Bool
    let choose: (AwakeChoice) -> Void
    var body: some View {
        CSMacControlRow(title: title, note: awake.note) {
            CSMacMenuButton(title: awake.title, icon: awake.isAwake ? "sun" : "moon") { items }.accessibilityLabel("\(title): \(awake.title)")
        }
    }
    private var items: [NSMenuItem] {
        func item(_ title: String, on: Bool = false, _ choice: AwakeChoice) -> NSMenuItem {
            let item = CSMenuItem(title) { choose(choice) }
            item.state = on ? .on : .off
            return item
        }
        var list = [item("Off", on: awake.session == nil && awake.chosen.isEmpty, .off)]
        if awake.session != nil && !awake.chosen.isEmpty { list.append(item("End now", .endNow)) }
        let presets = AwakeTimeText.presetSeconds, seconds = awake.session?.durationSeconds
        list += [.separator(), CSMenuItem.header("For a time")]
        list += presets.map { item(AwakeTimeText.duration(seconds: $0).lowercased(), on: seconds == $0, .lasting($0)) }
        list.append(item("Custom…", on: seconds.map { !presets.contains($0) } ?? false, .custom))
        list.append(item("Until I turn it off", on: awake.session != nil && seconds == nil, .lasting(nil)))
        list += [.separator(), CSMenuItem.header("Automatically")]
        list += AwakeReason.offered(hasBattery: hasBattery).map { item($0.title, on: awake.chosen.contains($0), .reason($0, !awake.chosen.contains($0))) }
        return list
    }
}
