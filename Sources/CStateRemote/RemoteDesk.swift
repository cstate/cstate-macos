import AppKit

/// The virtual desktop: one display that exists only for the phone. `cstate-display` holds it, so it goes away when that
/// program ends, also after a crash. Windows that were on it go back to their old place.
final class RemoteDesk: @unchecked Sendable {
    static let shared = RemoteDesk()
    static let vendor: UInt32 = 0x6353, product: UInt32 = 1
    static func isOurs(_ id: CGDirectDisplayID) -> Bool { CGDisplayVendorNumber(id) == vendor && CGDisplayModelNumber(id) == product }

    private let queue = DispatchQueue(label: "app.cstate.remote.desk", qos: .userInitiated)
    private var program: Process?, stdin: FileHandle?
    private var display: CGDirectDisplayID?, users: Set<UUID> = [], size = ""
    private var ended: [UUID: () -> Void] = [:]
    private var timer: DispatchSourceTimer?

    private struct Place: Codable { var id: UInt32, pid: Int32, frame: CGRect }
    /// The windows and their old places, and which of them are on the virtual desktop. A file, so a crash loses nothing.
    private struct Places: Codable { var before: [Place] = [], moved: [UInt32] = [] }
    private var places = Places()
    private var file: URL?

    /// Puts windows back that a crash left behind.
    func start(folder: URL) {
        queue.async { [self] in
            file = folder.appendingPathComponent("remote-windows.json")
            guard let file, let data = try? Data(contentsOf: file), let old = try? JSONDecoder().decode(Places.self, from: data) else { return }
            places = old
            putBack()
        }
    }

    /// Opens the display, or joins the one that has the same size. `done` and `gone` come on another queue.
    func open(_ user: UUID, width: Int, height: Int, scale: Int, gone: @escaping () -> Void, done: @escaping (Result<CGDirectDisplayID, RemoteProblem>) -> Void) {
        queue.async { [self] in
            // macOS makes only sharp displays with 2 pixels for each point. The pixels of the phone stay the same.
            let factor = min(scale, 2)
            let points = (width: width * scale / factor / 2 * 2, height: height * scale / factor / 2 * 2)
            let wanted = "\(points.width) \(points.height) \(factor)"
            if let display, wanted == size { users.insert(user); ended[user] = gone; return done(.success(display)) }
            guard users.subtracting([user]).isEmpty else { return done(.failure(RemoteProblem("busy", "Another device uses the virtual desktop now."))) }
            if program != nil { close() }
            RemoteInput.wakeScreens()
            places = Places(before: RemoteList.windows().map { Place(id: $0.id, pid: $0.pid, frame: $0.frame) })
            save()
            guard let path = Bundle.main.url(forResource: "cstate-display", withExtension: nil) else { return done(.failure(RemoteProblem("failed", "This copy of cState has no virtual desktop."))) }
            let new = Process(), input = Pipe(), output = Pipe()
            new.executableURL = path
            new.arguments = wanted.split(separator: " ").map(String.init)
            new.standardInput = input; new.standardOutput = output; new.standardError = FileHandle.nullDevice
            new.terminationHandler = { [weak self] ended in self?.queue.async { self?.programEnded(ended) } }
            do { try new.run() } catch { return done(.failure(RemoteProblem("failed", "The virtual desktop did not start."))) }
            program = new; stdin = input.fileHandleForWriting; size = wanted
            // The program writes one line when the display is ready, and gives up by itself after some seconds.
            var line = Data()
            while !line.contains(10), case let more = output.fileHandleForReading.availableData, !more.isEmpty { line.append(more) }
            let answer = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
            guard let id = (answer?["id"] as? NSNumber)?.uint32Value, id != 0 else {
                close()
                return done(.failure(RemoteProblem("failed", answer?["error"] as? String ?? "macOS did not open a virtual desktop.")))
            }
            display = id; users.insert(user); ended[user] = gone
            // A new display can push windows around. They go back at once.
            queue.asyncAfter(deadline: .now() + 0.5) { [self] in if display == id { restore { $0.id != 0 } } }
            let watch = DispatchSource.makeTimerSource(queue: queue)
            watch.schedule(deadline: .now() + 1, repeating: 1)
            watch.setEventHandler { [weak self] in self?.look() }
            watch.resume()
            timer = watch
            done(.success(id))
        }
    }
    func leave(_ user: UUID) {
        queue.async { [self] in
            ended[user] = nil
            if users.remove(user) != nil, users.isEmpty { close() }
        }
    }
    func leaveNow() { queue.sync { if program != nil { close() } } }

    /// Brings a window to the virtual desktop, and makes it fit.
    func bring(_ id: CGWindowID) -> Bool {
        queue.sync {
            guard let display, let window = RemoteList.window(id), let element = AX.window(id, of: window.pid) else { return false }
            let bounds = CGDisplayBounds(display), bar: CGFloat = 30
            let size = CGSize(width: min(window.frame.width, bounds.width), height: min(window.frame.height, bounds.height - bar))
            AX.move(element, to: CGRect(origin: CGPoint(x: bounds.minX, y: bounds.minY + bar), size: size))
            AX.raise(id, of: window.pid)
            if !places.before.contains(where: { $0.id == id }) { places.before.append(Place(id: id, pid: window.pid, frame: window.frame)) }
            look()
            return true
        }
    }

    /// Remembers which windows are on the virtual desktop.
    private func look() {
        guard let display else { return }
        let bounds = CGDisplayBounds(display)
        guard !bounds.isEmpty else { return }
        let now = RemoteList.windows().filter { bounds.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }.map(\.id).sorted()
        if now != places.moved { places.moved = now; save() }
    }
    private func close() {
        look()
        timer?.cancel(); timer = nil
        let id = display
        display = nil; users = []; size = ""; ended = [:]
        if id != nil { RemoteInput.wakeScreens() }
        try? stdin?.close()
        stdin = nil; program = nil
        // The windows can go back when the display is away.
        for _ in 0..<40 { if let id, CGDisplayIsOnline(id) != 0 { usleep(50_000) } else { break } }
        putBack()
    }
    private func programEnded(_ which: Process) {
        guard which === program else { return }
        let listeners = Array(ended.values)
        close()
        listeners.forEach { $0() }
    }
    private func putBack() {
        let moved = Set(places.moved)
        restore { moved.contains($0.id) }
        places = Places()
        if let file { try? FileManager.default.removeItem(at: file) }
    }
    private func restore(_ which: (Place) -> Bool) {
        guard !places.before.isEmpty else { return }
        let now = Dictionary(RemoteList.windows().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for place in places.before where which(place) {
            // Another program can have the same number after a restart.
            guard let window = now[place.id], window.pid == place.pid, window.frame != place.frame, let element = AX.window(place.id, of: place.pid) else { continue }
            AX.move(element, to: place.frame)
        }
    }
    private func save() {
        guard let file, let data = try? JSONEncoder().encode(places) else { return }
        try? data.write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }
}
