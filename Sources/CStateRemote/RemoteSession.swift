import AppKit
import IOKit.pwr_mgt
import ScreenCaptureKit

/// One phone that sees or controls this Mac.
final class RemoteSession: @unchecked Sendable {
    let id = UUID()
    /// The id that `cstate-monitor` gave this channel.
    let name: String
    let phone: String, phoneName: String, wantsControl: Bool
    private let channel: RemoteChannel, mac: String
    private let work = DispatchQueue(label: "app.cstate.remote.session", qos: .userInteractive)
    private let typing = DispatchQueue(label: "app.cstate.remote.input", qos: .userInteractive)
    private let asking = DispatchQueue(label: "app.cstate.remote.controls", qos: .userInitiated)

    // Everything from here to the next mark belongs to `work`.
    private enum Target: Equatable { case display(CGDirectDisplayID), window(CGWindowID) }
    private var wanted: RemoteSource
    private var maxWidth = 1920, maxHeight = 1920, fps = 60, isPaused = false
    private var target: Target?, pictures: RemotePictures?, size = CGSize.zero, area = CGRect.zero, points = CGSize.zero
    private var lockUsed = RemoteLock.State.away
    private var part = 0, failures = 0
    private var desk: CGDirectDisplayID?, isOpeningDesk = false, deskSize: RemoteSource?
    private var flow = RemoteFlow(bitrate: 8_000_000), encoder: RemoteEncoder?
    private var newest: CVPixelBuffer?, isNew = false, needsKey = true, polish = 0, lastPicture = 0.0
    /// A sentence for the phone about what just happened. It goes away by itself.
    private var note: String? { didSet { noteRound += 1; if note != nil { forgetNote(noteRound) } } }
    private var noteRound = 0, lastInfo: NSDictionary?, lastList: NSDictionary?, lastPointer: CGPoint?
    private var timer: DispatchSourceTimer?, ticks = 0
    private let start = ProcessInfo.processInfo.systemUptime
    private var isEnded = false

    // Read by the queues of the input and the controls.
    private let lock = NSLock()
    private var open: (area: CGRect, window: CGWindowID?, state: RemoteLock.State) = (.zero, nil, .away)
    private lazy var input = RemoteInput(queue: typing)
    private let controls = RemoteControls()
    private var lastFront = 0.0
    private var awake = IOPMAssertionID(0)

    init(_ hello: [String: Any], _ channel: RemoteChannel) throws {
        guard let want = hello["want"] as? String, ["look", "control"].contains(want), let from = hello["phone"] as? [String: Any], let phone = from["id"] as? String, !phone.isEmpty,
              let mac = hello["mac"] as? String, !mac.isEmpty, !(mac + phone).contains("\n") else { throw RemoteProblem("failed", "This request is not complete.") }
        self.channel = channel; self.phone = phone; self.mac = mac
        wantsControl = want == "control"
        phoneName = RemoteRights.clean(from["name"] as? String ?? "")
        name = hello["channel"] as? String ?? ""
        wanted = RemoteSource(hello["source"]) ?? .main
        options(hello)
    }
    private var level: String { wantsControl ? "control" : "look" }
    private static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Runs on the thread of the channel, until the phone or the person at the Mac ends it.
    func run() throws {
        let off = RemoteProblem("grant", "This is off for your device. Turn it on in cState on the Mac: Settings, Remote control.")
        guard let device = RemoteRights.shared.devices.first(where: { $0.id == phone && $0.levels.contains(level) }) else { throw off }
        guard let text = RemoteProof.text(level: level, mac: mac, phone: phone) else { throw RemoteProblem("failed", "The Mac made no random numbers.") }
        channel.send("C", json: ["level": level, "text": text])
        DispatchQueue.global(qos: .userInitiated).async { RemoteEncoder.warmUp }
        let end = Self.now() + 60
        var signature: Data?
        while signature == nil, Self.now() < end {
            guard let frame = channel.read(within: max(1, Int(end - Self.now()))) else { break }
            if frame.kind == "S" { signature = frame.data }
        }
        guard let signature, RemoteProof.isValid(signature, of: text, key: device.key) else { throw RemoteProblem("proof", "The signature of the phone did not arrive or is wrong.") }
        // The person can have changed the rights while the phone signed.
        guard RemoteRights.shared.devices.contains(where: { $0.id == phone && $0.key == device.key && $0.levels.contains(level) }) else { throw off }
        try RemoteApp.shared.checkLook()
        try RemoteApp.shared.add(self)
        defer { stop(nil) }
        RemoteInput.wake()
        IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "cState remote control" as CFString, &awake)
        RemoteLock.shared.listen(id) { [weak self] _ in self?.work.async { self?.apply() } }
        work.async { [self] in begin() }
        while let frame = channel.read() { take(frame.kind, frame.data) }
    }

    /// Ends the session. With a problem, the phone gets the reason.
    func stop(_ problem: RemoteProblem?) {
        work.async { [self] in
            guard !isEnded else { return }
            isEnded = true
            if let problem { channel.end(problem) } else { channel.finish() }
            stopPictures()
            timer?.cancel(); timer = nil
            newest = nil; encoder = nil
            RemoteLock.shared.listen(id, nil)
            RemoteDesk.shared.leave(id)
            typing.async { [self] in input.releaseAll() }
            if awake != 0 { IOPMAssertionRelease(awake) }
            RemoteApp.shared.remove(self)
        }
    }

    /// Waits until the keys are up and the reason is out, but not for long. For the end of the program.
    func settle() {
        let done = DispatchSemaphore(value: 0)
        work.async { [self] in typing.async { [self] in channel.afterwards { done.signal() } } }
        _ = done.wait(timeout: .now() + 0.5)
    }

    // MARK: Frames of the phone

    private func take(_ kind: Character, _ data: Data) {
        switch kind {
        case "K":
            guard let number = data.big(UInt32.self, at: 0) else { return }
            let isKey = data.count > 4 && data[data.startIndex + 4] == 1
            work.async { [self] in
                flow.confirm(number, Self.now())
                if isKey { needsKey = true }
                pump()
            }
        case "O":
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            work.async { [self] in
                let was = isPaused
                if json.keys.contains("source") { wanted = RemoteSource(json["source"]) ?? .main; note = nil }
                options(json)
                if was, !isPaused { needsKey = true; flow.forget() }
                apply()
            }
        case "J":
            guard wantsControl, let events = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return }
            typing.async { [self] in post(events) }
        case "Y":
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
            asking.async { [self] in answer(json) }
        default: break
        }
    }
    private func options(_ json: [String: Any]) {
        func number(_ key: String, _ range: ClosedRange<Int>) -> Int? { (json[key] as? NSNumber).map { min(max($0.intValue, range.lowerBound), range.upperBound) } }
        maxWidth = number("maxWidth", 160...4096) ?? maxWidth
        maxHeight = number("maxHeight", 160...4096) ?? maxHeight
        fps = number("fps", 1...60) ?? fps
        isPaused = json["paused"] as? Bool ?? isPaused
    }
    private var mayType: Bool {
        guard wantsControl, RemotePermission.control else { return false }
        switch lock.withLock({ open.state }) {
        case .unlocked: return true
        case .locked: return RemoteRights.shared.unlock
        case .opening, .away: return false
        }
    }
    private func post(_ events: [[String: Any]]) {
        let now = lock.withLock { open }
        input.area = now.area
        for event in events {
            guard mayType else { return input.releaseAll() }
            if let window = now.window { front(window, for: event) }
            if let problem = input.take(event) { work.async { [self] in note = problem; info() } }
        }
    }
    /// A click goes to the window that is on top, so the chosen window has to be on top first.
    private func front(_ window: CGWindowID, for event: [String: Any]) {
        guard let type = event["t"] as? String, ["down", "key", "text", "scroll"].contains(type), type == "down" || Self.now() - lastFront > 0.5 else { return }
        lastFront = Self.now()
        let list = RemoteList.windows()
        guard let ours = list.first(where: { $0.id == window }) else { return }
        let place = CGEvent(source: nil)?.location ?? .zero
        let top = type == "key" || type == "text" ? list.first { $0.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier } : list.first { $0.frame.contains(place) }
        guard top?.id != window else { return }
        AX.raise(window, of: ours.pid)
        usleep(120_000)
    }
    private func answer(_ question: [String: Any]) {
        var out: [String: Any]
        do {
            let now = lock.withLock { open }
            guard now.state == .unlocked else { throw RemoteProblem("locked", "This Mac is locked.") }
            guard wantsControl else { throw RemoteProblem("grant", "Your device may only see this Mac.") }
            if question["clipboard"] == nil, question["ask"] as? String != "clipboard", !RemotePermission.control { throw RemoteProblem("permission", "Allow cState Remote to control this Mac in System Settings first.") }
            if let window = (question["bring"] as? NSNumber)?.uint32Value {
                guard RemoteDesk.shared.bring(window) else { throw RemoteProblem("gone", "This window did not move to the virtual desktop.") }
                out = ["ok": true]
            } else { out = try controls.answer(question, window: now.window, area: now.area) }
            // A Mac that locked in the meantime tells nothing.
            guard RemoteLock.shared.state == .unlocked else { throw RemoteProblem("locked", "This Mac is locked.") }
        } catch {
            let problem = error as? RemoteProblem ?? RemoteProblem("failed", "This did not work.")
            out = ["code": problem.code, "error": problem.text]
        }
        out["n"] = question["n"] ?? 0
        channel.send("Y", json: out)
    }

    // MARK: What the phone sees

    private func begin() {
        guard !isEnded else { return }
        flow = RemoteFlow(bitrate: Double(maxWidth * maxHeight) * 2)
        lockUsed = RemoteLock.shared.state
        let list = lists()
        lastList = list as NSDictionary
        channel.send("R", json: list.merging(["control": canControl, "locked": lockUsed != .unlocked, "source": lockUsed == .unlocked ? json(wanted) : json(.main), "permissions": RemoteApp.shared.permissions]) { a, _ in a })
        apply()
        let new = DispatchSource.makeTimerSource(queue: work)
        new.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        new.setEventHandler { [weak self] in self?.tick() }
        new.resume()
        timer = new
    }
    private var canControl: Bool {
        guard wantsControl, RemotePermission.control else { return false }
        return lockUsed == .unlocked || (lockUsed == .locked && RemoteRights.shared.unlock)
    }
    private func lists() -> [String: Any] {
        ["displays": RemoteList.displays(), "windows": RemoteLock.shared.state == .unlocked ? RemoteList.json(RemoteList.windows()) : []]
    }
    private func json(_ source: RemoteSource) -> [String: Any] {
        switch source {
        case .display(let id): return ["type": "display", "id": Int(id)]
        case .window(let id): return ["type": "window", "id": Int(id)]
        case .virtual(let width, let height, let scale): return ["type": "virtual", "width": width, "height": height, "scale": scale]
        }
    }

    /// Brings the pictures in line with what the phone wants and what the lock allows.
    private func apply() {
        guard !isEnded else { return }
        let state = RemoteLock.shared.state
        if state != lockUsed {
            // Nothing that a phone holds stays down when the Mac locks or opens.
            typing.async { [self] in input.releaseAll() }
            lockUsed = state
            stopPictures()
        }
        if case .virtual = wanted {} else if deskSize != nil { RemoteDesk.shared.leave(id); desk = nil; deskSize = nil }
        let new = state == .unlocked ? choose() : state == .locked ? .display(CGMainDisplayID()) : nil
        if new != target { stopPictures(); target = new }
        guard let new, measure(new) else { publish(); return info() }
        publish()
        if isPaused { stopPictures() } else if let pictures { pictures.resize(size, fps: fps) } else { startPictures(new) }
        info()
    }
    private func choose() -> Target? {
        switch wanted {
        case .display(let id):
            if CGDisplayIsActive(id) != 0 { return .display(id) }
            note = "This display is not connected any more."
        case .window(let id):
            if RemoteList.window(id) != nil { return .window(id) }
            note = "This window is closed."
        case .virtual(let width, let height, let scale):
            if let desk, deskSize == wanted { return .display(desk) }
            guard !isOpeningDesk else { return nil }
            isOpeningDesk = true
            let asked = wanted
            RemoteDesk.shared.open(id, width: width, height: height, scale: scale, gone: { [weak self] in
                self?.work.async { guard let self, !self.isEnded else { return }; self.desk = nil; self.deskSize = nil; self.wanted = .main; self.note = "The virtual desktop ended."; self.apply() }
            }, done: { [weak self] result in
                self?.work.async {
                    guard let self, !self.isEnded else { return }
                    self.isOpeningDesk = false
                    switch result {
                    case .success(let id): self.desk = id; self.deskSize = asked
                    case .failure(let problem): if self.wanted == asked { self.wanted = .main; self.note = problem.text }
                    }
                    self.apply()
                }
            })
            return nil
        }
        wanted = .main
        return .display(CGMainDisplayID())
    }
    /// The place of the source on this Mac, and the size of the pictures. False when the source is gone.
    private func measure(_ target: Target) -> Bool {
        var scale = 2.0
        func sharpness(_ id: CGDirectDisplayID) -> Double { CGDisplayCopyDisplayMode(id).map { Double($0.pixelWidth) / Double(max(1, $0.width)) } ?? 2 }
        switch target {
        case .display(let id): area = CGDisplayBounds(id); scale = sharpness(id)
        case .window(let id):
            guard let window = RemoteList.window(id) else { return false }
            area = window.frame
            var display = CGMainDisplayID(), count: UInt32 = 0
            CGGetDisplaysWithPoint(CGPoint(x: area.midX, y: area.midY), 1, &display, &count)
            scale = sharpness(count > 0 ? display : CGMainDisplayID())
        }
        guard area.width >= 1, area.height >= 1 else { return false }
        points = area.size
        let fit = min(1, Double(maxWidth) / (area.width * scale), Double(maxHeight) / (area.height * scale))
        // The colors of HEVC need even sizes.
        size = CGSize(width: max(64, Int(area.width * scale * fit) / 2 * 2), height: max(64, Int(area.height * scale * fit) / 2 * 2))
        return true
    }
    private func publish() {
        var window: CGWindowID?
        if case .window(let id) = target { window = id }
        lock.withLock { open = (target == nil ? .zero : area, window, lockUsed) }
    }
    private func forgetNote(_ round: Int) {
        work.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, !self.isEnded, round == self.noteRound else { return }
            self.note = nil
            self.info()
        }
    }
    private func info() {
        var source = RemoteSource.main
        switch target {
        case .window(let id): source = .window(id)
        case .display(let id): source = id == desk ? wanted : .display(id)
        case nil: if lockUsed == .unlocked { source = wanted }
        }
        let away = lockUsed == .away ? "Another user has the screen of this Mac now." : nil
        let missing = wantsControl && !RemotePermission.control ? "Allow cState Remote to control this Mac in System Settings." : nil
        let new: [String: Any] = [
            "locked": lockUsed != .unlocked, "source": json(source), "width": Int(size.width), "height": Int(size.height),
            "points": ["width": Int(points.width), "height": Int(points.height)], "control": canControl, "note": (away ?? note ?? missing).map { $0 as Any } ?? NSNull(),
        ]
        guard lastInfo != new as NSDictionary else { return }
        lastInfo = new as NSDictionary
        channel.send("I", json: new)
    }

    // MARK: Pictures

    private func startPictures(_ target: Target) {
        part += 1
        let part = part
        needsKey = true
        let new: RemotePictures
        #if REMOTE_TESTS
        if CommandLine.arguments.contains("--test-pattern") { new = RemoteTestPictures() } else { new = capture(target) }
        #else
        new = capture(target)
        #endif
        pictures = new
        new.start(size, fps: fps, on: work, picture: { [weak self] buffer in
            guard let self, part == self.part, !self.isEnded else { return }
            self.newest = buffer; self.isNew = true; self.polish = 3; self.failures = 0
            self.lastPicture = Self.now()
            self.pump()
        }, end: { [weak self] error in
            guard let self, part == self.part, !self.isEnded else { return }
            self.failed(error)
        })
    }
    private func capture(_ target: Target) -> RemotePictures {
        switch target { case .display(let id): return RemoteCapture(.display(id)); case .window(let id): return RemoteCapture(.window(id)) }
    }
    private func stopPictures() {
        part += 1
        pictures?.stop()
        pictures = nil; newest = nil; isNew = false; polish = 0
    }
    private func failed(_ error: Error?) {
        stopPictures()
        let code = (error as NSError?).flatMap { $0.domain == SCStreamErrorDomain ? $0.code : nil }
        if code == SCStreamError.Code.userDeclined.rawValue { return stop(RemoteProblem("permission", "Allow cState to see the screen in System Settings on the Mac.")) }
        // -3817: a person pressed Stop in the menu bar of macOS.
        if code == -3817 { return stop(RemoteProblem("stopped", "Somebody ended this on the Mac.")) }
        failures += 1
        if failures > 5 { return stop(RemoteProblem("failed", "macOS does not give the picture of the screen. Try again.")) }
        work.asyncAfter(deadline: .now() + 0.3 * Double(failures)) { [self] in if pictures == nil { apply() } }
    }

    /// Encodes the newest picture when the way to the phone is free. Older ones that waited are never sent.
    private func pump(again: Bool = false) {
        let now = Self.now()
        guard !isEnded, !isPaused, let newest, isNew || needsKey || again, RemoteLock.shared.state == lockUsed, flow.mayEncode(now) else { return }
        let width = CVPixelBufferGetWidth(newest), height = CVPixelBufferGetHeight(newest)
        if encoder?.width != width || encoder?.height != height {
            encoder = RemoteEncoder(width: width, height: height, fps: fps, bitrate: flow.bitrate)
            needsKey = true
        }
        guard let encoder else { return stop(RemoteProblem("failed", "This Mac cannot make a video of this size.")) }
        encoder.use(flow.bitrate)
        let part = part, isKey = needsKey
        isNew = false; needsKey = false
        flow.begin(now)
        encoder.encode(newest, at: UInt64((now - start) * 1_000_000), isKey: isKey, on: work) { [weak self] picture in
            guard let self, !self.isEnded else { return }
            // A picture from before a lock or of another source stays here. The next one then needs no other picture.
            guard let picture, part == self.part, !self.isPaused, RemoteLock.shared.state == self.lockUsed else {
                self.flow.drop()
                if picture != nil || isKey { self.needsKey = true }
                return
            }
            if let format = picture.format { self.channel.send("G", format) }
            let number = self.flow.send(picture.data.count, isKey: picture.isKey, Self.now())
            var data = Data(capacity: picture.data.count + 13)
            data.append(big: number); data.append(picture.isKey ? 1 : 0); data.append(big: picture.time); data.append(picture.data)
            self.channel.send("V", data)
            self.pump()
        }
    }

    private func tick() {
        ticks += 1
        // A picture that rests gets sharp with a few more rounds. After that nothing goes out.
        if polish > 0, !isNew, flow.onTheWay == 0, Self.now() - lastPicture > 0.12 { polish -= 1; lastPicture = Self.now(); pump(again: true) }
        if isNew || needsKey { pump() }
        sendPointer()
        if ticks % 15 == 0, case .window = target, !isPaused {
            let old = (size, area)
            if let target, !measure(target) { apply() } else if old != (size, area) { publish(); if old.0 != size { pictures?.resize(size, fps: fps) }; info() }
        }
        if ticks % 60 == 0 {
            if case .display(let id) = target, CGDisplayIsActive(id) == 0 || CGDisplayBounds(id) != area { apply() }
            let list = lists()
            if lastList != list as NSDictionary { lastList = list as NSDictionary; channel.send("L", json: list) }
            info()
        }
    }
    private func sendPointer() {
        guard target != nil, !isPaused, !area.isEmpty, RemoteLock.shared.state == lockUsed, let now = CGEvent(source: nil)?.location else { return }
        let place = CGPoint(x: (now.x - area.minX) / area.width, y: (now.y - area.minY) / area.height)
        guard place != lastPointer, (0...1).contains(place.x), (0...1).contains(place.y) else { return }
        lastPointer = place
        var data = Data()
        data.append(big: Float(place.x).bitPattern); data.append(big: Float(place.y).bitPattern)
        channel.send("P", data)
    }
}
