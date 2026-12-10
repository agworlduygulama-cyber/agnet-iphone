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
        window = UIWindow(frame: UIScreen.main.bounds)
        window?.rootViewController = ana
        window?.makeKeyAndVisible()
        if let bildirim = launchOptions?[.remoteNotification] as? [AnyHashable: Any], let yol = bildirim["url"] as? String { ana.ac(yol: yol) }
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
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let yol = response.notification.request.content.userInfo["url"] as? String { ana.ac(yol: yol) }
        completionHandler()
    }
}
