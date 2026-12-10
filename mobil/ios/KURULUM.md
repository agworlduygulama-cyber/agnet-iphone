# iPhone uygulaması (App Store)

Android uygulamasının iPhone karşılığı. Programı (`BASLANGIC_URL`) tam ekran açar; ekranlar sunucudan geldiği için programa
eklenen her yeni özellik uygulama güncellemeden iPhone'a da gelir. İki uygulama: **Personel** (personel + yönetici) ve
**Müşteri** (portal).

| Telefonda | Uygulamada karşılığı |
|---|---|
| Anlık bildirim | Apple bildirim servisi (APNs): acil çağrı, geciken devriye, onaylar, mesajlar, mesai hatırlatmaları |
| Konum | Mesaiye başlarken ve devriye okuturken; mesai sürerken yalnız uygulama açıkken (arka plan konum modu yok, App Store 2.5.4), paydosta durur |
| Kamera | QR okutma, iş / devriye / mesai fotoğrafı (yalnız program isteyince sorulur) |
| Arama, WhatsApp, e-posta, harita | Telefonun kendi uygulaması |
| İndirme (bordro, PDF, Excel) | Paylaş / Dosyalar'a kaydet penceresi |
| İnternet yokken (1.6.7) | "Bağlantı yok" sayfasında **Kişisel QR (internetsiz)**: personel daha önce internetliyken girdiyse kod telefonda üretilir (`KisiselQr.swift`, 15 sn, sunucudaki formülle aynı); proje cihazında "📵 İnternetim yok" ile okutulur. Çıkışta silinir. Müşteri uygulamasında yok |
| Devriyede adım (1.6.8) | Devriye ekranı açılınca `CMPedometer` saymaya başlar ("Hareket ve Fitness" izni o an sorulur); okuma sayfaya yazılır, okutmayla gider (`Adim.swift`, `HoldingTelefon.adim()`); iki nokta arası adımı sunucu hesaplar. Devriye ekranı açıldıktan sonra 3 saat `KonumTakibi` mesai konumuyla okumayı da gönderir (`Adim.oku`, izin sorulmaz; yönetici canlı görünümü). İzin verilmezse devriye yine çalışır. Müşteri uygulamasında yok |
| Proje cihazı (1.6.7) | `/cihaz/…` ekranı açıkken telefonun ekranı kendiliğinden kapanmaz; bağlantı koparsa sayfa bağlantı gelince kendiliğinden yeniden açılır |

## 1. Gerekenler (Apple hesabı açılınca)

1. **Apple Developer Program** (kurumsal; D-U-N-S numarasıyla) → takım kimliği (Team ID).
2. **Kimlikler (Identifiers):** `tr.com.agworld.sistem` (**Push Notifications** açık). Müşteri uygulaması isteğe bağlıdır: firma tek
   uygulamayla çalışabilir (giriş müşteriyi portala, yöneticiyi ofis ekranına, personeli telefon ekranına götürür). Ayrı müşteri
   uygulaması istenirse `tr.com.agworld.sistem.musteri` de açılır.
3. **Sertifika:** Apple Distribution sertifikası (.p12 + parola). Windows'ta: CSR ve gizli anahtar `openssl` ile üretilir, Apple'ın
   verdiği `.cer` ile `.p12` yapılır (macOS'un içe aktarabilmesi için `-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1`).
4. **Profil (Provisioning profile):** her uygulama için "App Store Connect" türü profil (sertifika seçilerek).
5. **APNs anahtarı (.p8):** Keys → "Apple Push Notifications service" → Key ID. Sunucu bununla bildirim gönderir.
6. **App Store Connect API anahtarı (.p8):** Users and Access → Integrations → App Store Connect API → Team Keys (rol: App Manager).
   GitHub paketi doğrudan App Store Connect'e yükler (Mac / Transporter gerekmez).

Paket adları ve uygulama adları `project.yml`'dedir (Android `gradle.properties` ile aynı). Başka firma için orası değişir.

## 2. GitHub gizli değişkenleri (Settings → Secrets and variables → Actions)

| Ad | Ne |
|---|---|
| `APPLE_TEAM_ID` | Takım kimliği |
| `IOS_SERTIFIKA_P12_B64` | Dağıtım sertifikası (.p12) base64 |
| `IOS_SERTIFIKA_PAROLA` | .p12 parolası |
| `IOS_PROFIL_PERSONEL_B64` | Personel uygulamasının App Store profili base64 (zorunlu) |
| `IOS_PROFIL_MUSTERI_B64` | Müşteri uygulamasının profili (isteğe bağlı; yoksa müşteri uygulaması atlanır) |
| `ASC_API_ANAHTAR_P8_B64`, `ASC_API_ANAHTAR_ID`, `ASC_API_ISSUER_ID` | App Store Connect API anahtarı (.p8 base64), Key ID, Issuer ID |

Sonra **Actions → iOS → Run workflow**: paket imzalanır ve API anahtarı tanımlıysa App Store Connect'e yüklenir (TestFlight'ta
10–30 dk işlenir); `.ipa` ayrıca `iphone-paketleri-ipa` içinde durur. Aynı derleme numarası ikinci kez yüklenemez: her yeni
yüklemede `project.yml` → `CURRENT_PROJECT_VERSION` artırılır (Android `surumKodu` ile aynı tutulur). İmza bilgisi yokken iş
akışı yalnız simülatör derlemesi yapar. GitHub'ın Mac makinesi kapasite nedeniyle bazen bulunamaz ("not acquired by Runner"):
iş yeniden çalıştırılır.

## 3. Sunucu (Vercel ortam değişkenleri)

| Ad | Ne |
|---|---|
| `APNS_ANAHTARI` | .p8 dosyasının içeriği base64 |
| `APNS_KEY_ID` | Anahtar kimliği |
| `APNS_TEAM_ID` | Takım kimliği |
| `APNS_BUNDLE_ID` | `tr.com.agworld.sistem` (bildirimler personel uygulamasına) |

## 4. App Store incelemesi için notlar

- **Konum:** yalnız "kullanırken" izni; `UIBackgroundModes`'ta `location` YOK. 1.6.5 (15), arka plan konumu yalnız personel takibi
  için kullanıldığından 2.5.4 ile reddedildi; 1.6.8 (19) ile kaldırıldı. Arka plan konumu yeniden eklenmez (ya da yalnız işletmeye
  özel dağıtımla: Apple Business Manager "Custom App"). İnceleme notuna: "Location is used only while the app is in use: to verify
  the employee is at the workplace when starting a shift and when scanning a patrol checkpoint. The app no longer declares the
  location background mode."
- **Deneme hesabı:** incelemeci için demo firmasında bir personel ve bir müşteri hesabı verilir (telefon + PIN).
- Gizlilik politikası `/gizlilik`, hesap silme `/hesap-silme` (mağaza formunda istenir).
