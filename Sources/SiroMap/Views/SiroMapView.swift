/**
 * وظيفة الملف: توفير واجهة عرض الخريطة SiroMapView لنظام iOS تدعم العرض ثنائي وثلاثي الأبعاد (2D & 3D).
 *
 * تعرض الخريطة بمحرك Siro الأصلي (MapLibre Native fork مع التضاريس ثلاثية الأبعاد) عبر MLNMapView،
 * لا عبر WKWebView ولا عبر مكتبة MapLibre JS من unpkg.
 */
import Foundation
import SwiftUI
import MapLibre

#if canImport(UIKit)
import UIKit
public typealias SiroBaseView = UIView
#elseif canImport(AppKit)
import AppKit
public typealias SiroBaseView = NSView
#endif

public protocol SiroMapViewDelegate: AnyObject {
    func mapView(_ mapView: SiroMapView, didTapAt coordinate: SiroLatLng)
    func mapView(_ mapView: SiroMapView, didChangeCameraPosition position: SiroCameraPosition)
    func mapViewDidFinishLoading(_ mapView: SiroMapView)
}

/// Adds the Siro key to requests to Siro's own hosts (tiles and places). Other hosts never get it.
///
/// MapLibre has no per-request hook (MLNNetworkConfigurationDelegate only supplies a session), so the
/// key is added by a URLProtocol registered on the session configuration that MapLibre uses.
final class SiroNetworkKeyProtocol: URLProtocol {
    private static let handledMarker = "SiroNetworkKeyHandled"
    private static let session = URLSession(configuration: .default)
    private var dataTask: URLSessionDataTask?

    static func install() {
        let config = MLNNetworkConfiguration.sharedManager.sessionConfiguration ?? URLSessionConfiguration.default
        var classes = config.protocolClasses ?? []
        if !classes.contains(where: { $0 == SiroNetworkKeyProtocol.self }) {
            classes.insert(SiroNetworkKeyProtocol.self, at: 0)
        }
        config.protocolClasses = classes
        MLNNetworkConfiguration.sharedManager.sessionConfiguration = config
    }

    static func keyed(_ url: URL) -> URL? {
        let key = SiroMaps.shared.apiKey
        guard !key.isEmpty,
              let host = url.host,
              host == "intaleqapp.com" || host.hasSuffix(".intaleqapp.com"),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let items = comps.queryItems ?? []
        if items.contains(where: { $0.name == "key" || $0.name == "api_key" }) {
            return nil
        }
        comps.queryItems = items + [URLQueryItem(name: "key", value: key)]
        return comps.url
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard URLProtocol.property(forKey: handledMarker, in: request) == nil,
              let url = request.url else { return false }
        return keyed(url) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        guard let mutable = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest,
              let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        URLProtocol.setProperty(true, forKey: Self.handledMarker, in: mutable)
        mutable.url = Self.keyed(url) ?? url
        dataTask = Self.session.dataTask(with: mutable as URLRequest) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                self.client?.urlProtocol(self, didFailWithError: error)
                return
            }
            if let response = response {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            if let data = data {
                self.client?.urlProtocol(self, didLoad: data)
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }
        dataTask?.resume()
    }

    override func stopLoading() {
        dataTask?.cancel()
        dataTask = nil
    }
}

/**
 * High-performance iOS Map View displaying Siro 2D & 3D vector maps on the Siro native engine.
 * Compatible with Google Maps SDK GMSMapView conventions.
 *
 * Markers are drawn as symbols with their title as a label. Before 1.3.0 the title was a popup.
 */
public class SiroMapView: SiroBaseView, MLNMapViewDelegate {
    public weak var delegate: SiroMapViewDelegate?
    public private(set) var controller: SiroMapController

    private var mapView: MLNMapView!
    private var styleLoaded: Bool = false
    private var currentStyleURL: String = SiroStyles.terrain
    private var readyCallbacks: [(SiroMapController) -> Void] = []
    private var whenReady: [(MLNMapView) -> Void] = []
    private var markers: [(id: String, coordinate: SiroLatLng, title: String?)] = []
    private var initialCamera: SiroCameraPosition

    /// Set with `set3DMode(_:)`. Read-only so that setting it cannot recurse.
    public private(set) var is3DEnabled: Bool = false

    private static let markerImageName = "siro-pin"
    private static let markerSourceId = "siro-markers"
    private static let markerLayerId = "siro-markers-layer"

    public init(frame: CGRect, camera: SiroCameraPosition = SiroCameraPosition(target: SiroLatLng(latitude: 31.9539, longitude: 35.9106), zoom: 12.0)) {
        self.controller = SiroMapController()
        self.initialCamera = camera
        super.init(frame: frame)
        setupMap()
    }

    required init?(coder: NSCoder) {
        self.controller = SiroMapController()
        self.initialCamera = SiroCameraPosition(target: SiroLatLng(latitude: 31.9539, longitude: 35.9106), zoom: 12.0)
        super.init(coder: coder)
        setupMap()
    }

    private func setupMap() {
        SiroNetworkKeyProtocol.install()

        let map = MLNMapView(frame: bounds)
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.delegate = self
        map.zoomLevel = Double(initialCamera.zoom)
        map.setCenter(
            CLLocationCoordinate2D(latitude: initialCamera.target.latitude, longitude: initialCamera.target.longitude),
            zoomLevel: Double(initialCamera.zoom),
            animated: false
        )
        #if canImport(UIKit)
        map.backgroundColor = UIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        map.addGestureRecognizer(tap)
        #endif
        addSubview(map)
        mapView = map
        applyStyle(currentStyleURL)
    }

    #if canImport(UIKit)
    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: mapView)
        let coordinate = mapView.convert(point, toCoordinateFrom: mapView)
        delegate?.mapView(self, didTapAt: SiroLatLng(latitude: coordinate.latitude, longitude: coordinate.longitude))
        controller.onMapTap?(SiroLatLng(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }
    #endif

    // MARK: - MLNMapViewDelegate

    public func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
        setupStyle(style)
    }

    public func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
        let center = mapView.centerCoordinate
        let pitch = Double(mapView.camera.pitch)
        let bearing = mapView.direction
        SiroTelemetryService.shared.recordPosition(
            latitude: center.latitude,
            longitude: center.longitude,
            speedKmH: 0.0,
            heading: bearing
        )
        let pos = SiroCameraPosition(
            target: SiroLatLng(latitude: center.latitude, longitude: center.longitude),
            zoom: Float(mapView.zoomLevel),
            viewingAngle: pitch,
            bearing: bearing
        )
        delegate?.mapView(self, didChangeCameraPosition: pos)
        controller.onCameraMove?(pos)
        controller.onCameraIdle?()
    }

    /// Runs after every style load (the engine drops sources and layers when the style changes).
    private func setupStyle(_ style: MLNStyle) {
        if let pin = Self.makePinImage() {
            style.setImage(pin, forName: Self.markerImageName)
        }
        let source = MLNShapeSource(identifier: Self.markerSourceId, shape: nil, options: nil)
        style.addSource(source)

        let layer = MLNSymbolStyleLayer(identifier: Self.markerLayerId, source: source)
        layer.iconImageName = NSExpression(forConstantValue: Self.markerImageName)
        layer.iconAllowsOverlap = NSExpression(forConstantValue: true)
        layer.text = NSExpression(forKeyPath: "title")
        layer.textOffset = NSExpression(forConstantValue: NSValue(cgVector: CGVector(dx: 0, dy: 1.4)))
        layer.textAnchor = NSExpression(forConstantValue: "top")
        style.addLayer(layer)

        styleLoaded = true
        refreshMarkers()

        let queued = whenReady
        whenReady.removeAll()
        queued.forEach { $0(mapView) }

        if !readyCallbacks.isEmpty {
            let callbacks = readyCallbacks
            readyCallbacks.removeAll()
            callbacks.forEach { $0(controller) }
        }
        delegate?.mapViewDidFinishLoading(self)
    }

    /// Runs `block` now when the style is loaded, else once it is.
    private func withMap(_ block: @escaping (MLNMapView) -> Void) {
        if styleLoaded, let map = mapView {
            block(map)
        } else {
            whenReady.append(block)
        }
    }

    private func refreshMarkers() {
        guard let source = mapView?.style?.source(withIdentifier: Self.markerSourceId) as? MLNShapeSource else { return }
        let features: [MLNPointFeature] = markers.map { marker in
            let feature = MLNPointFeature()
            feature.coordinate = CLLocationCoordinate2D(latitude: marker.coordinate.latitude, longitude: marker.coordinate.longitude)
            feature.attributes = ["id": marker.id, "title": marker.title ?? ""]
            return feature
        }
        source.shape = MLNShapeCollectionFeature(shapes: features)
    }

    private static func makePinImage() -> UIImage? {
        #if canImport(UIKit)
        let size: CGFloat = 64
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        let image = renderer.image { ctx in
            let rect = CGRect(x: 4, y: 4, width: size - 8, height: size - 8)
            UIColor(red: 0, green: 0.443, blue: 0.890, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: rect)
            UIColor.white.setStroke()
            ctx.cgContext.setLineWidth(5)
            ctx.cgContext.strokeEllipse(in: rect)
        }
        return image
        #else
        return nil
        #endif
    }

    // MARK: - Public API

    public func getMapAsync(completion: @escaping (SiroMapController) -> Void) {
        if styleLoaded {
            completion(controller)
        } else {
            readyCallbacks.append(completion)
        }
    }

    public func set3DMode(_ enabled: Bool) {
        is3DEnabled = enabled
        withMap { map in
            let camera = MLNMapCamera(
                lookingAtCenter: map.centerCoordinate,
                altitude: map.camera.altitude,
                pitch: enabled ? 65 : 0,
                heading: enabled ? -35 : 0
            )
            map.setCamera(camera, animated: true)
        }
    }

    public func setStyle(styleUrl: String) {
        currentStyleURL = styleUrl
        styleLoaded = false
        applyStyle(styleUrl)
    }

    private func applyStyle(_ styleUrl: String) {
        if styleUrl.hasPrefix("http://") || styleUrl.hasPrefix("https://") {
            SiroStyleLoader.shared.resolve(url: styleUrl) { [weak self] json in
                guard let self = self, self.currentStyleURL == styleUrl else { return }
                if let json = json {
                    self.mapView?.styleJSON = json
                } else {
                    self.mapView?.styleURL = URL(string: styleUrl)
                }
            }
        } else {
            mapView?.styleURL = URL(string: styleUrl)
        }
    }

    public func setMapType(_ mapType: SiroMapType) {
        switch mapType {
        case .terrain:
            setStyle(styleUrl: SiroStyles.terrain)
        case .dark:
            setStyle(styleUrl: SiroStyles.dark)
        case .satellite:
            setStyle(styleUrl: SiroStyles.satellite)
        case .normal, .light:
            setStyle(styleUrl: SiroStyles.normal)
        case .none:
            break
        }
    }

    public func animateCamera(to coordinate: SiroLatLng, zoom: Float? = nil, pitch: Double? = nil, bearing: Double? = nil) {
        withMap { map in
            let center = CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
            let camera = map.camera
            let next = MLNMapCamera(
                lookingAtCenter: center,
                altitude: camera.altitude,
                pitch: pitch.map { CGFloat($0) } ?? camera.pitch,
                heading: bearing ?? map.direction
            )
            map.setCamera(next, animated: true)
            if let zoom = zoom {
                map.setZoomLevel(Double(zoom), animated: true)
            }
        }
    }

    public func addMarker(id: String, coordinate: SiroLatLng, title: String? = nil) {
        markers.removeAll { $0.id == id }
        markers.append((id: id, coordinate: coordinate, title: title))
        refreshMarkers()
    }

    public func clearMarkers() {
        markers.removeAll()
        refreshMarkers()
    }
}

// MARK: - SwiftUI Support
#if canImport(UIKit)
public struct SiroMapViewRepresentable: UIViewRepresentable {
    public var camera: SiroCameraPosition
    public var is3D: Bool
    public var mapType: SiroMapType
    public var onMapReady: ((SiroMapView) -> Void)?

    public init(
        camera: SiroCameraPosition = SiroCameraPosition(target: SiroLatLng(latitude: 31.9539, longitude: 35.9106), zoom: 12.0),
        is3D: Bool = false,
        mapType: SiroMapType = .terrain,
        onMapReady: ((SiroMapView) -> Void)? = nil
    ) {
        self.camera = camera
        self.is3D = is3D
        self.mapType = mapType
        self.onMapReady = onMapReady
    }

    public func makeUIView(context: Context) -> SiroMapView {
        let mapView = SiroMapView(frame: .zero, camera: camera)
        mapView.getMapAsync { _ in
            mapView.setMapType(mapType)
            if is3D {
                mapView.set3DMode(true)
            }
            onMapReady?(mapView)
        }
        return mapView
    }

    public func updateUIView(_ uiView: SiroMapView, context: Context) {
        uiView.set3DMode(is3D)
        uiView.setMapType(mapType)
    }
}
#elseif canImport(AppKit)
public struct SiroMapViewRepresentable: NSViewRepresentable {
    public var camera: SiroCameraPosition
    public var is3D: Bool
    public var mapType: SiroMapType
    public var onMapReady: ((SiroMapView) -> Void)?

    public init(
        camera: SiroCameraPosition = SiroCameraPosition(target: SiroLatLng(latitude: 31.9539, longitude: 35.9106), zoom: 12.0),
        is3D: Bool = false,
        mapType: SiroMapType = .terrain,
        onMapReady: ((SiroMapView) -> Void)? = nil
    ) {
        self.camera = camera
        self.is3D = is3D
        self.mapType = mapType
        self.onMapReady = onMapReady
    }

    public func makeNSView(context: Context) -> SiroMapView {
        let mapView = SiroMapView(frame: .zero, camera: camera)
        mapView.getMapAsync { _ in
            mapView.setMapType(mapType)
            if is3D {
                mapView.set3DMode(true)
            }
            onMapReady?(mapView)
        }
        return mapView
    }

    public func updateNSView(_ nsView: SiroMapView, context: Context) {
        nsView.set3DMode(is3D)
        nsView.setMapType(mapType)
    }
}
#endif
