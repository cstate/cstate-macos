import AppKit
import Combine

// What the floating panel shows and how. It holds no views, so the rules can run in a test.

struct CSPanelLayout: Codable, Equatable {
    enum Tab: String, CaseIterable { case prompts, inbox, mac }
    enum PromptOrder: String, CaseIterable { case favoritesFirst, favoritesOnly, mostUsed }
    enum InboxShow: String, CaseIterable { case unreadNeedsYou, needsYou, unread }
    enum Tile: String, CaseIterable { case cpu, memory, swap, storage, battery, network, cooling }
    /// Two half tiles share a row. A large tile has room for a tall graph.
    enum TileSize: String, CaseIterable { case half, wide, large }
    enum TileStyle: String, CaseIterable { case automatic, graph, ring, number }
    enum Control: String, CaseIterable { case keepAwake, lid, displayAwake, sleepDisplay, cooling }
    enum PillShows: String, CaseIterable { case needsYou, cpu, memory, logo }
    enum Width: String, CaseIterable { case small, medium, large; var points: CGFloat { switch self { case .small: 280; case .medium: 320; case .large: 400 } } }
    struct Shortcut: Codable, Equatable { var keyCode: UInt32; var modifiers: UInt; var label: String }

    /// The tabs, tiles and controls that show, in their order.
    var tabs: [Tab] = [.prompts, .inbox, .mac]
    var promptOrder = PromptOrder.favoritesFirst
    var promptsPerPage = 8
    var inboxShow = InboxShow.unreadNeedsYou
    var inboxNote = true
    /// A reading that this Mac does not have hides its tile, so a desktop Mac shows no battery.
    var tiles: [Tile] = [.cpu, .memory, .swap, .storage, .battery]
    /// Only the sizes that the person changed.
    var tileSizes: [Tile: TileSize] = [:]
    var tileStyle = TileStyle.automatic
    var controls: [Control] = [.keepAwake, .sleepDisplay]
    var alertsOff: [MacAlert] = []
    var pillShows = PillShows.needsYou
    var pillDot = true
    var width = Width.medium
    var onTop = true
    var fullScreen = true
    var snap = true
    var fade = false
    var shortcut: Shortcut?

    init() {}
    static let pageSizes = [5, 8, 12]
    var alertsOn: Bool { alertsOff.count < MacAlert.allCases.count }
    func size(_ tile: Tile) -> TileSize { tileSizes[tile] ?? tile.standardSize }
    mutating func resize(_ tile: Tile, _ size: TileSize) { tileSizes[tile] = size == tile.standardSize ? nil : size }
    mutating func move(_ tile: Tile, by step: Int) {
        guard let now = tiles.firstIndex(of: tile), tiles.indices.contains(now + step) else { return }
        tiles.remove(at: now); tiles.insert(tile, at: now + step)
    }
    /// A narrow panel has no room for a readable graph, so it shows rings.
    var drawnStyle: TileStyle { tileStyle == .automatic ? (width == .small ? .ring : .graph) : tileStyle }

    private enum Key: String, CodingKey {
        case tabs, promptOrder, promptsPerPage, inboxShow, inboxNote, tiles, tileSizes, tileStyle, controls, alertsOff, pillShows, pillDot, width, onTop, fullScreen, snap, fade, shortcut
    }
    /// Each part is read alone. A missing or unknown part keeps its default, so an old or a newer value still opens a usable panel.
    init(from decoder: Decoder) throws {
        self.init()
        let box = try decoder.container(keyedBy: Key.self)
        func one<T: RawRepresentable>(_ key: Key, _ value: inout T) where T.RawValue == String { if let raw = try? box.decode(String.self, forKey: key), let new = T(rawValue: raw) { value = new } }
        func list<T: RawRepresentable & Hashable>(_ key: Key, _ value: inout [T]) where T.RawValue == String {
            guard let raw = try? box.decode([String].self, forKey: key) else { return }
            var seen = Set<T>()
            value = raw.compactMap(T.init).filter { seen.insert($0).inserted }
        }
        func flag(_ key: Key, _ value: inout Bool) { if let new = try? box.decode(Bool.self, forKey: key) { value = new } }
        // Notes are prompts now, so a saved Notes tab becomes the Prompts tab.
        if let raw = try? box.decode([String].self, forKey: .tabs) { var seen = Set<Tab>(); tabs = raw.compactMap { Tab(rawValue: $0 == "notes" ? "prompts" : $0) }.filter { seen.insert($0).inserted } }
        if tabs.isEmpty { tabs = CSPanelLayout().tabs }
        one(.promptOrder, &promptOrder)
        if let size = try? box.decode(Int.self, forKey: .promptsPerPage), Self.pageSizes.contains(size) { promptsPerPage = size }
        one(.inboxShow, &inboxShow); flag(.inboxNote, &inboxNote)
        // Temperature and Fans were two tiles. Cooling shows both.
        if let raw = try? box.decode([String].self, forKey: .tiles) { var seen = Set<Tile>(); tiles = raw.compactMap { Tile(rawValue: ["temperature", "fans"].contains($0) ? "cooling" : $0) }.filter { seen.insert($0).inserted } }
        for (tile, size) in (try? box.decode([String: String].self, forKey: .tileSizes)) ?? [:] { if let tile = Tile(rawValue: tile), let size = TileSize(rawValue: size), tile.sizes.contains(size) { resize(tile, size) } }
        one(.tileStyle, &tileStyle); list(.controls, &controls); list(.alertsOff, &alertsOff)
        one(.pillShows, &pillShows); flag(.pillDot, &pillDot); one(.width, &width)
        flag(.onTop, &onTop); flag(.fullScreen, &fullScreen); flag(.snap, &snap); flag(.fade, &fade)
        shortcut = try? box.decode(Shortcut.self, forKey: .shortcut)
    }
    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(tabs.map(\.rawValue), forKey: .tabs); try box.encode(promptOrder.rawValue, forKey: .promptOrder); try box.encode(promptsPerPage, forKey: .promptsPerPage)
        try box.encode(inboxShow.rawValue, forKey: .inboxShow); try box.encode(inboxNote, forKey: .inboxNote)
        try box.encode(tiles.map(\.rawValue), forKey: .tiles); try box.encode(Dictionary(uniqueKeysWithValues: tileSizes.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: .tileSizes); try box.encode(tileStyle.rawValue, forKey: .tileStyle); try box.encode(controls.map(\.rawValue), forKey: .controls)
        try box.encode(alertsOff.map(\.rawValue), forKey: .alertsOff); try box.encode(pillShows.rawValue, forKey: .pillShows); try box.encode(pillDot, forKey: .pillDot)
        try box.encode(width.rawValue, forKey: .width); try box.encode(onTop, forKey: .onTop); try box.encode(fullScreen, forKey: .fullScreen)
        try box.encode(snap, forKey: .snap); try box.encode(fade, forKey: .fade); try box.encodeIfPresent(shortcut, forKey: .shortcut)
    }
}

extension CSPanelLayout.Tab { var title: String { switch self { case .prompts: "Prompts"; case .inbox: "Inbox"; case .mac: "Mac" } } }
extension CSPanelLayout.PromptOrder { var title: String { switch self { case .favoritesFirst: "Favorites first"; case .favoritesOnly: "Favorites only"; case .mostUsed: "Most used" } } }
extension CSPanelLayout.InboxShow { var title: String { switch self { case .unreadNeedsYou: "Unread that need you"; case .needsYou: "All that need you"; case .unread: "All unread" } } }
extension CSPanelLayout.Tile {
    var title: String { switch self { case .cpu: "CPU"; case .memory: "Memory"; case .swap: "Swap"; case .storage: "Storage"; case .battery: "Battery"; case .network: "Network"; case .cooling: "Cooling" } }
    /// The battery line needs the whole width. It says nothing more on a large tile.
    var standardSize: CSPanelLayout.TileSize { self == .battery ? .wide : .half }
    var sizes: [CSPanelLayout.TileSize] { self == .battery ? [.half, .wide] : CSPanelLayout.TileSize.allCases }
}
extension CSPanelLayout.TileSize { var title: String { rawValue.capitalized } }
extension CSPanelLayout.TileStyle { var title: String { switch self { case .automatic: "Fit the width"; case .graph: "Graph"; case .ring: "Ring"; case .number: "Number only" } } }
extension CSPanelLayout.Control { var title: String { switch self { case .keepAwake: "Keep this Mac awake"; case .lid: "Also with the lid closed"; case .displayAwake: "Keep the display awake"; case .sleepDisplay: "Blackout display"; case .cooling: "Cooling" } } }
extension CSPanelLayout.PillShows { var title: String { switch self { case .needsYou: "Inbox count"; case .cpu: "CPU"; case .memory: "Memory"; case .logo: "Logo only" } } }
extension CSPanelLayout.Width { var title: String { rawValue.capitalized } }

/// The saved layout. Every change shows at once and is saved.
@MainActor final class CSPanelStore: ObservableObject {
    static let shared = CSPanelStore()
    private static let key = "csPanelLayoutV1"
    private let defaults: UserDefaults
    @Published var layout: CSPanelLayout { didSet { if layout != oldValue { save(); if !resetting { beforeReset = nil } } } }
    private var resetting = false
    /// The layout before a reset, for Undo.
    @Published private(set) var beforeReset: CSPanelLayout?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(CSPanelLayout.self, from: $0) } ?? CSPanelLayout()
    }
    private func save() { if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: Self.key) } }
    func reset() { let old = layout; resetting = true; layout = CSPanelLayout(); resetting = false; beforeReset = old }
    func undoReset() { if let old = beforeReset { layout = old; beforeReset = nil } }
}
