import AppKit

/// The Dock icon a person chose in Settings > Appearance. macOS has no alternate app icons, so cState
/// draws the choice while it runs, and the Dock tile plug-in (Sources/CStateDockTile) draws it while
/// cState is quit.
@MainActor enum CStateDockIcon {
    static func apply() {
        let icon = CSAppIcon.current
        // Nil gives back the bundle icon, which follows the dark and tinted Dock styles.
        NSApp.applicationIconImage = icon == .orange ? nil : CSAppIconArt.macImage(icon.rawValue)
        // Every launch tells the plug-in too, so it catches up on a choice made while it was not loaded.
        DistributedNotificationCenter.default().postNotificationName(
            NSNotification.Name(CSAppIconArt.notificationPrefix + icon.rawValue),
            object: nil, userInfo: nil, deliverImmediately: true)
    }
}
