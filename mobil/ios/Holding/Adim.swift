import CoreMotion
import UIKit

/// Devriyede adım sayacı (sunucu: src/lib/is/devriye-adim.ts; Android Adim.kt karşılığı). iPhone'un hareket işlemcisi (CMPedometer)
/// verilen andan bu yana atılan adımı sayar: uygulama bir "çapa" anı tutar (6 günden eskiyse yenilenir), okuma çapadan beri atılan
/// adımdır, dönem çapanın kendisidir (çapa değişince sunucu eski okumayla karşılaştırmaz). Okuma sayfaya yazılır (window.__holdingAdim)
/// ve okutmayla gider; adım geçmişi saklanmaz. İzin (Hareket ve Fitness) yalnız devriye ekranı açılınca sorulur; verilmezse okuma boş
/// gider, devriye eskisi gibi çalışır. Müşteri uygulamasında yok.
final class Adim {
    static let paylasilan = Adim()
    private let p = CMPedometer()
    private var calisiyor = false
    private var capa = Date.distantPast
    private var son: Int?
    /// Sayfaya yazan (AnaEkran; ana iş parçacığında çağrılır)
    var yaz: ((String) -> Void)?

    private init() {
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.tazele()
        }
    }

    private static let EN_ESKI: TimeInterval = 6 * 24 * 3600   // CMPedometer en çok 7 gün geriye sayar
    /// Devriye ekranı açıldıktan / okutmadan sonra konum gönderimi bu kadar süre adım okumasını da taşır (KonumTakibi)
    private static let DEVRIYE: TimeInterval = 3 * 3600

    /// Devriye ekranı açıldı: saymaya başla (ilk seferde izin sorulur) ve son okumayı sayfaya yaz.
    func baslat(isaretle: Bool = true) {
        guard CMPedometer.isStepCountingAvailable() else { return }
        let durum = CMPedometer.authorizationStatus()
        guard durum != .denied, durum != .restricted else { return }
        if isaretle { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "adimDevriye") }
        if calisiyor, Date().timeIntervalSince(capa) > Adim.EN_ESKI { p.stopUpdates(); calisiyor = false }
        if !calisiyor {
            capa = capaAl()
            calisiyor = true
            p.startUpdates(from: capa) { [weak self] v, e in
                guard let v, e == nil else { return }
                DispatchQueue.main.async { self?.guncelle(v.numberOfSteps.intValue) }
            }
        }
        tazele()
    }

    /// Uygulama öne gelince / sayfa yeniden açılınca çapadan bu yana atılan adımı hemen sor (güncelleme yalnız yeni adımda gelir).
    func tazele() {
        guard calisiyor else { return }
        let c = capa
        p.queryPedometerData(from: c, to: Date()) { [weak self] v, e in
            guard let v, e == nil else { return }
            DispatchQueue.main.async { if self?.capa == c { self?.guncelle(v.numberOfSteps.intValue) } }
        }
    }

    /// Mesai konumuyla birlikte gidecek okuma ({"adim":N,"donem":"i-…"}): yalnız izin verilmişse (burada izin sorulmaz) ve devriye ekranı son
    /// 3 saatte açıldıysa; değilse nil. Yönetici krokide görevlinin son noktadan ne kadar yürüdüğünü görür (src/lib/is/devriye-canli.ts).
    func oku(_ tamam: @escaping (String?) -> Void) {
        guard CMPedometer.isStepCountingAvailable(), CMPedometer.authorizationStatus() == .authorized,
              Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "adimDevriye") < Adim.DEVRIYE else { tamam(nil); return }
        if !calisiyor || Date().timeIntervalSince(capa) > Adim.EN_ESKI { baslat(isaretle: false) }
        let c = capa
        p.queryPedometerData(from: c, to: Date()) { [weak self] v, e in
            DispatchQueue.main.async {
                guard let self, let v, e == nil, self.capa == c else { tamam(nil); return }
                self.guncelle(v.numberOfSteps.intValue)
                guard let s = self.son else { tamam(nil); return }
                tamam("{\"adim\":\(s),\"donem\":\"i-\(Int(c.timeIntervalSince1970))\"}")
            }
        }
    }

    private func guncelle(_ n: Int) {
        son = max(son ?? 0, n)
        guard let s = son else { return }
        yaz?("window.__holdingAdim={adim:\(s),donem:'i-\(Int(capa.timeIntervalSince1970))'};")
    }

    private func capaAl() -> Date {
        let d = UserDefaults.standard
        let t = d.double(forKey: "adimCapa")
        if t > 0, Date().timeIntervalSince1970 - t < Adim.EN_ESKI { return Date(timeIntervalSince1970: t) }
        let yeni = floor(Date().timeIntervalSince1970)
        d.set(yeni, forKey: "adimCapa")
        son = nil
        return Date(timeIntervalSince1970: yeni)
    }
}
