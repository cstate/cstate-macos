import AppKit

/// Shows the Dock icon a person chose in cState while cState is quit. The Dock loads this bundle in its
/// own process at login, or when cState is added to the Dock. cState posts a distributed notification
/// for each choice, and the plug-in keeps the last one in its own defaults.
@objc(CStateDockTilePlugIn)
final class CStateDockTilePlugIn: NSObject, NSDockTilePlugIn {
    private var tile: NSDockTile?
    private let store = UserDefaults(suiteName: "com.uncascade.cstate.macos.docktile")

    func setDockTile(_ dockTile: NSDockTile?) {
        let center = DistributedNotificationCenter.default()
        center.removeObserver(self)
        tile = dockTile
        guard dockTile != nil else { return }
        for name in CSAppIconArt.names {
            center.addObserver(self, selector: #selector(changed(_:)), name: NSNotification.Name(CSAppIconArt.notificationPrefix + name),
                               object: nil, suspensionBehavior: .deliverImmediately)
        }
        draw()
    }

    @objc private func changed(_ note: Notification) {
        store?.set(String(note.name.rawValue.dropFirst(CSAppIconArt.notificationPrefix.count)), forKey: CSAppIconArt.key)
        draw()
    }

    /// The plug-in's own copy first. A direct build is not sandboxed, so its own defaults are readable too.
    private var choice: String {
        store?.string(forKey: CSAppIconArt.key)
            ?? UserDefaults(suiteName: "com.uncascade.cstate.macos")?.string(forKey: CSAppIconArt.key)
            ?? "orange"
    }

    private func draw() {
        guard let tile else { return }
        let name = choice
        if name == "orange" || !CSAppIconArt.names.contains(name) {
            tile.contentView = nil
        } else {
            let view = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
            view.image = CSAppIconArt.macImage(name)
            view.imageScaling = .scaleProportionallyUpOrDown
            tile.contentView = view
        }
        tile.display()
    }
}
