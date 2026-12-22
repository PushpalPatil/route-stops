import CoreLocation
import Foundation

/// Wraps CLLocationManager. Only "when in use" access: nudges use a rough area, not live tracking.
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// 16 Madison Square West, the project's fixed start point. Used until we have a real fix.
    static let home = GeoPoint(lat: 40.7425, lng: -73.9895)

    @Published private(set) var current: GeoPoint?
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined

    private let manager = CLLocationManager()

    override init() {
        super.init()
        authorization = manager.authorizationStatus
        manager.delegate = self
        // Block-level accuracy is enough to suggest places a few minutes away.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    @Published private(set) var isFollowing = false
    /// Set when location access is denied, so the UI can say why there's no blue dot.
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    var origin: GeoPoint { current ?? Self.home }

    /// Continuous updates while a live route is on screen. Every 20 m is plenty for stop suggestions.
    func startFollowing() {
        isFollowing = true
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 20
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            manager.startUpdatingLocation()
        }
    }

    func stopFollowing() {
        isFollowing = false
        manager.stopUpdatingLocation()
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }
    var isUsingFallback: Bool { current == nil }

    func requestLocation() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.requestLocation()
        default:
            break
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.authorization = manager.authorizationStatus
        }
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            if isFollowing { manager.startUpdatingLocation() } else { manager.requestLocation() }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        DispatchQueue.main.async {
            self.current = GeoPoint(lat: c.latitude, lng: c.longitude)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // kCLErrorLocationUnknown (code 0) is temporary: Core Location keeps trying. It's also what the
        // simulator reports until a location is set under Features > Location. Keep the fallback start
        // point meanwhile; the UI says when it's using it.
    }
}

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lng) }
}
