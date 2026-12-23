import SwiftUI

struct CStateDeviceMetric: View {
    let title: String
    let icon: String
    let percent: Double?
    let kind: CStateDeviceUsageKind
    var detail: String? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var level: CStateDeviceUsageLevel { kind.level(for: percent) }
    private var color: Color {
        switch level {
        case .normal: Color("CStateGreen")
        case .warning: Color("CStateAmber")
        case .critical: Color("CStateRed")
        case .unavailable: CStatePalette.secondary
        }
    }
    private var value: String {
        guard level != .unavailable, let percent else { return "Unavailable" }
        return percent.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                CStatePhosphorIcon(name: icon).foregroundStyle(level == .normal ? CStatePalette.secondary : color)
                Text(title).cStateFont(.body, weight: .medium).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 10)
                if let warning = kind.warning(level) {
                    HStack(spacing: 5) {
                        CStatePhosphorIcon(name: "warning-circle", size: 16)
                        Text(warning).cStateFont(.callout, weight: .medium).fixedSize(horizontal: false, vertical: true)
                    }.foregroundStyle(color)
                }
                Text(value).monospacedDigit().cStateFont(.body, weight: .semibold).foregroundStyle(color).fixedSize()
            }
            if let detail {
                Text(detail).cStateFont(.callout).foregroundStyle(CStatePalette.secondary)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 30)
            }
            if level != .unavailable, let percent {
                GeometryReader { geometry in
                    Capsule().fill(CStatePalette.secondary.opacity(contrast == .increased ? 0.25 : 0.12))
                        .overlay(alignment: .leading) {
                            Capsule().fill(color).frame(width: geometry.size.width * percent / 100).animation(reduceMotion ? nil : CSMac.ease(0.5), value: percent)
                        }
                }.frame(height: 5).padding(.leading, 30).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value + (level == .unavailable ? "" : kind == .battery ? " remaining" : " used"), kind.warning(level), detail].compactMap { $0 }.joined(separator: ", "))
        Divider()
    }
}

struct CStateDeviceValue: View {
    let title: String
    let icon: String
    let value: String
    /// The value is a live state: a dot in this color leads it.
    var tone: CSTone? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CStatePhosphorIcon(name: icon).foregroundStyle(CStatePalette.secondary)
            Text(title).cStateFont(.body).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            CSStateText(text: value, tone: tone).cStateFont(.body).foregroundStyle(CStatePalette.secondary)
                .multilineTextAlignment(.trailing).textSelection(.enabled)
        }.padding(.vertical, 9).contentShape(Rectangle()).accessibilityElement(children: .combine)
        .contextMenu { Button("Copy") { CSClipboard.copy("\(title): \(value)") } }
        Divider()
    }
}
