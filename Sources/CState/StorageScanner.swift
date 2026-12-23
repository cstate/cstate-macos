import AppKit
import Darwin
import Foundation

// Reads how much room every folder takes. It reads names, sizes and dates, never the inside of a file, and nothing leaves this Mac.

/// A folder or a large file. Small things in a folder are counted together, so a disk with ten million files stays light.
final class StorageNode: Identifiable {
    enum Kind { case folder, file
        /// The small things of a folder, counted together.
        case small
        /// Room that is in use but that cState cannot read.
        case hidden }
    let name: String
    let kind: Kind
    private(set) weak var parent: StorageNode?
    fileprivate(set) var bytes: Int64
    fileprivate(set) var count: Int
    /// The newest change inside, in seconds since 1970.
    fileprivate(set) var changed: Int
    fileprivate(set) var children: [StorageNode] = []
    /// The path of a node that does not take it from its parent: the top one.
    private let base: String?

    init(name: String, kind: Kind, bytes: Int64 = 0, count: Int = 0, changed: Int = 0, base: String? = nil) {
        self.name = name; self.kind = kind; self.bytes = bytes; self.count = count; self.changed = changed; self.base = base
    }

    var id: ObjectIdentifier { ObjectIdentifier(self) }
    /// Empty for a node that is no place on the disk.
    var path: String {
        if let base { return base }
        guard kind == .folder || kind == .file, let above = parent?.path, !above.isEmpty else { return "" }
        return above == "/" ? "/" + name : above + "/" + name
    }
    var changedDate: Date? { changed > 0 ? Date(timeIntervalSince1970: TimeInterval(changed)) : nil }
    var isPlace: Bool { kind == .folder || kind == .file }
    /// From the top to this node.
    var line: [StorageNode] { (parent?.line ?? []) + [self] }

    func add(_ new: [StorageNode]) {
        new.forEach { $0.parent = self }
        children = (children + new).sorted { $0.bytes > $1.bytes }
    }
    func find(_ path: String) -> StorageNode? {
        let own = self.path
        if path == own { return self }
        // The home folder stands beside the folder that holds it.
        if let near = children.first(where: { $0.base.map { path == $0 || path.hasPrefix($0 + "/") } ?? false }) { return near.find(path) }
        guard path.hasPrefix(own == "/" ? "/" : own + "/") else { return nil }
        var node = self
        for part in path.dropFirst(own == "/" ? 1 : own.count + 1).split(separator: "/") {
            guard let next = node.children.first(where: { $0.isPlace && $0.name == part }) else { return nil }
            node = next
        }
        return node
    }
    /// Takes the node out and gives its room back in every folder above it.
    func leave() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        self.parent = nil
        var above: StorageNode? = parent
        while let node = above { node.bytes -= bytes; node.count -= count; node.parent?.children.sort { $0.bytes > $1.bytes }; above = node.parent }
    }
}

struct StorageVolume: Equatable {
    let name: String
    let total: Int64
    let free: Int64
    var used: Int64 { total - free }
    static func read(_ path: String = NSHomeDirectory()) -> StorageVolume? {
        CStateStorageSnapshot.read(at: URL(fileURLWithPath: path)).map { StorageVolume(name: $0.name, total: $0.totalBytes, free: $0.availableBytes) }
    }
}

struct StorageScan {
    let top: StorageNode
    let volume: StorageVolume
    /// The folders that hold a `.git`.
    let repos: [String]
    /// True when the scan left out the places that macOS protects.
    let isLimited: Bool
    let seconds: Double
}

/// Walks a disk with a few threads. Each folder is one task. A folder is done when all folders in it are done.
final class StorageScanner {
    /// What the page shows while the scan runs.
    struct Progress { var bytes: Int64 = 0, items = 0, tops: [(name: String, bytes: Int64)] = [] }

    /// Smaller things join the small ones of their folder.
    private static let least: Int64 = 1_000_000

    private final class Folder {
        let name: String, parent: Folder?
        /// The place in `tops` that this folder counts for.
        let lane: Int
        var waits = 1
        var bytes: Int64 = 0, count = 0, changed = 0
        var small: Int64 = 0, smallCount = 0, smallChanged = 0
        var kept: [StorageNode] = []
        init(_ name: String, _ parent: Folder?, lane: Int) { self.name = name; self.parent = parent; self.lane = lane }
        var path: String {
            var parts: [String] = [], now: Folder? = self
            while let folder = now { parts.append(folder.name); now = folder.parent }
            return parts.last == "/" ? "/" + parts.dropLast().reversed().joined(separator: "/") : parts.reversed().joined(separator: "/")
        }
    }
    private struct Link: Hashable { let device: Int32, file: UInt64 }

    private let root: String, home: String
    private let isLimited: Bool
    private let condition = NSCondition()
    private var todo: [Folder] = []
    private var isOver = false, isStopped = false
    private var links = Set<Link>(), repos: [String] = []
    private var lanes: [(name: String, bytes: Int64)] = [], seenBytes: Int64 = 0, seenItems = 0
    private var result: StorageNode?
    private var devices = Set<Int32>()
    private let skipped: Set<String>
    private let started = Date()

    /// The places that macOS asks about or refuses without Full Disk Access.
    /// A limited scan does not open them, so no dialog comes up in the middle of it.
    static func protected(home: String) -> [String] {
        ["Desktop", "Documents", "Downloads", "Music", "Movies/TV", "Library/Containers", "Library/Group Containers", "Library/Daemon Containers", "Library/Mobile Documents", "Library/CloudStorage",
         "Library/Mail", "Library/Messages", "Library/Safari", "Library/Calendars", "Library/Reminders", "Library/Photos", "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB", ".Trash"].map { home + "/" + $0 }
    }

    init(root: String = "/", home: String = NSHomeDirectory(), isLimited: Bool) {
        self.root = root; self.home = home; self.isLimited = isLimited
        // Every place once: the Data volume shows through links at the top, and other disks are not this disk.
        var skipped: Set<String> = ["/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/cores", "/.vol", "/.nofollow", "/.resolve"]
        if isLimited { skipped.formUnion(Self.protected(home: home)) }
        self.skipped = skipped
        for place in [root, "/System/Volumes/Data"] { var info = stat(); if (root == "/" || place == root), stat(place, &info) == 0 { devices.insert(info.st_dev) } }
    }

    var progress: Progress {
        condition.lock(); defer { condition.unlock() }
        return Progress(bytes: seenBytes, items: seenItems, tops: lanes)
    }
    func stop() { condition.lock(); isStopped = true; isOver = true; condition.broadcast(); condition.unlock() }

    /// Blocks until the walk is over. Nil when it was stopped.
    func run() -> StorageScan? {
        todo = [Folder(root, nil, lane: -1)]
        let group = DispatchGroup()
        // The disk answers a few questions at a time. More threads only wait for each other, and that costs power.
        for _ in 0..<min(max(ProcessInfo.processInfo.activeProcessorCount / 2, 4), 6) {
            group.enter()
            let thread = Thread { [self] in work(); group.leave() }
            thread.qualityOfService = .userInitiated; thread.stackSize = 1 << 20
            thread.start()
        }
        group.wait()
        guard !isStopped, let top = result, let volume = StorageVolume.read(root) else { return nil }
        if root == "/" {
            // What is in use but was not seen: snapshots, swap, other people's files, and what macOS keeps to itself.
            let rest = volume.used - top.bytes
            if rest > Self.least { top.add([StorageNode(name: "Hidden from cState", kind: .hidden, bytes: rest)]); top.bytes += rest }
            Self.lift(home, in: top)
        }
        return StorageScan(top: top, volume: volume, repos: repos.sorted(), isLimited: isLimited, seconds: Date().timeIntervalSince(started))
    }

    /// Puts the home folder at the top of the disk. "Users" between them says nothing, and takes a ring of the map.
    private static func lift(_ home: String, in top: StorageNode) {
        guard let users = top.children.first(where: { $0.name == "Users" }), let own = users.children.first(where: { "/Users/" + $0.name == home }) else { return }
        let lifted = StorageNode(name: own.name, kind: .folder, bytes: own.bytes, count: own.count, changed: own.changed, base: home)
        lifted.add(own.children)
        users.children.removeAll { $0 === own }
        users.bytes -= own.bytes; users.count -= own.count
        if users.bytes < least { top.children.removeAll { $0 === users }; top.bytes -= users.bytes; top.count -= users.count }
        top.add([lifted])
    }

    private func work() {
        // A file that is only in iCloud stays there: without this, looking at it could download it.
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        let size = 256 * 1_024, buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            condition.lock()
            while todo.isEmpty && !isOver { condition.wait() }
            guard !isOver, let folder = todo.popLast() else { condition.unlock(); return }
            condition.unlock()
            autoreleasepool { read(folder, buffer, size) }
        }
    }

    private func read(_ folder: Folder, _ buffer: UnsafeMutableRawPointer, _ size: Int) {
        let path = folder.path
        var names: [String] = [], shared: [(link: Link, name: String, bytes: Int64, changed: Int)] = [], isRepo = false
        let file = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if file >= 0 {
            defer { close(file) }
            var wanted = attrlist()
            wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            wanted.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FILEID | ATTR_CMN_ERROR)
            wanted.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE)
            while true {
                let found = getattrlistbulk(file, &wanted, buffer, size, 0)
                if found <= 0 { break }
                var entry = UnsafeRawPointer(buffer)
                for _ in 0..<found {
                    var at = entry + 4
                    let given = at.loadUnaligned(as: attribute_set_t.self); at += MemoryLayout<attribute_set_t>.size
                    let next = entry + Int(entry.loadUnaligned(as: UInt32.self))
                    defer { entry = next }
                    if given.commonattr & attrgroup_t(ATTR_CMN_ERROR) != 0 { if at.loadUnaligned(as: UInt32.self) != 0 { continue }; at += 4 }
                    guard given.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 else { continue }
                    let place = at.loadUnaligned(as: attrreference_t.self), nameAt = at + Int(place.attr_dataoffset); at += MemoryLayout<attrreference_t>.size
                    var device: Int32 = 0, type: UInt32 = 0, changed = 0, id: UInt64 = 0
                    if given.commonattr & attrgroup_t(ATTR_CMN_DEVID) != 0 { device = at.loadUnaligned(as: Int32.self); at += 4 }
                    if given.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 { type = at.loadUnaligned(as: UInt32.self); at += 4 }
                    if given.commonattr & attrgroup_t(ATTR_CMN_MODTIME) != 0 { changed = at.loadUnaligned(as: timespec.self).tv_sec; at += MemoryLayout<timespec>.size }
                    if given.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 { id = at.loadUnaligned(as: UInt64.self); at += 8 }
                    let name = String(cString: nameAt.assumingMemoryBound(to: CChar.self))
                    if type == VDIR.rawValue {
                        if name == ".git" { isRepo = true }
                        if devices.contains(device), !skipped.contains(path == "/" ? "/" + name : path + "/" + name) { names.append(name) }
                        continue
                    }
                    var ways: UInt32 = 1, bytes: Int64 = 0
                    if given.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 { ways = at.loadUnaligned(as: UInt32.self); at += 4 }
                    if given.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 { bytes = at.loadUnaligned(as: Int64.self) }
                    if ways > 1 { shared.append((Link(device: device, file: id), name, bytes, changed)); continue }
                    count(name, bytes, changed, in: folder)
                }
            }
        }

        condition.lock(); defer { condition.unlock() }
        // A file with more than one name takes its room once.
        for item in shared { count(item.name, links.insert(item.link).inserted ? item.bytes : 0, item.changed, in: folder) }
        if isRepo { repos.append(path) }
        seenBytes += folder.bytes; seenItems += folder.count
        if folder.lane >= 0 { lanes[folder.lane].bytes += folder.bytes }
        if !names.isEmpty {
            folder.waits += names.count
            for name in names {
                var lane = folder.lane
                // The live picture shows the folders of the top, and of the home folder one level deeper.
                if folder.parent == nil { lane = lanes.count; lanes.append((name, 0)) }
                todo.append(Folder(name, folder, lane: lane))
            }
            if names.count == 1 { condition.signal() } else { condition.broadcast() }
        }
        finish(folder)
    }

    private func count(_ name: String, _ bytes: Int64, _ changed: Int, in folder: Folder) {
        folder.count += 1; folder.bytes += bytes; folder.changed = max(folder.changed, changed)
        if bytes >= Self.least { folder.kept.append(StorageNode(name: name, kind: .file, bytes: bytes, count: 1, changed: changed)) }
        else { folder.small += bytes; folder.smallCount += 1; folder.smallChanged = max(folder.smallChanged, changed) }
    }

    /// Runs with the lock held.
    private func finish(_ start: Folder) {
        var folder = start
        while true {
            folder.waits -= 1
            guard folder.waits == 0 else { return }
            let node = StorageNode(name: folder.name, kind: .folder, bytes: folder.bytes, count: folder.count, changed: folder.changed, base: folder.parent == nil ? root : nil)
            if folder.bytes >= Self.least || folder.parent == nil {
                if folder.small > 0 { folder.kept.append(StorageNode(name: folder.smallCount == 1 ? "1 small item" : "\(folder.smallCount.formatted()) small items", kind: .small, bytes: folder.small, count: folder.smallCount, changed: folder.smallChanged)) }
                node.add(folder.kept)
            }
            guard let parent = folder.parent else { result = node; isOver = true; condition.broadcast(); return }
            parent.bytes += folder.bytes; parent.count += folder.count; parent.changed = max(parent.changed, folder.changed)
            if folder.bytes >= Self.least { parent.kept.append(node) } else { parent.small += folder.bytes; parent.smallCount += max(folder.count, 1); parent.smallChanged = max(parent.smallChanged, folder.changed) }
            folder = parent
        }
    }
}

/// Full Disk Access lets cState read every place on the disk. Only the person can give it, in System Settings.
enum StorageAccess {
    static var isFull: Bool {
        #if APP_STORE
        return false
        #else
        // To try the file also puts cState in the list of System Settings. It must be a file that exists:
        // macOS 27 has no TCC.db in the home folder, and a missing file asks macOS nothing.
        let file = open("/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY | O_CLOEXEC)
        guard file >= 0 else { return false }
        close(file); return true
        #endif
    }
    /// Tries the file first, so cState is in the list when System Settings opens.
    static func openSettings() {
        _ = isFull
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
    }
}
