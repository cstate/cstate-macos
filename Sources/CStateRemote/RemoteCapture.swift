import AppKit
import ScreenCaptureKit

/// What the phone sees.
enum RemoteSource: Equatable {
    case display(CGDirectDisplayID), window(CGWindowID), virtual(width: Int, height: Int, scale: Int)
    /// Nil is the main display.
    init?(_ json: Any?) {
        guard let json = json as? [String: Any], let type = json["type"] as? String else { return nil }
        func whole(_ key: String) -> Int? { (json[key] as? NSNumber)?.intValue }
        switch type {
        case "display": guard let id = whole("id").flatMap(UInt32.init(exactly:)) else { return nil }; self = .display(id)
        case "window": guard let id = whole("id").flatMap(UInt32.init(exactly:)) else { return nil }; self = .window(id)
        case "virtual":
            guard let width = whole("width"), let height = whole("height"), (200...4096).contains(width), (200...4096).contains(height) else { return nil }
            self = .virtual(width: width, height: height, scale: min(max(whole("scale") ?? 2, 1), 3))
        default: return nil
        }
    }
    static var main: Self { .display(CGMainDisplayID()) }
}

/// The displays and windows of this Mac, in points.
enum RemoteList {
    static func displays() -> [[String: Any]] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        let names = Dictionary(NSScreen.screens.compactMap { screen in (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { ($0.uint32Value, screen.localizedName) } }, uniquingKeysWith: { a, _ in a })
        return ids.prefix(Int(count)).map { id in
            let bounds = CGDisplayBounds(id), isVirtual = RemoteDesk.isOurs(id)
            return ["id": Int(id), "name": isVirtual ? "Virtual desktop" : names[id] ?? "Display", "width": Int(bounds.width), "height": Int(bounds.height), "main": CGDisplayIsMain(id) != 0, "virtual": isVirtual]
        }
    }

    struct Window { var id: CGWindowID, pid: pid_t, app: String, title: String, frame: CGRect }
    /// The windows on the screen, the front one first.
    static func windows() -> [Window] {
        let own = getpid()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return list.compactMap { info in
            guard let window = window(info), info[kCGWindowLayer] as? Int == 0, window.pid != own, info[kCGWindowAlpha] as? Double ?? 1 > 0.05, window.frame.width >= 80, window.frame.height >= 50 else { return nil }
            return window
        }
    }
    static func window(_ id: CGWindowID) -> Window? {
        (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[CFString: Any]])?.first.flatMap(window)
    }
    private static func window(_ info: [CFString: Any]) -> Window? {
        guard let id = info[kCGWindowNumber] as? NSNumber, let pid = info[kCGWindowOwnerPID] as? NSNumber, let box = info[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: box) else { return nil }
        return Window(id: id.uint32Value, pid: pid.int32Value, app: info[kCGWindowOwnerName] as? String ?? "", title: info[kCGWindowName] as? String ?? "", frame: frame)
    }
    static func json(_ windows: [Window]) -> [[String: Any]] {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let active = windows.first { $0.pid == front }?.id
        return windows.prefix(200).map { ["id": Int($0.id), "app": $0.app, "bundle": NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier ?? "", "title": String($0.title.prefix(200)), "width": Int($0.frame.width), "height": Int($0.frame.height), "active": $0.id == active] }
    }
}

/// Where the pictures come from. The pictures arrive on the queue of the session.
protocol RemotePictures: AnyObject {
    func start(_ size: CGSize, fps: Int, on queue: DispatchQueue, picture: @escaping (CVPixelBuffer) -> Void, end: @escaping (Error?) -> Void)
    func resize(_ size: CGSize, fps: Int)
    func stop()
}

/// ScreenCaptureKit. It reports each frame that did not change, and those stay here.
final class RemoteCapture: NSObject, RemotePictures, SCStreamOutput, SCStreamDelegate {
    enum Target { case display(CGDirectDisplayID), window(CGWindowID) }
    private let target: Target
    private var stream: SCStream?
    private var isStopped = false
    private var queue = DispatchQueue.main
    private var picture: (CVPixelBuffer) -> Void = { _ in }
    private var end: (Error?) -> Void = { _ in }
    init(_ target: Target) { self.target = target }

    private struct Gone: Error {}
    private func settings(_ size: CGSize, _ fps: Int) -> SCStreamConfiguration {
        let new = SCStreamConfiguration()
        new.width = Int(size.width); new.height = Int(size.height)
        new.minimumFrameInterval = CMTime(value: 1, timescale: Int32(fps))
        new.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        new.colorSpaceName = CGColorSpace.sRGB
        new.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        // The phone draws the pointer at the place that `P` tells, so a move needs no picture.
        new.showsCursor = false
        new.scalesToFit = true
        new.queueDepth = 6
        if #available(macOS 14.0, *) { new.ignoreShadowsSingleWindow = true; new.captureResolution = .best }
        if #available(macOS 14.2, *) { new.includeChildWindows = true }
        return new
    }
    func start(_ size: CGSize, fps: Int, on queue: DispatchQueue, picture: @escaping (CVPixelBuffer) -> Void, end: @escaping (Error?) -> Void) {
        self.queue = queue; self.picture = picture; self.end = end
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [self] content, error in
            queue.async { [self] in
                guard !isStopped else { return }
                guard let content else { return end(error ?? Gone()) }
                let filter: SCContentFilter
                switch target {
                case .display(let id):
                    guard let display = content.displays.first(where: { $0.displayID == id }) else { return end(Gone()) }
                    // The panel of this program is only for the person at the Mac.
                    filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == getpid() }, exceptingWindows: [])
                case .window(let id):
                    guard let window = content.windows.first(where: { $0.windowID == id }) else { return end(Gone()) }
                    filter = SCContentFilter(desktopIndependentWindow: window)
                }
                let new = SCStream(filter: filter, configuration: settings(size, fps), delegate: self)
                do { try new.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) } catch { return end(error) }
                stream = new
                new.startCapture { [self] error in if let error { queue.async { [self] in if !isStopped { end(error) } } } }
            }
        }
    }
    func resize(_ size: CGSize, fps: Int) { stream?.updateConfiguration(settings(size, fps)) { _ in } }
    func stop() {
        isStopped = true
        stream?.stopCapture { _ in }
        stream = nil
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { queue.async { [self] in if !isStopped { end(error) } } }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isStopped, type == .screen, let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue, let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        if let changed = info[.dirtyRects] as? [Any], changed.isEmpty { return }
        picture(buffer)
    }
}

#if REMOTE_TESTS
/// Made-up pictures for tests without a permission: text-like stripes that move for one second, then rest for one second.
final class RemoteTestPictures: RemotePictures {
    private var timer: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var size = CGSize.zero, count = 0
    func start(_ size: CGSize, fps: Int, on queue: DispatchQueue, picture: @escaping (CVPixelBuffer) -> Void, end: @escaping (Error?) -> Void) {
        resize(size, fps: fps)
        let new = DispatchSource.makeTimerSource(queue: queue)
        new.schedule(deadline: .now(), repeating: 1 / Double(fps))
        new.setEventHandler { [self] in
            count += 1
            guard count % (2 * fps) < fps, let pool else { return }
            var made: CVPixelBuffer?
            guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let made else { return }
            CVPixelBufferLockBaseAddress(made, [])
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(made, plane)!, row = CVPixelBufferGetBytesPerRowOfPlane(made, plane)
                for y in 0..<CVPixelBufferGetHeightOfPlane(made, plane) {
                    let line = (y * (plane + 1) + count * 7) / 18
                    // A quarter of noise, so there is something to send.
                    if plane == 0, y < Int(size.height) / 4 { arc4random_buf(base + y * row, row); continue }
                    memset(base + y * row, plane == 1 ? 128 : line % 2 == 0 ? 30 : 0, row)
                    if plane == 0, line % 2 == 1 { for x in stride(from: 40, to: min(row, 40 + (line * 7919) % max(1, row - 40)), by: 9) { memset(base + y * row + x, Int32(60 + (line * 31 + x) % 180), 5) } }
                }
            }
            CVPixelBufferUnlockBaseAddress(made, [])
            picture(made)
        }
        new.resume()
        timer = new
    }
    func resize(_ size: CGSize, fps: Int) {
        guard size != self.size else { return }
        self.size = size; pool = nil
        CVPixelBufferPoolCreate(nil, nil, [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelBufferWidthKey: Int(size.width), kCVPixelBufferHeightKey: Int(size.height), kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &pool)
    }
    func stop() { timer?.cancel(); timer = nil }
}
#endif
