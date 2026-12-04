import SwiftUI
import MapKit
import CoreLocation

final class MapState: ObservableObject {
    var region = MKCoordinateRegion(center: .init(latitude: 52.0, longitude: 19.4),
                                    span: .init(latitudeDelta: 8, longitudeDelta: 8))
    var width: CGFloat = 390
    var zoom: Int {
        let z = log2(360.0 * Double(width) / 256.0 / max(region.span.longitudeDelta, 1e-6))
        return max(0, min(Config.maxZoom, Int(z.rounded())))
    }
}

struct MapView: UIViewRepresentable {
    let state: MapState

    func makeCoordinator() -> Coordinator { Coordinator(state) }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.addOverlay(WMSTileOverlay(), level: .aboveRoads)
        m.setRegion(state.region, animated: false)
        m.showsUserLocation = true
        m.showsCompass = true
        m.showsScale = true
        m.isRotateEnabled = false
        context.coordinator.location.requestWhenInUseAuthorization()

        // Przycisk „pokaż moją pozycję” (centruje mapę na GPS)
        let b = MKUserTrackingButton(mapView: m)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.layer.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.85).cgColor
        b.layer.cornerRadius = 6
        m.addSubview(b)
        NSLayoutConstraint.activate([
            b.topAnchor.constraint(equalTo: m.safeAreaLayoutGuide.topAnchor, constant: 12),
            b.trailingAnchor.constraint(equalTo: m.trailingAnchor, constant: -12),
        ])
        return m
    }
    func updateUIView(_ uiView: MKMapView, context: Context) {}

    final class Coordinator: NSObject, MKMapViewDelegate {
        let state: MapState
        let location = CLLocationManager()
        init(_ s: MapState) { state = s }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            (overlay as? MKTileOverlay).map(MKTileOverlayRenderer.init) ?? MKOverlayRenderer(overlay: overlay)
        }
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            state.region = mapView.region
            state.width = mapView.bounds.width
        }
    }
}

struct ContentView: View {
    @StateObject private var manager = OfflineManager()
    @StateObject private var mapState = MapState()
    @State private var showDownload = false
    @State private var showList = false

    var body: some View {
        ZStack(alignment: .bottom) {
            MapView(state: mapState).ignoresSafeArea()

            VStack(spacing: 10) {
                if manager.isDownloading {
                    VStack(spacing: 6) {
                        ProgressView(value: Double(manager.done), total: Double(max(manager.total, 1)))
                        Text("Pobieranie \(manager.done)/\(manager.total)" +
                             (manager.failed > 0 ? " (błędy: \(manager.failed))" : ""))
                            .font(.footnote)
                        Button("Anuluj", role: .destructive) { manager.cancel() }
                    }
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
                HStack(spacing: 12) {
                    Button { showDownload = true } label: {
                        Label("Zapisz widoczny obszar", systemImage: "arrow.down.circle.fill")
                    }
                    .disabled(manager.isDownloading)
                    Button { showList = true } label: {
                        Label("Offline (\(manager.packages.count))", systemImage: "internaldrive")
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .sheet(isPresented: $showDownload) {
            DownloadSheet(manager: manager, region: mapState.region, currentZoom: mapState.zoom)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showList) { PackagesSheet(manager: manager) }
    }
}

struct DownloadSheet: View {
    @ObservedObject var manager: OfflineManager
    let region: MKCoordinateRegion
    let currentZoom: Int
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Obszar " + Date().formatted(date: .abbreviated, time: .omitted)
    @State private var maxZoom: Int

    init(manager: OfflineManager, region: MKCoordinateRegion, currentZoom: Int) {
        self.manager = manager; self.region = region; self.currentZoom = currentZoom
        _maxZoom = State(initialValue: min(Config.maxZoom, currentZoom + 2))
    }

    private var count: Int { TileMath.count(region, zmin: currentZoom, zmax: maxZoom) }
    private var tooBig: Bool { count > Config.maxTilesPerDownload }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Nazwa", text: $name)
                Stepper("Maks. przybliżenie: \(maxZoom)", value: $maxZoom, in: currentZoom...Config.maxZoom)
                Section {
                    Text("Poziomy \(currentZoom)–\(maxZoom), kafelków: \(count)")
                    Text("Szacunkowo ok. \(ByteCountFormatter.string(fromByteCount: Int64(count * Config.approxBytesPerTile), countStyle: .file))")
                    if tooBig {
                        Text("Za dużo kafelków (limit \(Config.maxTilesPerDownload)). Przybliż mapę lub zmniejsz maks. przybliżenie.")
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Zapis offline")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Zamknij") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Pobierz") {
                        manager.start(name: name, region: region, zmin: currentZoom, zmax: maxZoom)
                        dismiss()
                    }.disabled(tooBig || count == 0)
                }
            }
        }
    }
}

struct PackagesSheet: View {
    @ObservedObject var manager: OfflineManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if manager.packages.isEmpty {
                    Text("Brak zapisanych obszarów.").foregroundStyle(.secondary)
                }
                ForEach(manager.packages) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.headline)
                        Text("Poziomy \(p.zmin)–\(p.zmax) • \(p.tiles) kafelków • " +
                             ByteCountFormatter.string(fromByteCount: p.bytes, countStyle: .file))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .onDelete(perform: manager.delete)
            }
            .navigationTitle("Mapy offline")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Gotowe") { dismiss() } } }
        }
    }
}
