import UIKit
import CoreImage.CIFilterBuiltins

/// İnternetsiz kişisel QR ekranı (Android assets/hata.html içindeki "Kişisel QR" bölümünün karşılığı). "Bağlantı yok" sayfasındaki düğme
/// açar; kod telefonda üretilir (KisiselQr), 15 sn'de bir değişir ve tek kullanımlıktır. QR çizimi iOS'un kendi üreticisiyle (CoreImage).
final class KisiselQrEkrani: UIViewController {
    private let resim = UIImageView()
    private let cubuk = UIProgressView(progressViewStyle: .default)
    private let adEtiket = UILabel()
    private var zaman: Timer?
    private var sonKod = ""
    private let baglam = CIContext()

    private static let zemin = UIColor(red: 0.965, green: 0.957, blue: 0.933, alpha: 1)
    private static let metin = UIColor(red: 0.161, green: 0.141, blue: 0.196, alpha: 1)
    private static let soluk = UIColor(red: 0.416, green: 0.373, blue: 0.408, alpha: 1)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Self.zemin

        let baslik = etiket("Kişisel QR", boy: 22, kalin: true, renk: Self.metin)
        adEtiket.font = .systemFont(ofSize: 16)
        adEtiket.textColor = Self.soluk
        adEtiket.textAlignment = .center
        let bilgi = etiket("Proje cihazında “📵 İnternetim yok”a dokunun ve bu kodu cihazın kamerasına tutun.", boy: 15, kalin: false, renk: Self.soluk)

        // Beyaz çerçeve: QR'ın çevresinde okuyucunun istediği boşluk
        let cerceve = UIView()
        cerceve.backgroundColor = .white
        cerceve.layer.cornerRadius = 16
        resim.contentMode = .scaleAspectFit
        resim.layer.magnificationFilter = .nearest
        resim.isAccessibilityElement = true
        resim.accessibilityLabel = "Kişisel QR kodu"
        resim.translatesAutoresizingMaskIntoConstraints = false
        cerceve.addSubview(resim)

        cubuk.progressTintColor = UIColor(red: 0.086, green: 0.639, blue: 0.290, alpha: 1)
        cubuk.trackTintColor = UIColor(red: 0.898, green: 0.878, blue: 0.847, alpha: 1)
        let not = etiket("Kod 15 saniyede bir yenilenir ve tek kullanımlıktır; ekran görüntüsü işe yaramaz. Giriş / çıkışınızı cihaz yazar.",
                         boy: 12, kalin: false, renk: Self.soluk)

        let kapat = UIButton(type: .system)
        kapat.setTitle("Kapat", for: .normal)
        kapat.titleLabel?.font = .boldSystemFont(ofSize: 16)
        kapat.setTitleColor(Self.metin, for: .normal)
        kapat.backgroundColor = .white
        kapat.layer.cornerRadius = 12
        kapat.layer.borderWidth = 1
        kapat.layer.borderColor = UIColor(red: 0.863, green: 0.839, blue: 0.804, alpha: 1).cgColor
        kapat.addTarget(self, action: #selector(kapatDokun), for: .touchUpInside)

        let yigin = UIStackView(arrangedSubviews: [baslik, adEtiket, bilgi, cerceve, cubuk, not, kapat])
        yigin.axis = .vertical
        yigin.spacing = 12
        yigin.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(yigin)

        let alan = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            yigin.centerYAnchor.constraint(equalTo: alan.centerYAnchor),
            yigin.leadingAnchor.constraint(equalTo: alan.leadingAnchor, constant: 24),
            yigin.trailingAnchor.constraint(equalTo: alan.trailingAnchor, constant: -24),
            cerceve.heightAnchor.constraint(equalTo: cerceve.widthAnchor),
            resim.topAnchor.constraint(equalTo: cerceve.topAnchor, constant: 14),
            resim.bottomAnchor.constraint(equalTo: cerceve.bottomAnchor, constant: -14),
            resim.leadingAnchor.constraint(equalTo: cerceve.leadingAnchor, constant: 14),
            resim.trailingAnchor.constraint(equalTo: cerceve.trailingAnchor, constant: -14),
            cubuk.heightAnchor.constraint(equalToConstant: 6),
            kapat.heightAnchor.constraint(equalToConstant: 50),
        ])
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sonKod = ""
        ciz()
        zaman = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in self?.ciz() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        zaman?.invalidate()
        zaman = nil
    }

    private func ciz() {
        guard let k = KisiselQr.kod() else { return }
        adEtiket.text = KisiselQr.ad
        if k.metin != sonKod {
            sonKod = k.metin
            resim.image = qr(k.metin)
        }
        let oran = Double(k.kalanMs) / Double(k.sn * 1000)
        cubuk.setProgress(Float(max(0, min(1, oran))), animated: false)
    }

    private func qr(_ metin: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(metin.utf8)
        f.correctionLevel = "M"
        guard let cikti = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = baglam.createCGImage(cikti, from: cikti.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func etiket(_ yazi: String, boy: CGFloat, kalin: Bool, renk: UIColor) -> UILabel {
        let e = UILabel()
        e.text = yazi
        e.font = kalin ? .boldSystemFont(ofSize: boy) : .systemFont(ofSize: boy)
        e.textColor = renk
        e.textAlignment = .center
        e.numberOfLines = 0
        return e
    }

    @objc private func kapatDokun() { dismiss(animated: true) }
}
