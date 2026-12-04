# Google girişi ve şifre sıfırlama

## Yapılan düzeltmeler

- Şifre sıfırlama formu gerçek `FirebaseAuth.sendPasswordResetEmail` çağırır.
  Türkçe e-posta dili ayarlanır; gönderim sürerken tekrar basılamaz. Hatalar formda
  kalır. Başarı metni hesabın varlığını açıklamayan koşullu bir mesajdır.
- Önizleme modunda gerçek e-posta gönderilmez; açık bir uyarı gösterilir.
- Google girişindeki native hesap seçimi kullanıcı beklerken 15 saniyede kesilmez.
  Ağ/kimlik bilgisi işlemlerindeki mevcut süre sınırları korunur.
- Android `ApiException: 10`, kapalı sağlayıcı, iptal, ağ ve giriş sonrasındaki
  Firestore izin hataları ayrı mesajlarla gösterilir. Sağlayıcı ve sertifika
  ayarlarının doğru olduğu bu kod değişikliğinden çıkarılamaz.

## Firebase Console: kullanıcı tarafından yapılacaklar

1. `coetus-bc9c6` projesi → Authentication → Sign-in method / giriş sağlayıcıları.
   Email/Password ve Google sağlayıcılarını etkinleştirip kaydedin. Google için
   proje destek e-postasını seçin.
2. Android uygulaması `com.heptapus.coetus` için telefondaki APK'yı imzalayan
   sertifikanın SHA-1 ve SHA-256 değerlerini Project settings → Your apps altında
   ekleyin. Geliştirme bilgisayarında `cd android` ardından `./gradlew signingReport`
   (Windows: `.\gradlew.bat signingReport`) ile kullanılan anahtarı kontrol edin.
   Play dağıtımında Play Console'un app signing sertifikası da ayrıca gerekir.
3. Güncel `google-services.json` dosyasını indirip `android/app/` altındaki dosyayla
   değiştirin. Uygulamayı normal `lib/main.dart` girişinden yeniden derleyin;
   sadece hot reload yeni yerel OAuth yapılandırmasını uygulamaz.
4. iOS için mevcut Firebase plist dosyasında CLIENT_ID / REVERSED_CLIENT_ID ve
   Info.plist'te Google dönüş URL şeması yok. Sağlayıcı ayarlarından sonra güncel
   iOS yapılandırmasını indirin; Google Sign-In iOS kurulumuna göre CLIENT_ID ve
   ters client ID URL şemasını ekleyin. Başka platformun client ID'sini uydurmayın.
5. Authentication → Templates bölümünde şifre sıfırlama şablonunu inceleyin;
   gerekiyorsa uygulama adı/destek e-postasını düzenleyin. Adres ve proje eşleşmeli.
6. Yeni hesaplar için 200 token akışında güncel `firestore.rules` da etkin olmalı. Eski
   hediye kayıtları korunur; giriş testi bakiyeyi sıfırlama gerekçesi değildir. Google hesabı
   doğrulandığı hâlde profil/token izni reddedilirse sorun OAuth'tan farklıdır.

ÖNİZLEME · ÇEVRİMDIŞI etiketi olan sürüm gerçek Google hesabına bağlanmaz;
önizlemenin yerel örnek hesabı gerçek giriş testi değildir. Bu iki Auth özelliği
Cloud Functions eklenmesini gerektirmez; Auth hizmetinin kendi kotaları geçerlidir.
İlk kod doğrulaması bu canlı adımları kapsamıyordu. 4 Aralık 2026'da kullanıcının
onayıyla canlı hazırlık ve aşağıdaki cihaz testleri ayrıca tamamlandı.

## Doğrulama

Flutter testleri gerçek e-posta göndermeden form doğrulamasını, bekleme ve tekrar
basma engelini, gönderim hatasında yeniden denemeyi ve Google hata ayrımını kontrol
eder. Fiziksel cihazda hem e-posta hesabı hem Google hesabı ayrıca denenir.

## 4 Aralık 2026 — doğrulanan normal APK

Samsung SM-A336E'ye `lib/main.dart` üzerinden derlenen ARM64 debug APK, uygulama
kaldırılmadan kuruldu. Kullanıcı şu sonuçları cihazda doğruladı:

- Google hesap seçimini iptal etme ve yeniden giriş başarılı.
- Hesap seçiminde yaklaşık 30 saniye bekleme sonrasında giriş başarılı.
- Sıfırlama e-postası gerçek gelen kutusuna ulaştı ve yeni parolayla giriş başarılı.
- İkinci sıfırlamadan sonra bilinen önceki parola reddedildi, son parola çalıştı.
- İnternet kapalıyken bağlantı hatası gösterildi; internet açılınca giriş başarılı.

Bu sonuçlar önizleme testi değildir. APK sertifikasından alınan debug SHA-1 ve
SHA-256 Firebase'e kaydedildi; Android istemci yapılandırması yenilendi.
Play Console uygulama kaydı henüz yok. Upload/Play sertifikaları ve mağazadan
kurulan sürümde Google girişi henüz doğrulanmadı; [yayın imzası görevi](../gorevler/19.md)
ve [Play Console görevi](../gorevler/21.md) tamamlandığında ayrıca denenmeli.

## İzin hatasını kuralları değiştirmeden deneme

`integration_test/login_permission_test.dart`, gerçek Firestore SDK'sıyla
`_coetusDiagnostics/permission-denied` yolunu yalnızca sunucudan okumayı dener.
Bu yolun kuralı yoktur; varsayılan ret kuralı `permission-denied` döndürmelidir.
Gerçek kullanıcı belgesi okunmaz, veri yazılmaz, hesap oluşturulmaz ve oturum
açılıp kapatılmaz. İnternet açık olmalıdır; bağlantı hatası başarılı izin testi
sayılmaz.

Test, üretimde kullanılan `LoginPage` ekranına bir test deposu verir. E-posta ve
Google düğmelerinden gelen istekler gerçek kimlik doğrulama yerine bu reddedilen
okumaya yöneltilir. Her düğmede hata mesajı, başarı/yönlendirme olmaması ve yeniden
deneme doğrulanır. Mevcut Auth oturumunun değişmediği de kontrol edilir. Bu kontrollü
hata gösterimi testi, normal uygulamada Google/e-posta girişinin yerine sayılmaz.

Yerel Flutter testleri: `flutter test --no-pub test/auth_help_test.dart test/login_error_recovery_test.dart`.
Cihaz testi geçici APK gerektirir; normal uygulamayı yedekleyip aynı imzalı APK'yı
`adb install -r` ile üzerine kurun. Testten sonra normal APK'yı yine `-r` ile geri
yükleyin. Uygulamayı kaldırmayın ve verisini temizlemeyin. Firebase kurallarını
değiştirmeyin. Test sonucu ve tamamlanmayan kontroller [görev kaydında](../gorevler/10.md)
tutulur.

Önceden kurulmuş test APK'sına bağlanan sürücü
`test_driver/login_permission_driver.dart` dosyasıdır. APK'nın Dart VM servis URI'si
ADB üzerinden boş bir yerel porta yönlendirildikten sonra çalıştırılır:

```powershell
flutter drive --no-pub --device-id <CIHAZ_ID> --use-existing-app=<YONLENDIRILMIS_VM_URI> --driver=test_driver/login_permission_driver.dart --target=integration_test/login_permission_test.dart
```

`--use-existing-app` önceden kurulan test APK'sına bağlanır. Bu komut yeni APK
kurmaz; normal sürümü geri yükleme adımı ayrıca tamamlanmalıdır.
