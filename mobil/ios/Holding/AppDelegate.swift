import UIKit
import UserNotifications

/// Uygulama girişi: pencere + anlık bildirim (APNs). Belirteç gelince sayfaya iletilir; sayfa sunucuya kaydeder
/// (/api/bildirim/abone, tür "apns"). Bildirime dokununca ilgili sayfa açılır.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var window: UIWindow?
    let ana = AnaEkran()

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Çağrı (telefonu çaldıran bildirim, sesi cagri.wav): yalnız "Aç". Metin uygulamada okunur, bildirimde genel başlık vardır.
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(identifier: "CAGRI",
            actions: [UNNotificationAction(identifier: "AC", title: "Aç", options: [.foreground])], intentIdentifiers: [], options: [])])
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ana
        window?.makeKeyAndVisible()
        // Bildirimden açılış yalnız aşağıdaki didReceive ile işlenir (burada da açılırsa sayfa iki kez yüklenirdi)
        // Bildirim kimliği iOS güncellemesi, yedekten dönüş ya da yeniden kurulumla değişebilir: izin verilmişse her açılışta tazelenir
        // (izin sorulmaz). Sayfa açılınca güncel kimliği gönderir; eskisi kalsaydı ilk çağrı telefona ulaşmazdı.
        UNUserNotificationCenter.current().getNotificationSettings { a in
            guard [.authorized, .provisional, .ephemeral].contains(a.authorizationStatus) else { return }
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        }
        return true
    }

    /// Sayfa "bildirimleri aç" deyince çağrılır.
    func bildirimIzniIste() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { verildi, _ in
            guard verildi else { return }
            DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() }
        }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let belirtec = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(belirtec, forKey: "apns")
        ana.belirtecGeldi(belirtec)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}

    // Uygulama açıkken de bildirim gösterilir
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        cagriYaz(notification.request.content.userInfo, "caldi")
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let bilgi = response.notification.request.content.userInfo
        cagriYaz(bilgi, "ac")
        if let yol = bilgi["url"] as? String { ana.ac(yol: yol) }
        completionHandler()
    }

    /// Çağrının cevabı sunucuya (src/lib/bildirim/cagri.ts → cagriCevap): açılan çağrı yeniden çalmaz, gönderen gördüğünü bilir.
    private func cagriYaz(_ bilgi: [AnyHashable: Any], _ islem: String) {
        guard let id = bilgi["cagri"] as? String, UUID(uuidString: id) != nil, let anahtar = bilgi["anahtar"] as? String,
              let u = URL(string: ana.koken + "/api/cagri/" + id) else { return }
        var r = URLRequest(url: u, timeoutInterval: 10)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(ana.koken, forHTTPHeaderField: "Origin")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["a": anahtar, "islem": islem])
        URLSession.shared.dataTask(with: r).resume()
    }
}
