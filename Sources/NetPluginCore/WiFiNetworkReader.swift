import CoreLocation
import CoreWLAN
import Foundation

/// Best-effort lookup of the Wi-Fi network currently carrying traffic.
///
/// macOS can hide the SSID from apps that have not been granted Location
/// Services access. In that case, or when the Mac is using Ethernet, traffic is
/// grouped under `fallbackName` instead of inventing a network name.
public enum WiFiNetworkReader {
    public static let fallbackName = "其他网络"

    @MainActor private static var locationManager: CLLocationManager?

    /// macOS can hide the SSID until the app is allowed to use Location
    /// Services. Ask once, non-blockingly; if the user declines we keep using
    /// the fallback bucket.
    @MainActor
    public static func requestLocationAuthorizationIfNeeded() {
        let manager = locationManager ?? CLLocationManager()
        locationManager = manager
        guard manager.authorizationStatus == .notDetermined else { return }
        manager.requestWhenInUseAuthorization()
    }

    @MainActor
    public static func currentNetworkName() -> String {
        guard let interface = CWWiFiClient.shared().interface(),
              interface.powerOn(),
              let ssid = interface.ssid()
        else {
            return fallbackName
        }

        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallbackName : trimmed
    }
}
