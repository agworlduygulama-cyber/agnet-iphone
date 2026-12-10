import UIKit
import WebKit

/// Programı (Info.plist → BaslangicURL) tam ekran açan kabuk. Android AnaEkran.kt'nin karşılığı:
///  • Yalnız programın kendi adresi uygulama içinde açılır; tel:, mailto:, sms:, harita ve diğer siteler telefonun uygulamasında
///  • Kamera (QR, fotoğraf) ve konum izni yalnız program isteyince sorulur
///  • İndirilen dosyalar (bordro, Excel, PDF) paylaş / kaydet penceresiyle açılır
///  • Köprü: window.HoldingTelefon.konumTakibiBaslat / Durdur (mesai sürerken konum), webkit.messageHandlers.holding (bildirim belirteci),
///    kisiselQrKaydet / Sil / Var (internetsiz kişisel QR tohumu, KisiselQr.swift)
///  • İnternet yokken "Bağlantı yok" sayfası: personel daha önce internetliyken girdiyse "Kişisel QR (internetsiz)" (KisiselQrEkrani)
///  • Proje cihazı ekranı (/cihaz/…) açıkken ekran kendiliğinden kapanmaz
final class AnaEkran: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private var web: WKWebView!
    private let cubuk = UIProgressView(progressViewStyle: .bar)
    private var gozlem: NSKeyValueObservation?
    private var adresGozlem: NSKeyValueObservation?
    /// Müşteri uygulaması (portal): kişisel QR yok
    private let musteri = Bundle.main.bundleIdentifier?.hasSuffix(".musteri") == true
    private var bekleyenYol: String?
    private var indirilen: URL?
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
          var ileti = function (g) { window.webkit.messageHandlers.holding.postMessage(g); };
          var T = window.HoldingTelefon = window.HoldingTelefon || {
            surum: function () { return '\(surum)'; },
            konumTakibiBaslat: function () { ileti({ islem: 'konumBaslat' }); },
            konumTakibiDurdur: function () { ileti({ islem: 'konumDurdur' }); }
          };
          if (!\(qr ? "true" : "false")) return;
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
        guard let u, bizim(u) else { return }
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
        if let y = bekleyenYol, let u = URL(string: koken + y) { web.load(URLRequest(url: u)); bekleyenYol = nil }
        else { web.load(URLRequest(url: baslangic)) }
    }

    /// Bildirime dokununca
    func ac(yol: String) {
        guard yol.hasPrefix("/") else { return }
        if web == nil || !isViewLoaded { bekleyenYol = yol; return }
        if let u = URL(string: koken + yol) { web.load(URLRequest(url: u)) }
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
        case "konumBaslat": KonumTakibi.paylasilan.baslat(koken: koken)
        case "konumDurdur": KonumTakibi.paylasilan.durdur()
        case "adimBaslat": if !musteri { Adim.paylasilan.baslat() }
        case "qrKaydet":
            guard !musteri, let j = g["veri"] as? String else { return }
            if KisiselQr.kaydet(j) { kopruKur() }
        case "qrSil":
            KisiselQr.sil()
            kopruKur()
        default: break
        }
    }

    private func bizim(_ u: URL?) -> Bool {
        guard let u, u.scheme == "https", let h = u.host?.replacingOccurrences(of: "www.", with: "") else { return false }
        return [asil.host, yedek?.host].compactMap { $0?.replacingOccurrences(of: "www.", with: "") }.contains(h)
    }

    // MARK: Gezinme
    func webView(_ webView: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { return decisionHandler(.cancel) }
        if a.shouldPerformDownload { return decisionHandler(.download) }
        // "Bağlantı yok" sayfasındaki kişisel QR düğmesi (yalnız uygulamanın kendi sayfasından: about:blank)
        if u.scheme == "holding" {
            if u.host == "kisisel-qr", webView.url == nil || webView.url?.scheme == "about" { kisiselQrAc() }
            return decisionHandler(.cancel)
        }
        if u.scheme == "about" || u.scheme == "blob" || u.scheme == "data" || bizim(u) { return decisionHandler(.allow) }
        UIApplication.shared.open(u)   // tel:, mailto:, sms:, wa.me, harita, başka siteler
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
            if let u = c.url { webView.load(URLRequest(url: u)); return }
        }
        // Tekrar denenecek adres: açılamayan sayfa (programın kendi adresiyse; ör. proje cihazı ekranı), yoksa açılış adresi
        let tekrar = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL).flatMap { bizim($0) ? $0 : nil } ?? baslangic
        webView.loadHTMLString(baglantiYokSayfasi(tekrar: tekrar), baseURL: nil)
    }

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
        return h + "</div></body>"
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

    // Kamera (QR / fotoğraf) ve mikrofon (toplantı): yalnız programın kendi sayfası; iOS ayrıca kullanıcıya sorar (.prompt)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(bizim(URL(string: "https://\(origin.host)")) ? .prompt : .deny)
    }

    // window.open / target=_blank → aynı görünümde (kendi adresi) ya da dışarıda
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { if bizim(u) { webView.load(URLRequest(url: u)) } else { UIApplication.shared.open(u) } }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Vazgeç", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "Tamam", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        present(a, animated: true)
    }

    // MARK: İndirme → paylaş / kaydet
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let hedef = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedFilename)
        try? FileManager.default.removeItem(at: hedef)
        indirilen = hedef
        completionHandler(hedef)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let u = indirilen else { return }
        DispatchQueue.main.async {
            let p = UIActivityViewController(activityItems: [u], applicationActivities: nil)
            p.popoverPresentationController?.sourceView = self.view
            self.present(p, animated: true)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {}
}

/// WKScriptMessageHandler güçlü referans tutar; döngüyü kırmak için zayıf aracı.
private final class ZayifIleti: NSObject, WKScriptMessageHandler {
    weak var hedef: AnaEkran?
    init(_ h: AnaEkran) { hedef = h }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { hedef?.ileti(m) }
}
