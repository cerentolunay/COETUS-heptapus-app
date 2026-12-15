# Android yayın imzası ve paket kontrolü

Yayın yapılandırması debug anahtarı kullanmaz. `android/key.properties` yoksa,
örnek değer içeriyorsa veya keystore bulunamazsa release derlemesi açık bir
hatayla durur. Debug geliştirme için yayın anahtarı zorunlu değildir.

Uygulamanın mevcut kimliği `com.heptapus.coetus`, görünen adı `Coetus`, kaynak
sürümü `1.0.0+1` olarak korunmuştur. İlk mağaza yüklemesinde bu değerler ve
sonraki yüklemelerde artan build numarası sahibi tarafından kontrol edilmelidir.

## Anahtarın hazırlanması ve korunması

Windows/Android Studio ortamında henüz bir upload anahtarı yoksa:

```powershell
.\tool\New-AndroidUploadKey.ps1
```

Araç RSA 3072 bit upload anahtarı üretir. Parolayı terminale veya komut satırı
argümanlarına yazdırmaz. Var olan anahtarı/properties dosyasını değiştirmeyi
reddeder. Farklı JDK için `-KeytoolPath` verilebilir; sistemin genel PowerShell
çalıştırma politikasını değiştirmek gerekmez.

**Sahibinin yayından önce güvenli olarak, bu bilgisayar dışında yedeklemesi gerekenler:**

- `android/upload-keystore/coetus-upload.jks`
- `android/key.properties` — parolaları içerir.

İki dosya da Git dışında tutulur. Anahtar `.dart_tool` veya `build` altında
değildir; `flutter clean` ile silinmez. Yedek doğrulanmadan ilk mağaza yüklemesi
yapılmamalıdır. Bunları issue, PR, ekran görüntüsü veya sohbet eki olarak paylaşma.
Başka bir makinede mevcut anahtarı geri yükle; yeni anahtar üretmek güncelleme
imzasının devamlılığını sağlamaz.

`android/key.properties.example` yalnızca alanları gösterir. Mevcut bir anahtarın
dosya yolu Android proje dizinine göre veya mutlak yol olarak verilebilir.

## Kaynaktan derleme ve kontrol

Önce sabit bağımlılıklarla analiz/test, ardından gerçek giriş noktası:

```sh
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build appbundle --release --target lib/main.dart
python -m unittest discover -s tool -p test_check_android_artifact.py
python tool/check_android_artifact.py build/app/outputs/bundle/release/app-release.aab --report .dart_tool/release-aab.local.json
```

Flutter işlemlerini aynı checkout'ta eşzamanlı çalıştırma. Yayın derlemesinde
varsayılan bağımlılık/platform hazırlığı açık kalmalıdır. Geliştirme araçları
Android eklenti kaydını dev eklentilerle oluşturmuşsa `--no-pub` kullanarak eski
kayıtla derlemek `integration_test` Java sınıfı hatasına yol açabilir. Üretilen
`GeneratedPluginRegistrant.java` dosyasını elle düzenleme.

Paket aracı SHA-256, AOT varlığı, debug kernel yokluğu ve 64 bit ELF `PT_LOAD`
hizalamasını kontrol eder. APK verildiğinde sıkıştırılmamış native dosyaların
ZIP yerleşimini de inceler. Bu, resmî araçların ve çalışma zamanı testinin
tamamını ikame etmez. Google'ın resmî bundletool sürümüyle ayrıca:

```sh
java -jar BUNDLETOOL.jar validate --bundle=build/app/outputs/bundle/release/app-release.aab
java -jar BUNDLETOOL.jar dump manifest --bundle=build/app/outputs/bundle/release/app-release.aab --module=base
java -jar BUNDLETOOL.jar dump config --bundle=build/app/outputs/bundle/release/app-release.aab
jarsigner -verify build/app/outputs/bundle/release/app-release.aab
```

Manifestte uygulama kimliği, sürüm, hedef SDK ve `debuggable` kontrol edilir.
Bundle yapılandırmasının 16 KB sayfa hizalaması istemesi ve tüm 64 bit ELF
segmentlerinin en az 16 KB hizalanması gerekir. Bundletool ile üretilen APK'da
Android SDK'nın `zipalign -c -P 16 -v 4 DOSYA.apk` kontrolünü de çalıştır.
İmza kontrolü imzanın bütünlüğünü doğrular; kendinden imzalı upload sertifikasının
bir genel sertifika otoritesine bağlı olmaması beklenir.

## Play Console olmadan tamamlanamayan doğrulamalar

Upload sertifikası ile Play'in dağıtımda kullanacağı **app-signing sertifikası**
ayrı olabilir. Play Console hazır olunca gerçek dağıtım SHA-1/SHA-256 değerlerini
Firebase Android uygulamasına kaydet ve Play üzerinden Google girişini yeniden
dene. Yerel upload imzası bu testi tamamlamaz.

16 KB kernel üzerinde kurulum/başlatma ve gerçek cihaz kabulü ayrıca kaydedilir.
Yapısal AAB kontrolü Play'in yüklemeyi kabul ettiğini kanıtlamaz. Destek/gizlilik
sayfaları, hesap sahibi yedeği, canlı yaş geçişi ve cihaz kabulü tamamlanmadan
paket genel yayına hazır sayılmaz. Son AAB, kontrolleri geçen aynı commit'ten
üretilmeli; commit, paket SHA-256 ve test kaydı birlikte tutulmalıdır.

İmzalı release APK, mevcut debug kurulumuna farklı sertifika nedeniyle güncelleme
olarak kurulamayabilir. Bunu aşmak için telefondaki uygulamayı silme veya verisini
temizleme; mevcut test kurulumunun korunmasını planla.

Resmî kaynaklar: [Flutter Android yayını](https://docs.flutter.dev/deployment/android),
[Android 16 KB sayfa desteği](https://developer.android.com/guide/practices/page-sizes),
[bundletool](https://developer.android.com/tools/bundletool).
