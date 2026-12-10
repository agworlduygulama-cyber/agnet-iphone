import CoreLocation
import WebKit

/// Mesai sırasında konum, YALNIZ uygulama açıkken: sayfa mesaiye başlayınca konumTakibiBaslat der; "kullanırken" izniyle konum
/// güncellemesi başlar, 2 dakikada bir /api/m/konum'a gönderilir. Arka plan konum modu yoktur (App Store 2.5.4: konumu yalnız
/// personel takibi için arka planda kullanmak kabul edilmiyor): uygulama arkaya geçince iOS güncellemeyi durdurur, öne gelince
/// sürer. Sunucu "takip: false" derse (paydos, mesai dışı) ya da sayfa konumTakibiDurdur derse durur. Mesai dışında konum alınmaz.
final class KonumTakibi: NSObject, CLLocationManagerDelegate {
    static let paylasilan = KonumTakibi()
    private let lm = CLLocationManager()
    private var koken = ""
    private var son = Date.distantPast
    private(set) var acik = false

    override init() {
        super.init()
        lm.delegate = self
        lm.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        lm.distanceFilter = 25
        lm.pausesLocationUpdatesAutomatically = false
        lm.activityType = .otherNavigation
    }

    func baslat(koken: String) {
        self.koken = koken
        if lm.authorizationStatus == .notDetermined { lm.requestWhenInUseAuthorization() }
        guard lm.authorizationStatus == .authorizedWhenInUse || lm.authorizationStatus == .authorizedAlways else { return }
        acik = true
        lm.startUpdatingLocation()
    }

    func durdur() {
        acik = false
        lm.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if !koken.isEmpty, !acik, m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways { baslat(koken: koken) }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard acik, let k = l.last, Date().timeIntervalSince(son) >= 110 else { return }
        son = Date()
        gonder(k)
    }

    private func gonder(_ k: CLLocation) {
        // Devriyedeyken adım okuması da gider (Adim.swift → oku); değilse yalnız konum
        Adim.paylasilan.oku { adim in self.gonder(k, adim: adim) }
    }

    private func gonder(_ k: CLLocation, adim: String?) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cerezler in
            guard let u = URL(string: self.koken + "/api/m/konum"), let host = u.host else { return }
            let cerez = cerezler.filter { host.hasSuffix($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            guard !cerez.isEmpty else { return }
            var r = URLRequest(url: u)
            r.httpMethod = "POST"
            r.timeoutInterval = 15
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(self.koken, forHTTPHeaderField: "Origin")
            r.setValue(cerez, forHTTPHeaderField: "Cookie")
            var govde: [String: Any] = ["lat": k.coordinate.latitude, "lng": k.coordinate.longitude, "acc": k.horizontalAccuracy]
            if let adim { govde["adim_sayaci"] = adim }
            r.httpBody = try? JSONSerialization.data(withJSONObject: govde)
            URLSession.shared.dataTask(with: r) { veri, yanit, _ in
                let durum = (yanit as? HTTPURLResponse)?.statusCode ?? 0
                if durum == 401 { DispatchQueue.main.async { self.durdur() }; return }
                if let veri, let j = try? JSONSerialization.jsonObject(with: veri) as? [String: Any], j["takip"] as? Bool == false {
                    DispatchQueue.main.async { self.durdur() }
                }
            }.resume()
        }
    }
}
