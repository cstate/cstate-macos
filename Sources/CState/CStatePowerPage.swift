import AppKit
import SwiftUI

/// Power is a page of This Mac: where its electricity comes from and what uses it. Pictures and motion explain it, not paragraphs.
/// A number shows only when this Mac measures it.
struct CStatePowerPage: View {
    /// The page that the back button names.
    var parent = "This Mac"
    /// The energy that this Mac used before.
    var history: InsightsViewModel? = nil
    let back: () -> Void
    @ObservedObject private var model = MacPowerModel.shared
    @State private var part = PowerPart.chip
    /// The person chose a part, so the page does not choose one.
    @State private var hasPicked = false
    /// The volts to try for the cable. Nil shows the real ones.
    @State private var cableVolts: Double?
    @AppStorage("csPowerTurnedV1") private var hasTurned = false
    /// Each copy of the page asks for its own readings, so one that leaves does not stop the other.
    @State private var reader = "power " + UUID().uuidString
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CSMacPage(maxWidth: CSMacColumns.maxPage) {
            if let r = model.calm {
                CSMacColumns {
                    VStack(alignment: .leading, spacing: 0) { PowerHead(model: model, pulse: model.pulse, standing: r.total); parts(r) }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) { uses(r) }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) { over; shapes(r); circuit }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) { over; circuit }.frame(maxWidth: CSMacColumns.maxColumn)
            }
        }
        .csPageBack("Power", to: parent, action: back)
        .csMacSeen { seen in model.see(seen, reader); CSMacStats.shared.want(seen ? 3 : nil, for: reader) }
        .onAppear { model.start(reader) }
        .onDisappear { model.stop(reader); CSMacStats.shared.want(nil, for: reader) }
    }

    // MARK: Now

    /// The watts of now. It draws each second, and the rest of the page does not.
    /// The numbers do not roll: they change by themselves all the time, and the motion costs more than the reading.
    private struct PowerHead: View {
        @ObservedObject var model: MacPowerModel
        @ObservedObject var pulse: MacPowerPulse
        /// The last full reading. It shows until the first second is over.
        let standing: Double?
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            if let total = pulse.total ?? standing {
                HStack(alignment: .bottom, spacing: 20) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Power").csFont(.title3, .bold)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(CStatePowerPage.number(total, "W")).monospacedDigit().csFont(.largeTitle, .bold)
                            if let mark = model.mark { Text(Self.change(total - mark)).monospacedDigit().csFont(.title3, .semibold).foregroundStyle(CSColor.secondary).transition(.opacity) }
                        }.lineLimit(1).fixedSize()
                    }.csWidth(216, alignment: .leading)
                    CSMacLiveLine(samples: pulse.history.map { ($0.time, $0.watts) }, mark: model.mark).frame(height: 56)
                }
                HStack(spacing: 8) {
                    Button { model.work == nil ? model.startWork() : model.endWork() } label: {
                        HStack(spacing: 6) {
                            if let work = model.work { CSMacRing(part: work, color: CSColor.action, size: 13).animation(reduceMotion ? nil : .linear(duration: 1), value: work) } else { CSIcon("cpu", .bold, size: 14) }
                            Text(model.work == nil ? "Work the chip" : "Stop")
                        }
                    }.csButton().help("All fast cores do sums for 10 seconds")
                    Button { model.mark == nil ? model.setMark() : model.clearMark() } label: { Text(model.mark == nil ? "Compare" : "Clear") }
                        .csButton().disabled(model.work != nil).help("Marks the watts of now, to see what a change does")
                    if let hint = hint(total) { Text(hint).csFont(.callout).foregroundStyle(CSColor.secondary).lineLimit(1).padding(.leading, 4).modifier(CSMacReveal(id: hint, rises: false)) }
                }
                .padding(.top, 12)
                .animation(reduceMotion ? nil : CSMac.ease(0.2), value: model.mark == nil)
            } else {
                Text("Power").csFont(.title3, .bold)
                CSMacNone("This Mac does not share its power meter.")
            }
        }
        private func hint(_ total: Double) -> String? {
            if let cost = model.cost { return cost < 2 ? "No clear change. This Mac was busy already." : "The work cost \(CStatePowerPage.number(cost, "W"))" }
            guard let mark = model.mark, model.work == nil, abs(total - mark) < 2 else { return nil }
            return "Now dim the screen or unplug the charger"
        }
        private static func change(_ watts: Double) -> String { (watts < 0 ? "−" : "+") + abs(watts).formatted(.number.precision(.fractionLength(1))) + " W" }
    }

    @ViewBuilder private var over: some View {
        if let history { CSMacSection("Over time", first: true); EnergyHistory(model: history) }
    }
    private var circuit: some View { PowerCircuit(real: model.calm?.cable ?? model.calm?.battery.map { PowerFlow(volts: $0.volts, amps: abs($0.amps)) }) }

    // MARK: Parts

    /// A Mac without a battery is no laptop, so it has no picture and fewer parts.
    @ViewBuilder private func parts(_ r: PowerReading) -> some View {
        let picked = Binding(get: { part }, set: { part = $0; hasPicked = true })
        let shown: [PowerPart] = r.battery == nil ? [.chip, .storage, .cooling] : PowerPart.allCases
        VStack(alignment: .leading, spacing: 12) {
            if r.battery != nil {
                MacPowerScene(part: picked, watts: lanes(r), isShort: isShort(r), fans: r.fanSpeeds, onTurn: { hasTurned = true })
                .frame(height: 300)
                .overlay(alignment: .bottomTrailing) {
                    if !hasTurned { Text("Drag to turn").csFont(.callout).foregroundStyle(CSColor.secondary).padding(12).allowsHitTesting(false).transition(.opacity) }
                }
                .overlay(alignment: .bottomLeading) { if isShort(r), let cable = r.cable { help(cable.watts, r.fromBattery).padding(12).allowsHitTesting(false).transition(.opacity) } }
                .animation(CSMac.ease(0.3), value: hasTurned)
                .animation(reduceMotion ? nil : CSMac.ease(0.3), value: isShort(r))
                .onAppear { explain(r) }
                .onChange(of: isShort(r)) { _ in explain(r) }
                .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            }
            CSMacSegmented(options: shown.map { ($0, $0.title) }, selection: picked, label: "Part", fills: true)
            VStack(alignment: .leading, spacing: 10) {
                Text(line(part, r)).csFont(.body).lineLimit(1)
                HStack(alignment: .top, spacing: 16) { ForEach(facts(part, r), id: \.title) { CSMacFigure(title: $0.title, value: $0.value) } }
            }.modifier(CSMacReveal(id: part, rises: false))
        }.padding(.top, 18)
    }

    /// The charger is connected, and the battery still has to give.
    private func isShort(_ r: PowerReading) -> Bool { r.isPluggedIn && r.fromBattery > 1 }
    /// The charger has the line that says what happens, so the page opens on it.
    private func explain(_ r: PowerReading) { if isShort(r), !hasPicked { part = .charger } }
    /// How much of the power comes through the cable, and how much the battery adds.
    private func help(_ cable: Double, _ battery: Double) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CSMacBlocks(parts: [cable / max(cable + battery, 0.1)]).frame(width: 180, height: 10)
            HStack(spacing: 10) {
                Text("Cable \(Self.number(cable, "W"))").csFont(.callout, .semibold)
                Text("Battery adds \(Self.number(battery, "W"))").csFont(.callout, .semibold).foregroundStyle(CSColor.secondary)
            }.monospacedDigit().lineLimit(1).fixedSize()
        }
    }

    private func lanes(_ r: PowerReading) -> [PowerPart: Double] {
        var watts: [PowerPart: Double] = [.charger: r.cable?.watts ?? 0]
        // The dots leave the battery when it gives, and go back when it charges.
        if let battery = r.battery { watts[.battery] = -battery.amps * battery.volts }
        if let chip = r.chip { watts[.chip] = chip; watts[.cooling] = chip }
        return watts
    }

    private struct Fact { let title: String, value: String? }
    /// Every part has at least three facts in the same columns, so nothing moves when another part comes.
    private func facts(_ part: PowerPart, _ r: PowerReading) -> [Fact] {
        switch part {
        case .charger:
            guard r.isPluggedIn else { return [Fact(title: "Volts", value: "0 V"), Fact(title: "Amps", value: "0 A"), Fact(title: "Gives", value: "0 W")] }
            return [Fact(title: "Volts", value: r.cable.map { Self.number($0.volts, "V") }), Fact(title: "Amps", value: r.cable.map { Self.number($0.amps, "A") }),
                    Fact(title: "Gives", value: r.cable.map { Self.number($0.watts, "W") })] + (r.charger.map { [Fact(title: "Can give", value: "\(Int($0)) W")] } ?? [])
        case .battery:
            guard let b = r.battery else { return [] }
            let flow = b.amps * b.volts, health = b.new.flatMap { new in (b.rated ?? b.full).map { min($0 / new, 1) } }
            return [Fact(title: "Volts", value: Self.number(b.volts, "V")), Fact(title: flow > 0.3 ? "Charges with" : flow < -0.3 ? "Gives" : "Now", value: abs(flow) > 0.3 ? Self.number(abs(flow), "W") : "Rests"),
                    Fact(title: "Holds", value: b.fullWattHours.map { "\(Int($0.rounded())) Wh" }), Fact(title: "Health", value: health.map { "\(Int($0 * 100))%" + (b.cycles.map { " after \($0) cycles" } ?? "") })]
        case .chip:
            return [Fact(title: "Uses", value: r.chip.map { Self.number($0, "W") }), Fact(title: "Core volts", value: r.core.map { Self.number($0.volts, "V") }), Fact(title: "Core amps", value: r.core.map { Self.number($0.amps, "A") }),
                    Fact(title: "Busy", value: CSMacStats.shared.reading?.cpu.map { "\(Int($0.rounded()))%" } ?? "—")]
        case .screen:
            let screen = builtIn
            let pixels = screen.map { $0.frame.width * $0.frame.height * $0.backingScaleFactor * $0.backingScaleFactor / 1e6 }
            return [Fact(title: "Uses", value: screen == nil ? "0 W" : nil), Fact(title: "Pixels", value: pixels.map { Self.number($0, "million") } ?? "All dark"), Fact(title: "New picture", value: screen.map { "\($0.maximumFramesPerSecond)× a second" } ?? "None")]
        case .storage:
            return [Fact(title: "Uses", value: nil), Fact(title: "Reads", value: model.disk.map { MacFormat.rate($0.read) } ?? "—"), Fact(title: "Writes", value: model.disk.map { MacFormat.rate($0.written) } ?? "—")]
        case .cooling:
            return [Fact(title: "Heat", value: r.chip.map { Self.number($0, "W") }), Fact(title: "Fans", value: r.fans.map { $0 < 1 ? "Stopped" : "\(Int($0).formatted()) RPM" }), Fact(title: "Warmest", value: r.warmest.map { "\(Int($0.rounded())) °C" })]
        }
    }

    /// The Mac's own screen. Nil when it is off, for example with the lid closed.
    private var builtIn: NSScreen? { NSScreen.screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map { CGDisplayIsBuiltin($0) != 0 } ?? false } }

    /// One line for each part.
    private func line(_ part: PowerPart, _ r: PowerReading) -> String {
        switch part {
        case .charger: r.fromBattery > 1 && r.isPluggedIn ? "This Mac needs more than the charger gives. The battery adds \(Self.number(r.fromBattery, "W"))." : "Turns the wall’s current into a steady, low voltage."
        case .battery: "Lithium moves inside. The electrons take the long way, through your Mac."
        case .chip: "Billions of tiny switches. Every flip costs energy."
        case .screen: builtIn == nil ? "This Mac’s own screen is off now." : "Light costs energy. Press Compare, then dim it."
        case .storage: "To read is cheap. To write, it pushes electrons through a wall."
        case .cooling: "Every watt ends as heat. This carries it out."
        }
    }

    // MARK: Uses

    @ViewBuilder private func uses(_ r: PowerReading) -> some View {
        if let total = r.total, let chip = r.chip, chip <= total * 1.05 {
            CSMacSection("Where it goes", first: true)
            CSMacBlocks(parts: [min(chip / total, 1)]).frame(height: 14)
            HStack(alignment: .firstTextBaseline) {
                Text("Chip \(Self.number(min(chip, total), "W"))").csFont(.body, .semibold)
                Spacer()
                Text("Everything else \(Self.number(max(total - chip, 0), "W"))").csFont(.body, .semibold).foregroundStyle(CSColor.secondary)
            }
            .monospacedDigit().padding(.top, 8).help("Everything else is the screen, SSD, Wi-Fi, ports and losses. They have no meters of their own.")
        }
        let apps = Array(model.apps.filter { $0.watts >= 0.005 }.prefix(5)), top = max(apps.first?.watts ?? 0, 0.05)
        CSMacSection("Processor work", corner: model.knowsApps ? Self.number(model.apps.map(\.watts).reduce(0, +), "W") : nil)
            .help("macOS counts the energy of the processor cores for each app. Graphics and memory come on top.")
        ZStack(alignment: .topLeading) {
            // The rows keep their place while the first two samples come in.
            if !model.knowsApps { VStack(spacing: 0) { ForEach(0..<5, id: \.self) { AppRow(app: nil, part: 0, wide: [0.3, 0.22, 0.34, 0.18, 0.26][$0]) } }.transition(.opacity) }
            VStack(spacing: 0) { ForEach(apps) { AppRow(app: $0, part: $0.watts / top).transition(.opacity) } }
            if model.knowsApps && apps.isEmpty { CSMacNone("No app works the processor now.") }
        }
        .frame(minHeight: 5 * 30, alignment: .top)
        .animation(reduceMotion ? nil : CSMac.ease(0.3), value: apps.map(\.id)).animation(CSMac.ease(0.2), value: model.knowsApps)
    }

    /// One app, or a grey stand-in of the same size.
    private struct AppRow: View {
        let app: AppPower?
        let part: Double
        var wide = 0.3
        var body: some View {
            HStack(spacing: 12) {
                Group {
                    if let agent = app?.agent { CSAgentMark(id: agent) }
                    // An app icon has a clear edge, so it needs more room to look as large as a symbol.
                    else if let bundle = app?.bundle { Image(nsImage: MacAppIcon.of(bundle)).resizable().scaledToFit().frame(width: 23, height: 23).padding(-2) }
                    else if let app { CSIcon(app.id == "macos" ? "laptop" : app.id == "simulator" ? "device-mobile" : "terminal-window", size: 18).foregroundStyle(CSMac.icon) }
                    else { RoundedRectangle(cornerRadius: 5, style: .continuous).fill(CSMac.fill).frame(width: 18, height: 18) }
                }.csWidth(20)
                if let app { Text(app.name).csFont(.body, .medium).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                else { GeometryReader { g in Capsule().fill(CSMac.fill).frame(width: g.size.width * wide, height: 8).frame(maxHeight: .infinity) } }
                CSMacMeter(part: part).frame(width: 180).opacity(app == nil ? 0.5 : 1)
                Group { if let app { Text(CStatePowerPage.number(app.watts, "W")).monospacedDigit().csFont(.body, .semibold) } else { Color.clear } }.csWidth(56, alignment: .trailing)
            }
            .csHeight(30).contentShape(Rectangle())
            .contextMenu {
                if let app {
                    if let bundle = app.bundle { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: bundle)]) } }
                    Button("Copy") { CSClipboard.copy("\(app.name): \(CStatePowerPage.number(app.watts, "W"))") }
                }
            }
            .accessibilityElement(children: .combine).accessibilityHidden(app == nil)
        }
    }

    // MARK: Volts × amps

    private struct Step { let id: String, name: String, flow: PowerFlow, about: Bool }

    /// The height is volts, the width is amps, so the area is watts.
    @ViewBuilder private func shapes(_ r: PowerReading) -> some View {
        let steps = steps(r)
        if steps.count > 1 {
            // The scale holds the widest try too, so a try changes only the cable.
            let most = max(steps.map(\.flow.amps).max() ?? 0, 6), high = max(steps.map(\.flow.volts).max() ?? 0, r.cable?.volts ?? 0, 20)
            CSMacSection("Volts × amps = watts", first: history == nil)
            HStack(alignment: .bottom, spacing: 16) { ForEach(steps, id: \.id) { PowerShape(name: $0.name, flow: $0.flow, about: $0.about, most: most, high: high, tried: cableVolts) } }
            if let cable = r.cable { tries(cable, r.offers.count > 1 ? r.offers : [5, 9, 15, 20]) }
        }
    }
    private func steps(_ r: PowerReading) -> [Step] {
        var steps: [Step] = []
        if let cable = r.cable { steps.append(Step(id: "cable", name: cableVolts.map { "Cable at \(Int($0)) V" } ?? "Cable", flow: cableVolts.map { PowerFlow(volts: $0, amps: cable.watts / $0) } ?? cable, about: false)) }
        if let battery = r.battery, let total = r.total {
            // The line inside the laptop has the volts of the battery. Its amps have no meter, so they come from the watts.
            steps.append(battery.amps < -0.1 && !r.isPluggedIn ? Step(id: "battery", name: "Battery", flow: PowerFlow(volts: battery.volts, amps: -battery.amps), about: false)
                : Step(id: "battery", name: "Inside", flow: PowerFlow(volts: battery.volts, amps: total / battery.volts), about: true))
        }
        if let board = r.board { steps.append(Step(id: "board", name: "Main supply", flow: board, about: false)) }
        if let core = r.core { steps.append(Step(id: "core", name: "Chip core", flow: core, about: false)) }
        return steps
    }
    /// The same watts through the cable at other volts, and the heat that the cable makes.
    private func tries(_ cable: PowerFlow, _ offers: [Double]) -> some View {
        let real = offers.min { abs($0 - cable.volts) < abs($1 - cable.volts) } ?? 20
        let volts = cableVolts ?? cable.volts, amps = cable.watts / volts, heat = amps * amps * 0.1
        return HStack(spacing: 14) {
            CSMacSegmented(options: offers.map { ($0, "\(Int($0)) V") }, selection: Binding(get: { cableVolts ?? real }, set: { cableVolts = $0 == real ? nil : $0 }), label: "Volts of the cable")
            CSMacPowerFlow(speed: (8 + min(amps, 12) * 9).rounded()).frame(height: 18).padding(.horizontal, 8)
                .background { Capsule().fill(CSMac.fill).overlay { Capsule().fill(CSColor.action).opacity(min(heat / 5, 1)) } }
                .animation(reduceMotion ? nil : CSMac.ease(0.4), value: cableVolts)
            Text("\(Self.number(amps, "A")), about \(Self.number(heat, "W")) of heat").monospacedDigit().csFont(.body, .semibold).lineLimit(1).csWidth(186, alignment: .trailing)
                .contentTransition(.numericText()).animation(reduceMotion ? nil : CSMac.ease(0.25), value: cableVolts)
        }
        .padding(.top, 14).help("For a cable of \(0.1.formatted()) ohm. Half the amps make a quarter of the heat.")
    }

    // MARK: Numbers

    /// Two digits after the point under 1, one under 100.
    static func number(_ value: Double, _ unit: String) -> String {
        value.formatted(.number.precision(.fractionLength(abs(value) < 0.995 ? 2 : abs(value) < 99.5 ? 1 : 0))) + " " + unit
    }
}

/// The icons of apps by their place. macOS makes a new picture each time it is asked.
@MainActor enum MacAppIcon {
    private static var known: [String: NSImage] = [:]
    static func of(_ bundle: String) -> NSImage {
        if let icon = known[bundle] { return icon }
        if known.count > 100 { known = [:] }
        let icon = NSWorkspace.shared.icon(forFile: bundle)
        known[bundle] = icon
        return icon
    }
}

/// Volts as the height and amps as the width of one flat shape.
private struct PowerShape: View {
    let name: String
    let flow: PowerFlow
    let about: Bool
    let most: Double, high: Double
    /// The volts that the person tries. Only a try moves the shape. A new reading changes it at once.
    let tried: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                VStack(alignment: .leading, spacing: 4) {
                    Spacer(minLength: 0)
                    Text(CStatePowerPage.number(flow.watts, "W")).monospacedDigit().csFont(.body, .semibold).lineLimit(1).fixedSize()
                    UnevenRoundedTop().fill(CSColor.action).frame(width: max(g.size.width * flow.amps / most, 3), height: max((g.size.height - 24) * flow.volts / high, 3))
                }
                .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.78), value: tried)
            }.frame(height: 136).overlay(alignment: .bottom) { CSMacLine() }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).csFont(.callout).foregroundStyle(CSColor.secondary)
                Text("\(CStatePowerPage.number(flow.volts, "V")) × \(about ? "~" : "")\(CStatePowerPage.number(flow.amps, "A"))").monospacedDigit().csFont(.body, .medium)
            }.lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
    /// Round at the top and flat on the line.
    private struct UnevenRoundedTop: Shape {
        func path(in box: CGRect) -> Path {
            let r = min(3, box.height / 2, box.width / 2)
            return Path { p in
                p.move(to: CGPoint(x: box.minX, y: box.maxY))
                p.addArc(tangent1End: CGPoint(x: box.minX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.minY), radius: r)
                p.addArc(tangent1End: CGPoint(x: box.maxX, y: box.minY), tangent2End: CGPoint(x: box.maxX, y: box.maxY), radius: r)
                p.addLine(to: CGPoint(x: box.maxX, y: box.maxY)); p.closeSubpath()
            }
        }
    }
}

/// A battery, a resistor and a lamp to play with. Volts push, ohms hold back, amps flow and watts light the lamp.
private struct PowerCircuit: View {
    let real: PowerFlow?
    @State private var volts = 12.0
    @State private var ohms = 6.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var amps: Double { volts / ohms }
    private var watts: Double { volts * amps }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7) }

    var body: some View {
        CSMacSection("Try a circuit")
        VStack(spacing: 18) {
            ZStack {
                CSMacPowerFlow(speed: (amps * 14).rounded(), route: .loop(radius: 18)).padding(.horizontal, 36).padding(.vertical, 12)
                battery.frame(maxWidth: .infinity, alignment: .leading)
                resistor.frame(maxHeight: .infinity, alignment: .top)
                lamp.frame(maxWidth: .infinity, alignment: .trailing)
                VStack(spacing: 4) {
                    CSMacCount("\(whole(volts, "V")) ÷ \(whole(ohms, "Ω")) = \(CStatePowerPage.number(amps, "A"))").csFont(.title3, .semibold)
                    CSMacCount("\(whole(volts, "V")) × \(CStatePowerPage.number(amps, "A")) = \(CStatePowerPage.number(watts, "W"))").csFont(.title3, .semibold).foregroundStyle(CSColor.secondary)
                }.padding(.top, 18)
            }.frame(height: 168)
            HStack(spacing: 24) {
                CSMacSlider(title: "Volts push", text: whole(volts, "V"), value: $volts, range: 1...20)
                CSMacSlider(title: "Ohms hold back", text: whole(ohms, "Ω"), value: $ohms, range: 2...20)
            }
            if let real, real.amps > 0.05 {
                Button("Set it like this Mac") { withAnimation(spring) { volts = min(max(real.volts.rounded(), 1), 20); ohms = min(max((real.volts / real.amps).rounded(), 2), 20) } }
                    .csButton(onCard: true).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16).background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain).accessibilityLabel("Circuit")
    }
    private func whole(_ value: Double, _ unit: String) -> String { "\(Int(value)) \(unit)" }

    /// It fills with the volts.
    private var battery: some View {
        VStack(spacing: 2) {
            RoundedRectangle(cornerRadius: 1.5).fill(CSMac.icon).frame(width: 14, height: 4)
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(CSMac.fillPress)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.primary).frame(height: 88 * volts / 20).animation(spring, value: volts) }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous)).frame(width: 42, height: 88)
        }
        .padding(.vertical, 6).background(CSMac.card).frame(width: 76)
    }
    /// It closes around the wire when the ohms grow.
    private var resistor: some View {
        let gap = 5 + 13 * (20 - ohms) / 18
        return VStack(spacing: gap) {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(CSMac.icon)
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(CSMac.icon)
        }
        .frame(width: 84, height: 28).animation(spring, value: ohms).allowsHitTesting(false)
    }
    /// Its light grows with the watts. It is never smaller than the bolt, so the bolt is always black on orange.
    private var lamp: some View {
        Circle().fill(CSMac.fillPress).frame(width: 76, height: 76)
            .overlay { Circle().fill(CSColor.action).frame(width: 76, height: 76).scaleEffect(0.42 + 0.58 * (min(watts, 200) / 200).squareRoot()).animation(spring, value: watts) }
            .overlay { CSIcon("lightning", .fill, size: 22).foregroundStyle(CSColor.onAction) }
    }
}
