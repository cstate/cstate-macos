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

/// Grey shapes breathe while something loads. The motion runs only while the person can see it, because it has no end.
struct CSMacBreathe: ViewModifier {
    @State private var low = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.opacity(low ? 0.5 : 1).csMacSeen(needsFront: true) { seen in
            if seen && !reduceMotion { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { low = true } }
            else { withAnimation(.linear(duration: 0.1)) { low = false } }
        }
    }
}

/// The shape of a board that loads: a row of controls, then columns with cards. The parts stand where the real ones will be.
struct CSMacBoardSkeleton: View {
    /// What loads, for VoiceOver.
    let text: String
    @CSScale private var scale
    /// The lines of text in each card, column by column.
    private static let lanes = [[2, 3, 1, 2, 3], [3, 1, 2], [1, 2, 3, 1], [2, 1], [3, 2, 1]]
    private static let widths: [CGFloat] = [0.82, 0.64, 0.9, 0.72, 0.56]
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                line(64, 9)
                Spacer(minLength: 8)
                ForEach([180, 124, 76], id: \.self) { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(CSMac.card).frame(width: CGFloat($0) * scale) }
            }.csHeight(28).padding(.bottom, 10)
            GeometryReader { area in
                let count = min(Self.lanes.count, max(1, Int((area.size.width + 24) / 268)))
                let width = min(404, (area.size.width - CGFloat(count - 1) * 24) / CGFloat(count))
                HStack(alignment: .top, spacing: 24) {
                    ForEach(0..<count, id: \.self) { lane in column(lane, width: width).modifier(CSMacStagger(index: lane * 2)) }
                }
            }.clipped()
        }
        .padding(.horizontal, CSMac.margin)
        .modifier(CSMacBreathe())
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore).accessibilityLabel(text)
    }
    private func column(_ lane: Int, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            line(88, 10).csHeight(28)
            VStack(spacing: 6) {
                ForEach(Array(Self.lanes[lane].enumerated()), id: \.offset) { index, lines in card(lines, seed: lane + index, width: width - 24) }
            }
        }.frame(width: width, alignment: .leading)
    }
    private func card(_ lines: Int, seed: Int, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            line(width * Self.widths[seed % 5] / scale, 9)
            ForEach(0..<lines, id: \.self) { line(width * Self.widths[(seed + $0 + 2) % 5] / scale, 7) }
            line(72, 7).padding(.top, 3)
        }
        .padding(.horizontal, 12).padding(.vertical, 13).frame(maxWidth: .infinity, alignment: .leading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private func line(_ width: CGFloat, _ height: CGFloat) -> some View { Capsule().fill(CSMac.fillHover).frame(width: max(0, width) * scale, height: height * scale) }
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
