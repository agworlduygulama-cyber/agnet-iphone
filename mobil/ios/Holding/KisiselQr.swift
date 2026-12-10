import Foundation
import CryptoKit

/// İnternetsiz kişisel QR (Android KisiselQr.kt ile aynı). Personelin kişisel QR tohumu internetliyken sayfadan (köprü:
/// HoldingTelefon.kisiselQrKaydet) uygulamanın kendi alanına kaydedilir. İnternet yokken "bağlantı yok" sayfasındaki düğme kişisel QR
/// ekranını açar (KisiselQrEkrani): 15 sn'lik pencerede HMAC-SHA256(tohum, pencere) → 10 harf; QR içeriği "HP2.<personel>.<pencere>.<imza>"
/// (sunucu: src/lib/is/tesis.ts → cevrimdisiImza, kisiKoduV2). Proje cihazı "İnternetim yok" ile okutur; giriş / çıkışı cihaz yazar.
/// Çıkış yapınca (kisiselQrSil) tohum silinir. Müşteri uygulamasında kullanılmaz.
enum KisiselQr {
    private static let alfabe = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
    private static let on = "kisiselQr."
    private static var d: UserDefaults { .standard }

    struct Kod: Equatable {
        let metin: String
        let kalanMs: Int64
        let sn: Int
    }

    /// Sayfanın verdiği bilgi: {eid, tohum (hex), sn2 (sn), fark (sunucu saati − telefon saati, ms), ad?}. Geçersizse kaydetmez.
    @discardableResult
    static func kaydet(_ json: String) -> Bool {
        guard let veri = json.data(using: .utf8),
              let j = (try? JSONSerialization.jsonObject(with: veri)) as? [String: Any],
              let eid = j["eid"] as? String, let tohum = j["tohum"] as? String,
              eid.range(of: "^[0-9a-fA-F-]{8,64}$", options: .regularExpression) != nil,
              tohum.range(of: "^([0-9a-fA-F]{2}){16,64}$", options: .regularExpression) != nil
        else { return false }
        let sn = min(max((j["sn2"] as? NSNumber)?.intValue ?? 15, 5), 120)
        let fark = min(max((j["fark"] as? NSNumber)?.int64Value ?? 0, -86_400_000), 86_400_000)
        d.set(eid, forKey: on + "eid")
        d.set(tohum.lowercased(), forKey: on + "tohum")
        d.set(sn, forKey: on + "sn")
        d.set(fark, forKey: on + "fark")
        d.set(String(((j["ad"] as? String) ?? "").prefix(60)), forKey: on + "ad")
        return true
    }

    static func sil() {
        for k in ["eid", "tohum", "sn", "fark", "ad"] { d.removeObject(forKey: on + k) }
    }

    /// Telefonda kayıtlı tohum var mı
    static var var_: Bool { !(d.string(forKey: on + "tohum") ?? "").isEmpty }

    static var ad: String { d.string(forKey: on + "ad") ?? "" }

    /// Şu anki kod (tohum yoksa nil). Saat: telefonun saati + kayıttaki sunucu farkı.
    static func kod(simdiMs: Int64 = Int64((Date().timeIntervalSince1970 * 1000).rounded())) -> Kod? {
        guard let tohum = d.string(forKey: on + "tohum"), let eid = d.string(forKey: on + "eid"), let anahtar = hex(tohum) else { return nil }
        let kayitli = d.integer(forKey: on + "sn")
        let sn = kayitli > 0 ? kayitli : 15
        let fark = (d.object(forKey: on + "fark") as? NSNumber)?.int64Value ?? 0
        return uret(eid: eid, anahtar: anahtar, sn: sn, anMs: simdiMs + fark)
    }

    /// Saf hesap: pencere = an / 1000 / sn (tam sayı bölmesi), imza = HMAC-SHA256(anahtar, "<pencere>") ilk 10 baytı, her bayt % 32 → alfabe.
    static func uret(eid: String, anahtar: Data, sn: Int, anMs: Int64) -> Kod {
        let pencere = anMs / 1000 / Int64(sn)
        let mac = Array(HMAC<SHA256>.authenticationCode(for: Data(String(pencere).utf8), using: SymmetricKey(data: anahtar)))
        let imza = String((0..<10).map { alfabe[Int(mac[$0]) % 32] })
        let kalan = (pencere + 1) * Int64(sn) * 1000 - anMs
        return Kod(metin: "HP2.\(eid).\(pencere).\(imza)", kalanMs: kalan, sn: sn)
    }

    static func hex(_ s: String) -> Data? {
        let b = Array(s.utf8)
        guard b.count % 2 == 0 else { return nil }
        var veri = Data(capacity: b.count / 2)
        var i = 0
        while i < b.count {
            guard let y = UInt8(String(decoding: b[i..<(i + 2)], as: UTF8.self), radix: 16) else { return nil }
            veri.append(y)
            i += 2
        }
        return veri
    }
}
