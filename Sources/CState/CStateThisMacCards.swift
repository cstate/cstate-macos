import AppKit
import SwiftUI

// The two cards at the end of This Mac: how warm it is, and what is in it.

/// The heat, the fans and what controls them. The readings need no helper. Only a change of the fan speed does.
struct CStateCoolingCard: View {
    let data: CStateDeviceSnapshot
    let help: CStateCoolingHelp?
    let act: (CStateCoolingHelp.Action) -> Void
    let report: () -> String?
    @State private var showsSensors = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The heat and the fans. Only this part follows the readings.
    private struct Gauges: View {
        let data: CStateDeviceSnapshot
        /// What macOS says, for a Mac without readings.
        let heat: String
        @ObservedObject private var stats = CSMacStats.shared
        private struct Gauge { let title: String, value: String; var part: Double? = nil; var isHigh = false }
        private var gauges: [Gauge] {
            var list: [Gauge] = []
            if let now = data.machine.temperatureCelsius ?? stats.reading?.temperature {
                list.append(Gauge(title: "Temperature", value: "\(Int(now.rounded())) °C", part: (now - 20) / 90, isHigh: stats.reading?.isHot ?? false))
            }
            // The helper knows more about a fan. Without it, the speed comes from the same sensors as on the Power page.
            let own = stats.reading?.fanSpeeds ?? [], top = stats.reading?.fanMaximum
            let fans: [(rpm: Double, top: Double?)] = data.fans.isEmpty ? own.map { ($0, top) } : data.fans.map { ($0.actualRPM, $0.maximumRPM ?? top) }
            for (i, fan) in fans.enumerated() {
                list.append(Gauge(title: fans.count == 1 ? "Fan" : "Fan \(i + 1)", value: fan.rpm < 1 ? "Stopped" : "\(Int(fan.rpm.rounded()).formatted()) RPM", part: fan.top.map { fan.rpm / max($0, 1) }))
            }
            return list
        }
        var body: some View {
            HStack(alignment: .top, spacing: 16) {
                let gauges = gauges
                if gauges.isEmpty { CSMacFigure(title: "Heat", value: heat) } else {
                    ForEach(gauges, id: \.title) { gauge in
                        VStack(alignment: .leading, spacing: 8) {
                            CSMacFigure(title: gauge.title, value: gauge.value)
                            if let part = gauge.part { CSMacMeter(part: part, color: gauge.isHigh ? CSColor.action : .primary) }
                        }
                    }
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Gauges(data: data, heat: heat).padding(16)
            if let help { CSMacLine().padding(.horizontal, 16); helper(help) }
            if !data.sensors.isEmpty { CSMacLine().padding(.horizontal, 16); sensors }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// What macOS says about the heat. Every Mac has it.
    private var heat: String {
        switch data.machine.thermalState { case "nominal": "Normal"; case "fair": "A little warm"; case "serious": "Hot"; case "critical": "Too hot"; default: "Unknown" }
    }

    private func helper(_ help: CStateCoolingHelp) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Fan control").csFont(.body, .semibold)
                    // The state says more than the helper once the helper works.
                    Text(help.action == nil ? data.machine.coolingState ?? help.helper : "Helper: " + help.helper.prefix(1).lowercased() + help.helper.dropFirst()).csFont(.callout).foregroundStyle(CSColor.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if AppDistribution.supportsFanControl {
                    Button {
                        guard let text = report() else { return }
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); copied = false }
                    } label: { CSLabel(copied ? "Copied" : "Copy report", icon: copied ? "check" : "copy") }
                        .csButton(onCard: true).help("Copy the fan and sensor details for support")
                }
            }
            if let problem = help.problem {
                Text([problem, help.advice].compactMap { $0 }.joined(separator: " ")).csFont(.callout).foregroundStyle(CSColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let action = help.action {
                Button { act(action) } label: { CSLabel(action.title, icon: action.icon) }.csButton(action == .learnMore ? .quiet : .primary, onCard: true)
            }
        }.padding(16)
    }

    private var sensors: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(reduceMotion ? nil : CSMac.ease(0.2)) { showsSensors.toggle() } } label: {
                HStack(spacing: 8) {
                    Text("Sensors").csFont(.body, .semibold)
                    Text("\(data.sensors.count)").monospacedDigit().csFont(.body).foregroundStyle(CSColor.secondary)
                    Spacer(minLength: 8)
                    CSIcon("caret-right", .bold, size: 10).foregroundStyle(CSMac.faint).rotationEffect(.degrees(showsSensors ? 90 : 0))
                }.padding(.horizontal, 16).csHeight(44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(showsSensors ? "Open" : "Closed")
            if showsSensors {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(CompanionTemperatureGroup.allCases, id: \.self) { group in
                        let list = data.sensors.filter { $0.group == group }
                        if !list.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(group.title).csFont(.callout, .semibold).foregroundStyle(CSColor.secondary)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 16, alignment: .leading)], alignment: .leading, spacing: 6) {
                                    ForEach(list) { sensor in
                                        HStack(spacing: 6) {
                                            Text(sensor.key).csFont(.callout).foregroundStyle(CSColor.secondary)
                                            Spacer(minLength: 4)
                                            Text("\(sensor.celsius.formatted(.number.precision(.fractionLength(0))))°").monospacedDigit().csFont(.callout, .semibold)
                                        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
                                        .contextMenu { Button("Copy") { CSClipboard.copy("\(sensor.key): \(sensor.celsius.formatted(.number.precision(.fractionLength(0)))) °C") } }
                                    }
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 16).transition(.opacity)
            }
        }
    }
}

/// What is in this Mac. The name, the model and macOS are at the top of the page already.
struct CStateAboutMacCard: View {
    let data: CStateDeviceSnapshot
    var body: some View {
        let facts = facts
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Array(stride(from: 0, to: facts.count, by: 2)), id: \.self) { start in
                HStack(alignment: .top, spacing: 16) {
                    CSMacFigure(title: facts[start].0, value: facts[start].1)
                    if start + 1 < facts.count { CSMacFigure(title: facts[start + 1].0, value: facts[start + 1].1) } else { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
            }
        }
        .textSelection(.enabled)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(CSMac.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private static let span: DateComponentsFormatter = { let f = DateComponentsFormatter(); f.allowedUnits = [.day, .hour, .minute]; f.unitsStyle = .abbreviated; f.maximumUnitCount = 2; return f }()
    private var facts: [(String, String)] {
        var list: [(String, String)] = []
        if let chip = MacHardware.chip { list.append(("Chip", chip)) }
        list.append(("Memory", "\(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB"))
        list.append(("Processor", MacHardware.cores ?? "\(data.processorCount) cores"))
        if let graphics = MacHardware.graphicsCores { list.append(("Graphics", "\(graphics) cores")) }
        if let disk = data.storage { list.append(("Disk", MacFormat.disk(disk.totalBytes))) }
        if let time = Self.span.string(from: data.uptime) { list.append(("Running for", time)) }
        return list
    }
}

/// Facts about this Mac that stay the same while it runs.
enum MacHardware {
    private static func text(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var bytes = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
        return String(cString: bytes)
    }
    private static func number(_ name: String) -> Int? {
        var value: Int32 = 0, size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }
    static let chip = text("machdep.cpu.brand_string")
    /// Such as "10 performance, 4 efficiency", with the names that macOS gives. An Intel Mac has one kind.
    static let cores: String? = {
        guard let kinds = number("hw.nperflevels"), kinds > 1 else { return nil }
        let parts = (0..<kinds).compactMap { kind -> String? in
            guard let count = number("hw.perflevel\(kind).physicalcpu"), let name = text("hw.perflevel\(kind).name") else { return nil }
            return "\(count) \(name.lowercased())"
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }()
    static let graphicsCores: Int? = {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        return (IORegistryEntryCreateCFProperty(entry, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
    }()
}

/// A page whose readings are off.
struct CStateReadingsOff: View {
    let reading: CSMacTracking.Reading
    let parent: String
    let back: () -> Void
    var body: some View {
        CSMacPage {
            CSMacEmpty(icon: reading.icon, title: "\(reading.title) readings are off", text: reading.promise, behind: ["eye-slash", "laptop"]) {
                Button("Turn on") { CSMacTracking.shared.set(reading, on: true) }.csButton(.primary)
            }
        }.csPageBack(reading.title, to: parent, action: back)
    }
}
