import CoreLocation
import Foundation

/// A location fix plus the text/links we put in alerts.
struct LocationReport {
    let location: CLLocation
    let address: String?

    var coords: String {
        String(format: "%.6f,%.6f", location.coordinate.latitude, location.coordinate.longitude)
    }

    /// Apple Maps link (opens Maps on iPhone, Google Maps-compatible elsewhere via the browser).
    var mapURL: String { "https://maps.apple.com/?ll=\(coords)&q=My%20Mac" }

    /// Same link with the comma escaped, safe inside ntfy's comma-separated Actions header.
    var mapURLForHeader: String { mapURL.replacingOccurrences(of: ",", with: "%2C") }

    var text: String {
        let age = Int(-location.timestamp.timeIntervalSinceNow)
        var s = "📍 \(coords) (±\(Int(location.horizontalAccuracy)) m"
        s += age > 90 ? ", \(age / 60) min old)" : ")"
        if let address { s += "\nnear \(address)" }
        s += "\n\(mapURL)"
        return s
    }
}

/// Wraps CoreLocation. Must be used from the main thread.
final class Locator: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private(set) var last: CLLocation?
    private var waiters: [(CLLocation?) -> Void] = []
    var onAuthorizationChange: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    var status: CLAuthorizationStatus { manager.authorizationStatus }
    var isAuthorized: Bool { status == .authorizedAlways || status.rawValue == 3 /* authorizedWhenInUse */ }

    func requestPermission() { manager.requestAlwaysAuthorization() }

    /// While lost, keep a fresh fix so alerts don't have to wait for one.
    func setTracking(_ on: Bool) {
        if on && isAuthorized { manager.startUpdatingLocation() } else { manager.stopUpdatingLocation() }
    }

    /// A recent location (≤ maxAge old), or a fresh one within `timeout`, plus a best-effort address.
    func report(maxAge: TimeInterval = 120, timeout: TimeInterval = 6, _ done: @escaping (LocationReport?) -> Void) {
        guard isAuthorized else {
            log("location: not authorized")
            done(nil)
            return
        }
        fix(maxAge: maxAge, timeout: timeout) { loc in
            guard let loc else { done(nil); return }
            var finished = false
            let finish: (String?) -> Void = { addr in
                guard !finished else { return }
                finished = true
                done(LocationReport(location: loc, address: addr))
            }
            self.geocoder.reverseGeocodeLocation(loc) { marks, _ in
                DispatchQueue.main.async {
                    let m = marks?.first
                    let parts = [m?.subThoroughfare.map { "\($0) \(m?.thoroughfare ?? "")" } ?? m?.thoroughfare,
                                 m?.locality, m?.administrativeArea].compactMap { $0 }
                    finish(parts.isEmpty ? nil : parts.joined(separator: ", "))
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { finish(nil) } // don't let geocoding delay alerts
        }
    }

    private func fix(maxAge: TimeInterval, timeout: TimeInterval, _ done: @escaping (CLLocation?) -> Void) {
        if let l = last, -l.timestamp.timeIntervalSinceNow <= maxAge { done(l); return }
        waiters.append(done)
        manager.requestLocation()
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { self.flush() } // fall back to whatever we have
    }

    private func flush() {
        let w = waiters
        waiters = []
        w.forEach { $0(last) }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let l = locations.last { last = l }
        flush()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        log("location: \(error.localizedDescription)")
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthorizationChange?()
    }
}
