import XCTest
import MapKit
@testable import GeoportalOffline

final class GeoportalOfflineTests: XCTestCase {
    func testWorldTileBBox() {
        let b = TileMath.bbox(MKTileOverlayPath(x: 0, y: 0, z: 0, contentScaleFactor: 1))
        XCTAssertEqual(b.0, -TileMath.origin, accuracy: 0.01)
        XCTAssertEqual(b.3, TileMath.origin, accuracy: 0.01)
        XCTAssertEqual(b.2, TileMath.origin, accuracy: 0.01)
        XCTAssertEqual(b.1, -TileMath.origin, accuracy: 0.01)
    }

    func testTileIndexAtZoom1() {
        XCTAssertEqual(TileMath.x(lon: 10, z: 1), 1)
        XCTAssertEqual(TileMath.x(lon: -10, z: 1), 0)
        XCTAssertEqual(TileMath.y(lat: 52, z: 1), 0)
        XCTAssertEqual(TileMath.y(lat: -52, z: 1), 1)
    }

    func testTileCountGrowsWithZoom() {
        let r = MKCoordinateRegion(center: .init(latitude: 52, longitude: 19),
                                   span: .init(latitudeDelta: 1, longitudeDelta: 1))
        let a = TileMath.count(r, zmin: 10, zmax: 10)
        let b = TileMath.count(r, zmin: 10, zmax: 11)
        XCTAssertGreaterThan(a, 0)
        XCTAssertGreaterThan(b, a)
    }

    func testWMSURL() {
        let u = WMSClient.url(MKTileOverlayPath(x: 1, y: 1, z: 2, contentScaleFactor: 1)).absoluteString
        XCTAssertTrue(u.contains("REQUEST=GetMap"))
        XCTAssertTrue(u.contains("SRS=EPSG:3857"))
        XCTAssertTrue(u.contains("TOPO/MapServer/WMSServer"))
    }
}
