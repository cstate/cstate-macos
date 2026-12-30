import AppKit
import Combine
import Network
import SwiftUI

/// Owns the readers. Everything in it runs on one queue, so the page never waits for a reader.
private final class NetworkEngine: @unchecked Sendable {
    enum Work: Equatable { case none, page, totals }
    private let queue = DispatchQueue(label: "app.cstate.network", qos: .utility)
    private let owners = AppOwners()
    private lazy var book = NetworkBook(owners: owners, companies: .shared)
    private lazy var top = NetTop(queue: queue) { [weak self] sample, isFirst in self?.take(sample, isFirst) }
    #if !APP_STORE
    private lazy var watch = NetworkWatch(queue: queue) { [weak self] pid, name in _ = self?.owners.owner(pid, name: name) }
    #endif
    private var work = Work.none
    private var range: ClosedRange<Date>?
    private var portLoop: DispatchSourceTimer?
    /// The table of the daily totals. It opens only when the person keeps them.
    private var store: HistoryStore?
    private var keepsDays = 0, hidden: Set<String> = [], savedAt = Date()
    var onSnapshot: (NetworkSnapshot) -> Void = { _ in }
    var onPorts: ([NetworkSnapshot.Port]?) -> Void = { _ in }
    var onDays: ([HistoryStore.NetworkDay]) -> Void = { _ in }

    func set(_ new: Work) {
        queue.async { [self] in
            guard new != work else { return }
            save()
            work = new
            top.stop(); portLoop?.cancel(); portLoop = nil
            #if !APP_STORE
            watch.stop()
            #endif
            switch new {
            case .none: break
            case .totals: top.start(.totals, every: 60)
            case .page:
                #if !APP_STORE
                watch.start()
                #endif
                top.start(.connections, every: 3)
                let loop = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
                loop.schedule(deadline: .now(), repeating: 30, leeway: .seconds(3))
                loop.setEventHandler { [weak self, weak loop] in
                    let found = NetTop.listeners()
                    if found == nil { loop?.schedule(deadline: .now() + 5, repeating: 30, leeway: .seconds(3)) }
                    self?.queue.async { guard let self, self.work == .page else { return }; self.onPorts(found.map(self.book.ports)) }
                }
                portLoop = loop; loop.resume()
            }
        }
    }
    func forget() { queue.async { [self] in book.forget(); range = nil; if work == .page { top.start(.connections, every: 3) } } }
    func show(_ range: ClosedRange<Date>?) { queue.async { [self] in self.range = range; onSnapshot(book.snapshot(range)) } }
    func setSites(_ site: @escaping (NetworkTuple) -> String?) { queue.async { [self] in book.site = site } }

    private func take(_ sample: NetworkSample, _ isFirst: Bool) {
        guard work == .page else { if work == .totals { book.add(totals: sample, isFirst: isFirst); save() }; return }
        let finish: ([(NetworkSample.Connection, Bool)]) -> Void = { [weak self] short in
            guard let self, self.work == .page else { return }
            self.book.add(sample, short: short, isFirst: isFirst)
            self.onSnapshot(self.book.snapshot(self.range))
            if Date().timeIntervalSince(self.savedAt) > 60 { self.save() }
        }
        #if APP_STORE
        finish([])
        #else
        watch.read { finish($0.map { ($0.sample, $0.isOver) }) }
        #endif
    }

    // MARK: Daily totals

    func keep(_ days: Int, without hidden: Set<String>) {
        queue.async { [self] in
            self.hidden = hidden
            if days == 0, keepsDays != 0 { try? store?.deleteNetwork() }
            keepsDays = days
            if days == 0 { _ = book.takeUnsaved(); store = nil; onDays([]) } else { if store == nil { store = try? HistoryStore(); _ = book.takeUnsaved() }; save(); readDays() }
        }
    }
    func hide(_ app: String, all hidden: Set<String>) { queue.async { [self] in self.hidden = hidden; try? store?.deleteNetwork(app: app); readDays() } }
    func deleteDays() { queue.async { [self] in _ = book.takeUnsaved(); try? store?.deleteNetwork(); readDays() } }
    /// Also the last way out, when cState quits.
    func saveNow() { queue.sync { save() } }
    private func save() {
        savedAt = Date()
        let apps = book.takeUnsaved().filter { !hidden.contains($0.id) }
        guard keepsDays > 0, let store, !apps.isEmpty else { return }
        try? store.addNetwork(day: NetworkDays.key(savedAt), apps, keepFrom: NetworkDays.key(savedAt, back: keepsDays - 1))
        if work == .page { readDays() }
    }
    private func readDays() { onDays((try? store?.networkDays()) ?? []) }
}

enum NetworkDays {
    /// Such as 2026-12-23, by the calendar of the person.
    static func key(_ date: Date, back: Int = 0) -> String {
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Calendar.current.date(byAdding: .day, value: -back, to: date) ?? date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}

/// The speed over time. It changes more often than the lists, so only the parts that show it listen to it.
@MainActor final class NetworkPace: ObservableObject {
    struct Point: Equatable { let time: Date, down: Double, up: Double }
    @Published fileprivate(set) var points: [Point] = []
}

/// What the Network page shows. It reads by app only while the page is open.
@MainActor final class NetworkModel: ObservableObject {
    static let shared = NetworkModel()
    /// Shows the Network page in the main window. The app sets it.
    var openPage: () -> Void = {}

    typealias Point = NetworkPace.Point
    struct Link: Equatable { var name = "", isOffline = false }

    /// Nil until the first sample is in.
    @Published private(set) var snapshot: NetworkSnapshot?
    /// The speed of the whole Mac, from the same counters as the tile.
    let pace = NetworkPace()
    private var line: [Point] { get { pace.points } set { if newValue != pace.points { pace.points = newValue } } }
    @Published private(set) var ports: [NetworkSnapshot.Port]?
    @Published private(set) var link = Link()
    @Published private(set) var isPaused = false
    /// The time that the person picked on the line.
    @Published private(set) var range: ClosedRange<Date>?
    /// The apps that the person does not want to see, by id.
    @Published private(set) var hidden = UserDefaults.standard.dictionary(forKey: hiddenKey) as? [String: String] ?? [:]
    /// For how many days cState keeps the total of each app. 0 keeps nothing.
    @Published private(set) var keepsDays = UserDefaults.standard.integer(forKey: daysKey)
    @Published private(set) var days: [HistoryStore.NetworkDay] = []
    /// False while the window is hidden. cState then reads on, but it draws nothing.
    var isSeen = true { didSet { if isSeen, !oldValue, let latest { snapshot = latest; follow() } } }

    private static let hiddenKey = "csNetworkHiddenV1", daysKey = "csNetworkDaysV1"
    static let keepsLine: TimeInterval = NetworkBook.keeps
    private let engine = NetworkEngine()
    private var latest: NetworkSnapshot?
    private var pages = 0, isClosed = false
    private var stats: AnyCancellable?
    private var path: NWPathMonitor?
    private var pending: [Point] = []

    private init() {
        engine.onSnapshot = { [weak self] new in Task { @MainActor in self?.take(new) } }
        engine.onPorts = { [weak self] new in Task { @MainActor in if let self, self.isOpen, new != self.ports { self.ports = new } } }
        engine.onDays = { [weak self] new in Task { @MainActor in if let self, new != self.days { self.days = new } } }
        if keepsDays > 0 { engine.keep(keepsDays, without: Set(hidden.keys)) }
        #if !APP_STORE
        let sites = SiteNames.shared
        engine.setSites { sites.name($0) }
        #endif
    }
    private var isOpen: Bool { pages > 0 && !isClosed }

    /// Puts the readers in the state that the page, the pause and the settings ask for.
    private func settle() {
        let isOn = CSMacTracking.shared.isOn(.network)
        engine.set(!isOn ? .none : isOpen && !isPaused ? .page : keepsDays > 0 && !isPaused ? .totals : .none)
        #if !APP_STORE
        SiteNames.shared.follow(isOn && isOpen && !isPaused)
        #endif
    }

    /// The app calls this once, so the daily totals go on while the page is closed.
    func appStarted() { settle() }
    func appStops() { if keepsDays > 0 { engine.saveNow() } }

    func start() {
        pages += 1
        guard pages == 1 else { return }
        isPaused = false; isSeen = true; isClosed = false
        line = CSMacStats.shared.history.compactMap(Self.point)
        stats = CSMacStats.shared.$history.sink { [weak self] history in if let last = history.last.flatMap(Self.point) { self?.add(last) } }
        watchPath()
        settle()
    }
    func stop() {
        pages = max(pages - 1, 0)
        guard pages == 0 else { return }
        settle(); forget()
        stats = nil; path?.cancel(); path = nil
        line = []; pending = []; ports = nil
    }
    /// A window that closes keeps its views, so the page itself does not hear of it.
    func windowClosed(_ closed: Bool) {
        guard pages > 0, closed != isClosed else { return }
        isClosed = closed; settle()
        if closed { forget(); line = []; pending = []; ports = nil } else { line = CSMacStats.shared.history.compactMap(Self.point) }
    }

    private static func point(_ r: MacReading) -> Point? { r.down.map { Point(time: r.time, down: $0, up: r.up ?? 0) } }
    private func add(_ point: Point) {
        guard !isPaused, !isClosed, point.time > (pending.last ?? line.last)?.time ?? .distantPast else { return }
        pending.append(point)
        if isSeen { follow() }
    }
    private func follow() {
        guard !pending.isEmpty, let end = pending.last?.time else { return }
        line = (line + pending).filter { end.timeIntervalSince($0.time) <= Self.keepsLine }
        pending = []
    }
    private func take(_ new: NetworkSnapshot) {
        guard isOpen, new.range == range else { return }
        latest = new
        if isSeen { snapshot = new }
    }

    // MARK: What the person does

    func setPaused(_ paused: Bool) { guard paused != isPaused else { return }; isPaused = paused; settle() }
    func pick(_ new: ClosedRange<Date>?) {
        guard new != range else { return }
        range = new
        engine.show(new)
    }
    /// Drops everything that the page counted. The daily totals stay, because they have their own way out.
    func forget() { range = nil; snapshot = nil; latest = nil; engine.forget() }
    func forgetAll() { forget(); engine.deleteDays() }
    func hide(_ app: AppOwner) { hidden[app.id] = app.name; saveHidden(); engine.hide(app.id, all: Set(hidden.keys)) }
    func show(_ id: String) { hidden[id] = nil; saveHidden(); engine.keep(keepsDays, without: Set(hidden.keys)) }
    private func saveHidden() { UserDefaults.standard.set(hidden, forKey: Self.hiddenKey) }
    func keep(_ days: Int) {
        guard days != keepsDays else { return }
        keepsDays = days
        UserDefaults.standard.set(days, forKey: Self.daysKey)
        engine.keep(days, without: Set(hidden.keys))
        settle()
    }
    /// The person turned the network readings off or on. Off leaves nothing behind.
    func trackingChanged(isOn: Bool) {
        if !isOn { keep(0); forget(); line = []; pending = []; ports = nil }
        settle()
    }

    private func watchPath() {
        let path = NWPathMonitor()
        path.pathUpdateHandler = { [weak self] now in
            let kind = now.availableInterfaces.first.map { first -> String in
                switch first.type {
                case .wifi: now.isExpensive ? "Wi-Fi from a phone hotspot" : "Wi-Fi"
                case .wiredEthernet: "Ethernet"
                case .cellular: "Mobile network"
                default: first.name.hasPrefix("utun") || first.name.hasPrefix("ipsec") || first.name.hasPrefix("ppp") ? "VPN" : "Connected"
                }
            } ?? ""
            let link = Link(name: kind + (now.isConstrained ? " in Low Data Mode" : ""), isOffline: now.status != .satisfied)
            Task { @MainActor in if let self, self.link != link { self.link = link } }
        }
        path.start(queue: .global(qos: .utility))
        self.path = path
    }
}

enum NetworkFormat {
    static func bytes(_ bytes: UInt64) -> String {
        let n = Double(bytes)
        func short(_ value: Double, _ unit: String) -> String { value.formatted(.number.precision(.fractionLength(value < 9.95 ? 1 : 0))) + " " + unit }
        return bytes < 1_000 ? "\(bytes) B" : n < 999_500 ? "\(Int((n / 1_000).rounded())) KB" : n < 999_500_000 ? short(n / 1e6, "MB") : short(n / 1e9, "GB")
    }
    static func both(_ received: UInt64, _ sent: UInt64) -> String { "↓ \(bytes(received))  ↑ \(bytes(sent))" }
    static func delay(_ seconds: Double) -> String { seconds < 0.001 ? "under 1 ms" : seconds < 1 ? "\(Int((seconds * 1_000).rounded())) ms" : seconds.formatted(.number.precision(.fractionLength(1))) + " s" }
}
