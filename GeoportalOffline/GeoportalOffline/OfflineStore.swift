import Foundation
import MapKit

struct OfflinePackage: Codable, Identifiable {
    var id = UUID()
    var name: String
    var date = Date()
    var zmin: Int
    var zmax: Int
    var tiles: Int
    var bytes: Int64
}

/// Dostęp do zapisanych kafelków (bezpieczny wątkowo – wołany przez MapKit z wielu wątków).
final class OfflineStore: @unchecked Sendable {
    static let shared = OfflineStore()
    let root: URL
    private let lock = NSLock()
    private var ids: [UUID] = []

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("Offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func dir(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func file(_ id: UUID, _ p: MKTileOverlayPath) -> URL {
        dir(id).appendingPathComponent("\(p.z)_\(p.x)_\(p.y).tile")
    }
    func setIDs(_ new: [UUID]) { lock.lock(); ids = new; lock.unlock() }

    func data(for p: MKTileOverlayPath) -> Data? {
        lock.lock(); let current = ids; lock.unlock()
        for id in current {
            if let d = try? Data(contentsOf: file(id, p)) { return d }
        }
        return nil
    }
}

@MainActor
final class OfflineManager: ObservableObject {
    @Published var packages: [OfflinePackage] = []
    @Published var isDownloading = false
    @Published var done = 0
    @Published var total = 0
    @Published var failed = 0

    private let store = OfflineStore.shared
    private var task: Task<Void, Never>?
    private var indexURL: URL { store.root.appendingPathComponent("packages.json") }

    init() {
        if let d = try? Data(contentsOf: indexURL),
           let p = try? JSONDecoder().decode([OfflinePackage].self, from: d) { packages = p }
        store.setIDs(packages.map(\.id))
    }

    private func persist() {
        try? JSONEncoder().encode(packages).write(to: indexURL, options: .atomic)
        store.setIDs(packages.map(\.id))
    }

    func delete(at offsets: IndexSet) {
        for i in offsets { try? FileManager.default.removeItem(at: store.dir(packages[i].id)) }
        packages.remove(atOffsets: offsets)
        persist()
    }

    func cancel() { task?.cancel() }

    func start(name: String, region: MKCoordinateRegion, zmin: Int, zmax: Int) {
        guard !isDownloading else { return }
        var paths: [MKTileOverlayPath] = []
        for z in zmin...zmax {
            let r = TileMath.range(region, z: z)
            for x in r.xs { for y in r.ys {
                paths.append(MKTileOverlayPath(x: x, y: y, z: z, contentScaleFactor: 1))
            } }
        }
        let pkg = OfflinePackage(name: name, zmin: zmin, zmax: zmax, tiles: paths.count, bytes: 0)
        let dir = store.dir(pkg.id)
        total = paths.count; done = 0; failed = 0; isDownloading = true

        task = Task {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var bytes: Int64 = 0
            await withTaskGroup(of: Int?.self) { group in
                var it = paths.makeIterator()
                let id = pkg.id
                for _ in 0..<6 {
                    if let p = it.next() { group.addTask { await Self.fetchAndSave(p, id: id) } }
                }
                while let r = await group.next() {
                    if let n = r { bytes += Int64(n) } else { failed += 1 }
                    done += 1
                    if Task.isCancelled { group.cancelAll(); break }
                    if let p = it.next() { group.addTask { await Self.fetchAndSave(p, id: id) } }
                }
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: dir)
            } else {
                var p = pkg; p.bytes = bytes
                packages.insert(p, at: 0)
                persist()
            }
            isDownloading = false
        }
    }

    nonisolated private static func fetchAndSave(_ p: MKTileOverlayPath, id: UUID) async -> Int? {
        let f = OfflineStore.shared.file(id, p)
        for attempt in 0..<2 {
            if Task.isCancelled { return nil }
            do {
                let d = try await WMSClient.fetch(p)
                try d.write(to: f, options: .atomic)
                return d.count
            } catch {
                if attempt == 0 { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
        }
        return nil
    }
}
