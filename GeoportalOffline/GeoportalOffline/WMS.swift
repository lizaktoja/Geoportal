import MapKit

enum Config {
    // Adres usługi z zapytania. Jeśli https nie działa, użyj http i dodaj wyjątek ATS (patrz README).
    static let baseURL = "https://mapy.geoportal.gov.pl/wss/service/img/guest/TOPO/MapServer/WMSServer"
    // Nazwa warstwy – SPRAWDŹ w GetCapabilities (baseURL + ?SERVICE=WMS&REQUEST=GetCapabilities).
    static let layers = "Raster"
    static let format = "image/jpeg"
    static let maxZoom = 16
    static let maxTilesPerDownload = 15_000
    static let approxBytesPerTile = 30_000
}

// MARK: - Matematyka kafelków (Web Mercator, EPSG:3857)
enum TileMath {
    static let origin = 20037508.342789244

    static func bbox(_ p: MKTileOverlayPath) -> (Double, Double, Double, Double) {
        let size = 2 * origin / pow(2.0, Double(p.z))
        let minX = -origin + Double(p.x) * size
        let maxY = origin - Double(p.y) * size
        return (minX, maxY - size, minX + size, maxY)
    }

    static func x(lon: Double, z: Int) -> Int {
        let n = pow(2.0, Double(z))
        return min(Int(n) - 1, max(0, Int(floor((lon + 180) / 360 * n))))
    }

    static func y(lat: Double, z: Int) -> Int {
        let n = pow(2.0, Double(z))
        let l = max(-85.0511, min(85.0511, lat)) * .pi / 180
        return min(Int(n) - 1, max(0, Int(floor((1 - asinh(tan(l)) / .pi) / 2 * n))))
    }

    static func range(_ r: MKCoordinateRegion, z: Int) -> (xs: ClosedRange<Int>, ys: ClosedRange<Int>) {
        let w = r.center.longitude - r.span.longitudeDelta / 2
        let e = r.center.longitude + r.span.longitudeDelta / 2
        let n = r.center.latitude + r.span.latitudeDelta / 2
        let s = r.center.latitude - r.span.latitudeDelta / 2
        return (x(lon: w, z: z)...x(lon: e, z: z), y(lat: n, z: z)...y(lat: s, z: z))
    }

    static func count(_ r: MKCoordinateRegion, zmin: Int, zmax: Int) -> Int {
        guard zmin <= zmax else { return 0 }
        return (zmin...zmax).reduce(0) { acc, z in
            let g = range(r, z: z)
            return acc + g.xs.count * g.ys.count
        }
    }
}

// MARK: - Klient WMS
enum WMSClient {
    static func url(_ p: MKTileOverlayPath) -> URL {
        let b = TileMath.bbox(p)
        var c = URLComponents(string: Config.baseURL)!
        c.queryItems = [
            .init(name: "SERVICE", value: "WMS"),
            .init(name: "VERSION", value: "1.1.1"),
            .init(name: "REQUEST", value: "GetMap"),
            .init(name: "LAYERS", value: Config.layers),
            .init(name: "STYLES", value: ""),
            .init(name: "SRS", value: "EPSG:3857"),
            .init(name: "BBOX", value: String(format: "%.6f,%.6f,%.6f,%.6f", b.0, b.1, b.2, b.3)),
            .init(name: "WIDTH", value: "256"),
            .init(name: "HEIGHT", value: "256"),
            .init(name: "FORMAT", value: Config.format),
        ]
        return c.url!
    }

    static func fetch(_ p: MKTileOverlayPath) async throws -> Data {
        var req = URLRequest(url: url(p))
        req.timeoutInterval = 20
        req.setValue("GeoportalOffline/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        // ArcGIS potrafi zwrócić błąd jako XML z kodem 200 – sprawdzamy typ treści
        guard let h = resp as? HTTPURLResponse, h.statusCode == 200,
              (h.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("image") else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}

// MARK: - Warstwa kafelków: najpierw pamięć offline, potem sieć
final class WMSTileOverlay: MKTileOverlay {
    init() {
        super.init(urlTemplate: nil)
        tileSize = CGSize(width: 256, height: 256)
        canReplaceMapContent = true
        minimumZ = 0
        maximumZ = Config.maxZoom
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL { WMSClient.url(path) }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        if let d = OfflineStore.shared.data(for: path) { result(d, nil); return }
        Task {
            do { result(try await WMSClient.fetch(path), nil) }
            catch { result(nil, error) }
        }
    }
}
