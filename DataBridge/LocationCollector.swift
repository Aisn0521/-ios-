import Foundation
import CoreLocation

final class LocationFetcher: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private let guardFlag = ResumeGuard()
    private var continuation: CheckedContinuation<[String: Any], Never>?
    private var baseInfo: [String: Any] = [:]

    func fetch() async -> [String: Any] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[String: Any], Never>) in
            self.continuation = continuation
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters

            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .authorizedWhenInUse, .authorizedAlways:
                requestOrUseCached()
            default:
                finish(["error": "定位权限未授予"])
            }

            // 放宽到 30 秒：室内冷启动首次定位经常超过 12 秒
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard let self = self else { return }
                if self.baseInfo.isEmpty {
                    if let cached = self.manager.location, abs(cached.timestamp.timeIntervalSinceNow) < 3600 {
                        self.handle(location: cached)
                    } else {
                        self.finish(["error": "定位超时"])
                    }
                } else {
                    self.finish(self.baseInfo)
                }
            }
        }
    }

    private func requestOrUseCached() {
        if let cached = manager.location, abs(cached.timestamp.timeIntervalSinceNow) < 120 {
            handle(location: cached)
        } else {
            manager.requestLocation()
        }
    }

    private func handle(location: CLLocation) {
        baseInfo = [
            "latitude": location.coordinate.latitude,
            "longitude": location.coordinate.longitude,
            "altitude": location.altitude,
            "horizontalAccuracy": location.horizontalAccuracy,
            "timestamp": ISODate.string(location.timestamp)
        ]
        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            guard let self = self else { return }
            var result = self.baseInfo
            if let placemark = placemarks?.first {
                if let value = placemark.country { result["country"] = value }
                if let value = placemark.administrativeArea { result["administrativeArea"] = value }
                if let value = placemark.locality { result["locality"] = value }
                if let value = placemark.subLocality { result["subLocality"] = value }
                if let value = placemark.thoroughfare { result["thoroughfare"] = value }
                if let value = placemark.name { result["name"] = value }
            }
            self.finish(result)
        }
    }

    private func finish(_ result: [String: Any]) {
        guard guardFlag.claim() else { return }
        let continuation = self.continuation
        self.continuation = nil
        continuation?.resume(returning: result)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .notDetermined:
            break
        case .authorizedWhenInUse, .authorizedAlways:
            requestOrUseCached()
        default:
            finish(["error": "定位权限被拒绝"])
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else {
            finish(["error": "没有定位结果"])
            return
        }
        handle(location: location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 室内定位失败时退回最近缓存（1 小时内）
        if let cached = manager.location, abs(cached.timestamp.timeIntervalSinceNow) < 3600 {
            handle(location: cached)
        } else {
            finish(["error": "定位失败：\(error.localizedDescription)"])
        }
    }
}

enum LocationCollector {
    static func collect() async -> [String: Any] {
        let fetcher = LocationFetcher()
        return await fetcher.fetch()
    }
}
