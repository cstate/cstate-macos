import Foundation
import NetworkExtension

// The site name extension of cState. macOS runs it only after the person turned on "Show site names" and allowed it in System Settings.
// It lets every connection through and stops none.

SiteNameStore.shared.listen()
autoreleasepool { NEProvider.startSystemExtensionMode() }
dispatchMain()
