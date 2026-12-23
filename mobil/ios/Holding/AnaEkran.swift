import QuickLook
import UIKit
import WebKit

/// Programı (Info.plist → BaslangicURL) tam ekran açan kabuk. Android AnaEkran.kt'nin karşılığı:
///  • Yalnız programın kendi adresi uygulama içinde açılır; tel:, mailto:, sms:, harita ve diğer siteler telefonun uygulamasında
///  • Kamera (QR, fotoğraf) ve konum izni yalnız program isteyince sorulur
///  • İndirilen belgeler (bordro, Excel, PDF) uygulamanın içinde önizlenir; paylaş / kaydet önizlemenin düğmesinde; kapanınca geçici dosya silinir
///  • Köprü: window.HoldingTelefon.konumTakibiBaslat / Durdur (mesai sürerken konum), webkit.messageHandlers.holding (bildirim belirteci),
///    kisiselQrKaydet / Sil / Var (internetsiz kişisel QR tohumu, KisiselQr.swift)
///  • İnternet yokken "Bağlantı yok" sayfası: personel daha önce internetliyken girdiyse "Kişisel QR (internetsiz)" (KisiselQrEkrani)
///  • Aynı sayfada internetsiz mesai ve devriye kaydı (kuyruk.js): kayıt programla aynı depoya girer, bağlanınca gönderilir
///  • Proje cihazı ekranı (/cihaz/…) açıkken ekran kendiliğinden kapanmaz
final class AnaEkran: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    private var web: WKWebView!
    private let cubuk = UIProgressView(progressViewStyle: .bar)
    private var gozlem: NSKeyValueObservation?
    private var adresGozlem: NSKeyValueObservation?
    /// Müşteri uygulaması (portal): kişisel QR yok
    private let musteri = Bundle.main.bundleIdentifier?.hasSuffix(".musteri") == true
    private var bekleyenYol: String?
    /// Süren indirmeler (aynı anda birden çok olabilir) ve önizlemedeki belge; her dosya kendi geçici klasöründe
    private var indirilen: [ObjectIdentifier: URL] = [:]
    private var onizlenen: URL?
    private var sonCokme = Date.distantPast
    /// Asıl açılış adresi (Info.plist BaslangicURL) ve DNS yedeği (YedekURL; aynı sunucu, başka alan adı)
    let asil: URL = URL(string: (Bundle.main.object(forInfoDictionaryKey: "BaslangicURL") as? String) ?? "https://teknopers.app/")!
    let yedek: URL? = (Bundle.main.object(forInfoDictionaryKey: "YedekURL") as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    /// Telefonun operatörü asıl adresi bulamadıysa (DNS) yedeğe geçilir ve hatırlanır (Android Telefon.yedegeGec ile aynı)
    var yedekte: Bool {
        get { yedek != nil && UserDefaults.standard.bool(forKey: "yedekte") }
        set { UserDefaults.standard.set(newValue, forKey: "yedekte") }
    }
    /// Etkin adres: asıl ya da yedek alan adı + asıl adresin yolu (/ ya da /portal)
    var baslangic: URL {
        guard yedekte, let y = yedek, var c = URLComponents(url: asil, resolvingAgainstBaseURL: false) else { return asil }
        c.host = y.host
        return c.url ?? asil
    }
    var koken: String { "\(baslangic.scheme ?? "https")://\(baslangic.host ?? "")" }

    override func loadView() {
        let ayar = WKWebViewConfiguration()
        ayar.allowsInlineMediaPlayback = true
        ayar.mediaTypesRequiringUserActionForPlayback = []
        ayar.websiteDataStore = .default()
        ayar.userContentController.add(ZayifIleti(self), name: "holding")
        ayar.applicationNameForUserAgent = "HoldingApp/\(surum) iOS"
        web = WKWebView(frame: .zero, configuration: ayar)
        kopruKur()
        // Devriyede adım sayacı (Adim.swift): okuma yalnız programın kendi sayfasına yazılır
        if !musteri { Adim.paylasilan.yaz = { [weak self] js in if let self, self.bizim(self.web.url) { self.web.evaluateJavaScript(js) } } }
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .automatic
        let kok = UIView()
        kok.backgroundColor = UIColor(red: 0.96, green: 0.96, blue: 0.94, alpha: 1)
        web.translatesAutoresizingMaskIntoConstraints = false
        cubuk.translatesAutoresizingMaskIntoConstraints = false
        kok.addSubview(web)
        kok.addSubview(cubuk)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: kok.safeAreaLayoutGuide.topAnchor),
            web.bottomAnchor.constraint(equalTo: kok.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: kok.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: kok.trailingAnchor),
            cubuk.topAnchor.constraint(equalTo: kok.safeAreaLayoutGuide.topAnchor),
            cubuk.leadingAnchor.constraint(equalTo: kok.leadingAnchor),
            cubuk.trailingAnchor.constraint(equalTo: kok.trailingAnchor),
        ])
        view = kok
        gozlem = web.observe(\.estimatedProgress, options: [.new]) { [weak self] w, _ in
            self?.cubuk.progress = Float(w.estimatedProgress)
            self?.cubuk.isHidden = w.estimatedProgress >= 1
        }
        // Sayfa içi geçişler de (adres değişir, sayfa yeniden yüklenmez) adres gözlemiyle yakalanır
        adresGozlem = web.observe(\.url, options: [.new]) { [weak self] w, _ in self?.ekraniAyarla(w.url) }
    }

    private var surum: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    /// Sayfa betiği (her sayfa açılışında, belgeden önce). Android'deki köprü eşzamanlı döner; burada ileti eşzamansızdır: kişisel QR
    /// tohumunun telefonda olup olmadığı betiğe yazılır, kaydet / sil sonrası betik yeniden kurulur (sonraki sayfa açılışında geçerli).
    private func kopruKur() {
        let c = web.configuration.userContentController
        c.removeAllUserScripts()
        let qr = !musteri
        let kopru = """
        (function () {
          window.holdingCagri = true;   // çağrı sesi bu sürümde var (cagri.wav; sunucu yalnız bu sürüme çağrı gönderir)
          var ileti = function (g) { window.webkit.messageHandlers.holding.postMessage(g); };
          var T = window.HoldingTelefon = window.HoldingTelefon || {
            surum: function () { return '\(surum)'; },
            konumTakibiBaslat: function () { ileti({ islem: 'konumBaslat' }); },
            konumTakibiDurdur: function () { ileti({ islem: 'konumDurdur' }); }
          };
          if (!\(qr ? "true" : "false")) return;
          // İnternetsiz kayıtlar: yedek adrese geçerken eski adresin deposundan uygulamaya, oradan yeni adresin deposuna (Android Telefon.kuyrukYaz)
          var tasinan = \(jsMetin(KuyrukTasi.oku()));
          T.kuyrukVer = function (j) { return new Promise(function (t) { window.__kuyrukVerildi = t; ileti({ islem: 'kuyrukVer', veri: String(j) }); }); };
          T.kuyrukAl = function () { return tasinan; };
          T.kuyrukAldim = function () { tasinan = ''; ileti({ islem: 'kuyrukAldim' }); };
          var qrVar = \(qr && KisiselQr.var_ ? "true" : "false");
          T.kisiselQrKaydet = function (j) {
            try {
              var o = JSON.parse(j);
              if (!/^[0-9a-fA-F-]{8,64}$/.test(o.eid || '') || !/^([0-9a-fA-F]{2}){16,64}$/.test(o.tohum || '')) return false;
            } catch (e) { return false; }
            ileti({ islem: 'qrKaydet', veri: String(j) });
            qrVar = true;
            return true;
          };
          T.kisiselQrSil = function () { ileti({ islem: 'qrSil' }); qrVar = false; };
          T.kisiselQrVar = function () { return qrVar; };
          // Devriyede adım sayacı (Adim.swift): devriye ekranı açılınca başlar; okuma window.__holdingAdim'a yazılır
          T.adimBaslat = function () { ileti({ islem: 'adimBaslat' }); };
          T.adim = function () { var a = window.__holdingAdim; return a ? JSON.stringify(a) : ''; };
        })();
        """
        c.addUserScript(WKUserScript(source: kopru, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// Proje cihazı ekranı (/cihaz/…) açıkken ekran kendiliğinden KAPANMAZ (iş yerinde sürekli açık duran telefon / tablet; QR hep görünür;
    /// Android FLAG_KEEP_SCREEN_ON). Programın başka bir sayfasına geçilince telefonun normal ekran süresi geri gelir. Bağlantı yok sayfasında
    /// (about:blank) durum değişmez: cihaz modundaysa ekran açık kalır ve sayfa kendiliğinden yeniden dener.
    private func ekraniAyarla(_ u: URL?) {
        guard let u, bizim(u), !u.path.hasPrefix(Self.cevrimdisiYol) else { return }
        let cihaz = u.path.hasPrefix("/cihaz/")
        UserDefaults.standard.set(cihaz, forKey: "cihazModu")
        DispatchQueue.main.async { UIApplication.shared.isIdleTimerDisabled = cihaz }
    }

    private func kisiselQrAc() {
        guard presentedViewController == nil, !musteri, KisiselQr.var_ else { return }
        let e = KisiselQrEkrani()
        e.modalPresentationStyle = .fullScreen
        present(e, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        ekranKorumaBaslat()
        if let y = bekleyenYol, let u = URL(string: koken + y) { web.load(URLRequest(url: u)); bekleyenYol = nil }
        else { web.load(URLRequest(url: baslangic)) }
    }

    // EKRAN GÖRÜNTÜSÜ: Apple engellemeye izin vermez, alındığını bildirir → sayfa hareket kaydına yazar (EkranKoruma.tsx).
    // Ekran kaydı / yansıtma sürerken ve uygulama arka plandayken (son uygulamalar önizlemesi) pencerenin üstü kapatılır.
    private var ekranOrtusu: UIView?
    private func ekranKorumaBaslat() {
        let m = NotificationCenter.default
        m.addObserver(self, selector: #selector(goruntuAlindi), name: UIApplication.userDidTakeScreenshotNotification, object: nil)
        m.addObserver(self, selector: #selector(kayitDegisti), name: UIScreen.capturedDidChangeNotification, object: nil)
        m.addObserver(self, selector: #selector(arkaPlan), name: UIApplication.didEnterBackgroundNotification, object: nil)
        m.addObserver(self, selector: #selector(onPlan), name: UIApplication.didBecomeActiveNotification, object: nil)
    }
    @objc private func goruntuAlindi() { ekranOlayi("goruntu") }
    @objc private func kayitDegisti() {
        if UIScreen.main.isCaptured { ekranOlayi("kayit") }
        ortuyuGuncelle(arkada: false)
    }
    @objc private func arkaPlan() { ortuyuGuncelle(arkada: true) }
    @objc private func onPlan() { ortuyuGuncelle(arkada: false) }
    private func ekranOlayi(_ tur: String) {
        guard isViewLoaded else { return }
        web.evaluateJavaScript("window.dispatchEvent(new CustomEvent('holdingEkranGoruntusu',{detail:'\(tur)'}))")
    }
    private func ortuyuGuncelle(arkada: Bool) {
        let kayit = UIScreen.main.isCaptured
        ekranOrtusu?.removeFromSuperview(); ekranOrtusu = nil
        guard arkada || kayit, let pencere = view.window ?? (UIApplication.shared.delegate as? AppDelegate)?.window else { return }
        let o = UIView(frame: pencere.bounds)
        o.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        o.backgroundColor = .white
        if kayit {
            let y = UILabel(frame: o.bounds.insetBy(dx: 32, dy: 0))
            y.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            y.numberOfLines = 0; y.textAlignment = .center; y.textColor = .darkGray
            y.font = .preferredFont(forTextStyle: .headline)
            y.text = "Ekran kaydı ve yansıtma kapalıdır.\nDevam etmek için kaydı durdurun."
            o.addSubview(y)
        }
        pencere.addSubview(o)
        ekranOrtusu = o
    }

    /// Bildirime dokununca
    func ac(yol: String) {
        // Yalnız programın kendi yolu (Android guvenliYol ile aynı): adres değiştirebilecek biçim kabul edilmez
        guard yol.hasPrefix("/"), !yol.hasPrefix("//"), !yol.contains("\\"), !yol.contains("@"), yol.count <= 2000 else { return }
        if web == nil || !isViewLoaded { bekleyenYol = yol; return }
        if let u = URL(string: koken + yol), bizim(u) { web.load(URLRequest(url: u)) }
    }

    func belirtecGeldi(_ t: String) {
        guard isViewLoaded else { return }
        let js = "window.dispatchEvent(new CustomEvent('holdingBildirimBelirteci',{detail:'\(t)'}))"
        DispatchQueue.main.async { self.web.evaluateJavaScript(js) }
    }

    fileprivate func ileti(_ m: WKScriptMessage) {
        guard let g = m.body as? [String: Any], let islem = g["islem"] as? String, bizim(m.frameInfo.request.url) else { return }
        switch islem {
        case "bildirimBelirteci":
            if let t = UserDefaults.standard.string(forKey: "apns") { belirtecGeldi(t) }
            (UIApplication.shared.delegate as? AppDelegate)?.bildirimIzniIste()
        case "konumBaslat": if !musteri { KonumTakibi.paylasilan.baslat(koken: koken) }
        case "konumDurdur": KonumTakibi.paylasilan.durdur()
        case "adimBaslat": if !musteri { Adim.paylasilan.baslat() }
        case "qrKaydet":
            guard !musteri, let j = g["veri"] as? String else { return }
            if KisiselQr.kaydet(j) { kopruKur() }
        case "kuyrukVer":
            guard !musteri, let j = g["veri"] as? String else { return }
            let yazildi = KuyrukTasi.yaz(j)   // sayfa, uygulama yazdım demeden kendi deposundan silmez
            kopruKur()
            web.evaluateJavaScript("window.__kuyrukVerildi&&window.__kuyrukVerildi(\(yazildi))")
        case "kuyrukAldim":
            KuyrukTasi.sil()
            kopruKur()
        case "qrSil":
            KisiselQr.sil()
            kopruKur()
        default: break
        }
    }

    private func bizim(_ u: URL?) -> Bool {
        guard let u, u.scheme == "https", let h = u.host else { return false }
        return [asil.host, yedek?.host].compactMap { $0.map(wwwsiz) }.contains(wwwsiz(h))
    }

    /// Baştaki "www." atılır (yalnız baştaki)
    private func wwwsiz(_ h: String) -> String { h.lowercased().hasPrefix("www.") ? String(h.lowercased().dropFirst(4)) : h.lowercased() }

    /// Uygulama dışında açılabilen bağlantılar: arama, e-posta, SMS, harita, WhatsApp ve başka siteler; öbür biçimler açılmaz
    private func disaridaAc(_ u: URL) {
        guard ["http", "https", "tel", "telprompt", "mailto", "sms", "maps", "geo", "whatsapp"].contains(u.scheme?.lowercased() ?? "") else { return }
        UIApplication.shared.open(u)
    }

    // MARK: Gezinme
    func webView(_ webView: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { return decisionHandler(.cancel) }
        if a.shouldPerformDownload { return decisionHandler(.download) }
        // "Bağlantı yok" sayfasındaki kişisel QR düğmesi (yalnız uygulamanın kendi sayfasından: about:blank)
        if u.scheme == "holding" {
            if u.host == "kisisel-qr", webView.url == nil || webView.url?.scheme == "about" || webView.url?.path.hasPrefix(Self.cevrimdisiYol) == true { kisiselQrAc() }
            return decisionHandler(.cancel)
        }
        if u.scheme == "about" || u.scheme == "blob" || u.scheme == "data" || bizim(u) { return decisionHandler(.allow) }
        disaridaAc(u)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = r.response as? HTTPURLResponse, (h.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().contains("attachment") { return decisionHandler(.download) }
        decisionHandler(r.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // Asıl alan adı bulunamadı (operatör DNS'i): yedek adrese geçilir, aynı yol yedekte açılır
        let e = error as NSError
        if e.domain == NSURLErrorDomain, [NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed].contains(e.code), !yedekte, let y = yedek,
           let basarisiz = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL, basarisiz.host == asil.host,
           var c = URLComponents(url: basarisiz, resolvingAgainstBaseURL: false) {
            yedekte = true
            c.host = y.host
            if let u = c.url {
                // Eski adreste sırada bekleyen internetsiz kayıt kalmasın: önce uygulamaya alınır, sonra aynı sayfa yedek adreste açılır
                if kuyruklu, let js = kuyrukBetigi {
                    let h = "<!doctype html><meta charset=utf-8><body><script>\(js)</script><script>var u=\(jsMetin(u.absoluteString)),b=false;"
                        + "function g(){if(!b){b=true;location.replace(u)}}setTimeout(g,6000);try{AgnetKuyruk.uygulamayaVer().then(g,g)}catch(e){g()}</script></body>"
                    web.loadHTMLString(h, baseURL: URL(string: "\(asil.scheme ?? "https")://\(asil.host ?? "")\(Self.cevrimdisiYol)tasi"))
                } else { webView.load(URLRequest(url: u)) }
                return
            }
        }
        yuklenemedi(e)
    }

    /// Sayfa yarıda kesildi (bağlantı koptu)
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { yuklenemedi(error as NSError) }

    /// Sayfanın süreci sistemce kapatıldı (bellek): boş ekran kalmasın, sayfa yeniden yüklenir; yarım dakikada ikinci kez olursa açılış sayfası
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let yakin = Date().timeIntervalSince(sonCokme) < 30
        sonCokme = Date()
        if !yakin, webView.url != nil { webView.reload() } else { webView.load(URLRequest(url: baslangic)) }
    }

    private func yuklenemedi(_ e: NSError) {
        // Hata değil: başka sayfaya geçildi (-999) ya da istek indirmeye / dış uygulamaya döndü (WebKit 102)
        if e.domain == NSURLErrorDomain, e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain", e.code == 102 || e.code == 204 { return }
        // Tekrar denenecek adres: açılamayan sayfa (programın kendi adresiyse; ör. proje cihazı ekranı), yoksa açılış adresi
        let tekrar = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL).flatMap { bizim($0) ? $0 : nil } ?? baslangic
        // Personel uygulamasında sayfa programın kendi adresiyle açılır: internetsiz kayıt programla aynı depoya (IndexedDB) girer.
        // Müşteri uygulamasında ve proje cihazında eskisi gibi about:blank
        web.loadHTMLString(baglantiYokSayfasi(tekrar: tekrar), baseURL: kuyruklu && kuyrukBetigi != nil ? URL(string: koken + Self.cevrimdisiYol) : nil)
    }

    /// Bağlantı yok sayfasının adresi (sunucuda böyle bir sayfa yoktur; içerik uygulamadan). Android ile aynı.
    private static let cevrimdisiYol = "/uygulama-cevrimdisi/"
    private var kuyruklu: Bool { !musteri && !UserDefaults.standard.bool(forKey: "cihazModu") }
    /// İnternetsiz işlem kuyruğu (kuyruk.js = public/cevrimdisi-kuyruk.js; üretim scripts/cevrimdisi-paketle.ts)
    private lazy var kuyrukBetigi: String? = Bundle.main.url(forResource: "kuyruk", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map { $0.replacingOccurrences(of: "</script", with: "<\\/script") }

    /// Bağlantı yok sayfası (uygulamanın içinde; internet gerekmez; Android assets/hata.html ile aynı akış). Sayfa about:blank'tir:
    /// proje cihazı ekran ayarı değişmez (ekraniAyarla yalnız programın adresine bakar).
    private func baglantiYokSayfasi(tekrar: URL) -> String {
        let cihaz = UserDefaults.standard.bool(forKey: "cihazModu")
        let qr = !musteri && KisiselQr.var_
        let dugme = "display:block;margin-top:14px;padding:14px 20px;border-radius:12px;text-decoration:none;font-weight:700;font-size:16px"
        var h = "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width, initial-scale=1'><title>Bağlantı yok</title>"
            + "<body style='margin:0;font-family:-apple-system,system-ui,sans-serif;background:#f6f4ee;color:#292432'>"
            + "<div style='max-width:340px;margin:0 auto;padding:56px 24px;text-align:center'><div style='font-size:40px'>📶</div>"
            + "<h2 style='font-size:20px;margin:12px 0 8px'>İnternet bağlantısı yok</h2>"
            + "<p style='color:#6a5f68;font-size:15px;line-height:1.5'>Telefonun mobil veri ya da Wi-Fi bağlantısını kontrol edip tekrar deneyin.</p>"
        let kuyruk = kuyruklu ? kuyrukBetigi : nil
        if kuyruk != nil {
            h += "<style>.dugme{display:block;width:100%;box-sizing:border-box;margin-top:14px;padding:14px 20px;border-radius:12px;border:0;font:inherit;font-size:16px;font-weight:700}"
                + ".ana{background:#694866;color:#fff}.ikincil{background:#fff;color:#292432;border:1px solid #dcd6cd}.not{font-size:12px;color:#6a5f68}</style><div id=islemler hidden></div>"
        }
        if qr {
            h += "<a href='holding://kisisel-qr' style='\(dugme);background:#694866;color:#fff'>🔳 Kişisel QR (internetsiz)</a>"
                + "<p style='font-size:12px;color:#6a5f68;margin-top:6px'>Mesaiye başlamak ya da paydos için: iş yerindeki proje cihazında "
                + "<b>📵 İnternetim yok</b>’a dokunun ve kişisel QR’ınızı okutun.</p>"
        }
        let arka = qr ? "background:#fff;color:#292432;border:1px solid #dcd6cd" : "background:#694866;color:#fff"
        h += "<a href='\(htmlKacis(tekrar.absoluteString))' style='\(dugme);\(arka)'>Tekrar dene</a>"
        if cihaz {
            // Proje cihazı (başında kimse olmayabilir): bağlantı gelince kendiliğinden yeniden açılır
            h += "<p style='font-size:12px;color:#6a5f68;margin-top:6px'>Proje cihazı: bağlantı gelince ekran kendiliğinden açılır.</p>"
                + "<script>var u=\(jsMetin(tekrar.absoluteString));function dene(){if(navigator.onLine!==false)location.replace(u)}"
                + "addEventListener('online',dene);setInterval(dene,20000)</script>"
        }
        h += "</div>"
        if let kuyruk {
            h += "<script>\(kuyruk)</script><script>try{AgnetKuyruk.kur(document.getElementById('islemler'),function(){location.replace(\(jsMetin(tekrar.absoluteString)))})}catch(e){}</script>"
        }
        return h + "</body>"
    }

    private func htmlKacis(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
    }

    /// Betik içine güvenli metin (JSON dizgisi; "</" kapanış etiketi bölünür)
    private func jsMetin(_ s: String) -> String {
        guard let v = try? JSONSerialization.data(withJSONObject: [s]), let d = String(data: v, encoding: .utf8) else { return "''" }
        return String(d.dropFirst().dropLast()).replacingOccurrences(of: "</", with: "<\\/")
    }

    // Kamera (QR / fotoğraf) ve mikrofon (toplantı): yalnız programın kendi sayfası; iOS uygulama iznini ilk seferde sorar (.grant: her açılışta yeniden sormaz)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(bizim(URL(string: "https://\(origin.host)")) ? .grant : .deny)
    }

    // window.open / target=_blank → aynı görünümde (kendi adresi) ya da dışarıda
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { if bizim(u) { webView.load(URLRequest(url: u)) } else { disaridaAc(u) } }
        return nil
    }

    /// Sayfanın sorusu en üstteki pencerenin üzerinde gösterilir; gösterilemiyorsa yanıt "vazgeç" sayılır (yanıtsız kalırsa WebKit uygulamayı kapatır)
    private func sor(_ a: UIAlertController, vazgec: () -> Void) {
        var ust: UIViewController = self
        while let p = ust.presentedViewController { ust = p }
        if ust.isBeingDismissed || ust.viewIfLoaded?.window == nil { return vazgec() }
        ust.present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler() })
        sor(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler(true) })
        sor(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        sor(a) { completionHandler(nil) }
    }

    // MARK: İndirme → uygulama içinde önizleme (paylaş / kaydet önizlemede)
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let klasor = FileManager.default.temporaryDirectory.appendingPathComponent("belge-" + UUID().uuidString, isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: klasor, withIntermediateDirectories: true)) != nil else { return completionHandler(nil) }
        let ad = (suggestedFilename as NSString).lastPathComponent
        let hedef = klasor.appendingPathComponent(ad.isEmpty ? "belge" : ad)
        indirilen[ObjectIdentifier(download)] = hedef
        completionHandler(hedef)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let u = indirilen.removeValue(forKey: ObjectIdentifier(download)) else { return }
        DispatchQueue.main.async { self.belgeGoster(u) }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let u = indirilen.removeValue(forKey: ObjectIdentifier(download)) { geciciSil(u) }
        DispatchQueue.main.async {
            let a = UIAlertController(title: nil, message: "Dosya indirilemedi. Bağlantıyı kontrol edip yeniden deneyin.", preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Tamam", style: .default))
            self.sor(a) {}
        }
    }

    private func belgeGoster(_ u: URL) {
        guard presentedViewController == nil else { return paylas(u) }
        if QLPreviewController.canPreview(u as NSURL) {
            onizlenen = u
            let o = QLPreviewController()
            o.dataSource = self
            o.delegate = self
            present(o, animated: true)
        } else { paylas(u) }
    }

    /// Önizlenemeyen dosya: paylaş / kaydet penceresi; kapanınca geçici dosya silinir
    private func paylas(_ u: URL) {
        var ust: UIViewController = self
        while let p = ust.presentedViewController { ust = p }
        let p = UIActivityViewController(activityItems: [u], applicationActivities: nil)
        p.popoverPresentationController?.sourceView = ust.view
        p.completionWithItemsHandler = { [weak self] _, _, _, _ in self?.geciciSil(u) }
        ust.present(p, animated: true)
    }

    private func geciciSil(_ u: URL) { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { onizlenen == nil ? 0 : 1 }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { (onizlenen ?? URL(fileURLWithPath: "/")) as NSURL }
    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        if let u = onizlenen { geciciSil(u) }
        onizlenen = nil
    }
}

/// Yedek adrese geçerken taşınan internetsiz kayıtlar: uygulamanın özel alanında, telefon kilitliyken şifreli (iOS dosya koruması)
enum KuyrukTasi {
    private static var dosya: URL? {
        guard let k = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return nil }
        return k.appendingPathComponent("kuyruk-tasi.json")
    }
    static func yaz(_ j: String) -> Bool {
        guard let d = dosya else { return false }
        do { try Data(j.utf8).write(to: d, options: [.atomic, .completeFileProtection]); return true } catch { return false }
    }
    static func oku() -> String { dosya.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "" }
    static func sil() { if let d = dosya { try? FileManager.default.removeItem(at: d) } }
}

/// WKScriptMessageHandler güçlü referans tutar; döngüyü kırmak için zayıf aracı.
private final class ZayifIleti: NSObject, WKScriptMessageHandler {
    weak var hedef: AnaEkran?
    init(_ h: AnaEkran) { hedef = h }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { hedef?.ileti(m) }
}
