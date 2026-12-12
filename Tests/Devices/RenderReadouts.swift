import AppKit
import SwiftUI

// Offscreen fixtures use the production readout components and asset catalog.
// They never launch the real app, helpers, connection model or account services.
private struct DeviceReadoutFixture: View {
    var unavailable = false
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("This Mac").cStateFont(.title2, weight: .semibold)
            MonitorBotSection(title: "Activity") {
                CStateDeviceMetric(title: "CPU", icon: "cpu", percent: unavailable ? nil : 84.3, kind: .cpu)
                CStateDeviceMetric(title: "Memory", icon: "memory", percent: unavailable ? nil : 62.5, kind: .memory, detail: unavailable ? nil : "10 GB / 16 GB")
            }
            MonitorBotSection(title: "Storage") {
                CStateDeviceMetric(title: "Macintosh HD", icon: "hard-drive", percent: unavailable ? nil : 96, kind: .storage, detail: unavailable ? nil : "40 GB available of 1 TB")
            }
            MonitorBotSection(title: "Power") {
                CStateDeviceMetric(title: "Battery", icon: "battery-low", percent: unavailable ? nil : 18, kind: .battery)
                CStateDeviceValue(title: "Power source", icon: "plug", value: "Battery")
            }
            MonitorBotSection(title: "Cooling") {
                CStateDeviceValue(title: "Temperature", icon: "thermometer", value: "Unavailable")
                CStateDeviceValue(title: "Fan speed", icon: "fan", value: "Unavailable")
            }
        }.padding(24).background(Color(nsColor: .windowBackgroundColor))
    }
}

@main struct RenderReadouts {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for (name, dark, largest, unknown, width) in [
            ("readouts-light", false, false, false, 540.0),
            ("readouts-dark", true, false, false, 540.0),
            ("readouts-largest-narrow", false, true, false, 460.0),
            ("readouts-unavailable", false, false, true, 540.0)
        ] {
            UserDefaults.standard.set(largest ? 2 : 0, forKey: "interfaceTextSize")
            app.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let view = DeviceReadoutFixture(unavailable: unknown).frame(width: width)
                .environment(\.colorScheme, dark ? .dark : .light)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff), let png = bitmap.representation(using: .png, properties: [:]) else {
                throw NSError(domain: "DeviceReadouts", code: 1, userInfo: [NSLocalizedDescriptionKey: "Offscreen render failed"])
            }
            try png.write(to: output.appendingPathComponent(name + ".png"))
        }
        UserDefaults.standard.removeObject(forKey: "interfaceTextSize")
        print("PASS four offscreen production-component renders; no app window or GUI automation")
    }
}
