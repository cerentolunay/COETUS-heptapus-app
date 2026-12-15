# 16+ yaş kontrolü ve mevcut hesapların geçişi

Ürün sahibinin 15 Aralık 2026 tarihli kararı: Coetus **16 yaş ve üzeri** içindir.
Yeni hesaplar ve eski hesaplar aynı politikayı uygular. Eski hesaplara sonraki
girişte bir kez sorulur. 29 Şubat doğumlular, artık yıl olmayan yılda **1 Mart**
günü yaşını doldurmuş sayılır. Bu, kişinin beyanına dayalı uygunluk kontrolüdür;
kimlik belgesi veya gerçek kimlik doğrulaması değildir.

## Kullanıcı akışı

- E-posta ve Google kayıt düğmeleri, tarih boşsa veya yaş yetersizse hesap açma
  isteğini başlatmaz. Türkçe tarih seçici kullanılır; başlangıç tarihi kendiliğinden
  kabul edilmiş sayılmaz.
- Google ile giriş, eski hesap, uygulamanın yeniden açılması ve doğrudan sayfa
  bağlantıları da sunucunun uygunluk kaydını bekler. Profil tamamlama dahil
  korunan ekranlar bu adımdan önce açılmaz.
- Kontrol tamamlanana kadar normal profil/hediye yazımları yapılmaz. Firebase
  Auth kimliği Google girişi veya kesilen kayıt nedeniyle oluşmuş olabilir;
  bu tek başına topluluğa kabul, profil veya token hakkı vermez.
- Çıkış ve yeniden kimlik doğrulamasıyla hesap silme erişilebilir kalır.
  Hesap silmedeki mevcut kilitli token koruması kaldırılmamıştır.

## Veri ve erişim

`confirmAgeEligibility` doğum tarihini sunucunun UTC takvim günüyle değerlendirir.
İstemci UID, asgari yaş veya uygunluk bayrağı göndererek karar üretemez.
Uygun bulunan tarih `users/{uid}/private/age` kaydına Admin SDK ile yazılır:

| Alan | İçerik |
| --- | --- |
| `dateOfBirth` | UTC takvim tarihi |
| `policyVersion` | `1` |
| `checkedAt` | İlk sunucu kontrol zamanı |
| `source` | `self-declaration` |

Kayıt yalnızca sahibine okunabilir; istemciler kendi kayıtlarını bile değiştiremez.
Diğer hesaplar ve moderatör istemcileri okuyamaz. Tam tarih genel profile, özel
claim'e, bildirimlere veya log metinlerine eklenmez. Silme işlemi özel kaydı da
kaldırır. Uygun bulunmayan tarihler bu kayıt altında saklanmaz.

Sunucu, mevcut yönetici rollerini koruyarak Auth tokenına `coetusAgePolicy: 1`
ekler. İstemci tokenını yeniler. Firestore, Storage ve normal callable işlemler
bu sunucu claim'ini gerektirir; her erişimde ek bir yaş belgesi okuması yapılmaz.
Genel profildeki `agePolicyVersion`, tarihin veya kimliğin doğrulandığı rozeti
değildir. Keşfet, bu geçişi tamamlamamış profilleri önermez.

Aynı tarihle yeniden deneme idempotenttir. Kayıt sonrası claim yazımı kesilirse
aynı tarihle yeniden deneme claim'i tamamlar. Önceden kayıtlı tarih farklı bir
tarihle sessizce değiştirilemez. Yeni profil ve **200 token** hediyesi yaş
kontrolünden sonra oluşturulur; tekrar giriş ikinci hediye vermez. Eski bakiye,
kilitli katkı ve 50/20 token makbuzları dönüştürülmez veya sıfırlanmaz.

## Canlı geçiş: bu PR otomatik yayın yapmaz

Kuralları tek başına önce yayımlamak eski uygulamaları ve henüz beyan vermemiş
hesapları keser. Aşağıdaki geçiş, hazır APK ve ayrıca canlı yayın onayı gerektirir.

1. Önce yalnızca yeni yaş callable'ını yayımla; mevcut kuralları ve diğer
   callable'ları bu aşamada değiştirme.
2. Yeni uygulama sürümünü kontrollü olarak kur; e-posta/Google, eski hesap ve
   yeni hesap akışlarını doğrula. Gizlilik metnine özel doğum tarihi kaydını ekle.
3. Yetkili yerel Admin kimliğiyle salt okunur ön kontrolü çalıştır:

   ```sh
   node functions/audit_age_rollout.js --project PROJE_KIMLIGI
   ```

   Araç yalnızca toplamları verir; tarih/UID/e-posta yazdırmaz. Profil sayaçlarının
   yanı sıra kilitli escrow katılımcılarını da kontrol eder. Kimlik bilgileri
   bulunamazsa hata verir; anahtar dosyasını repoya ekleyerek çözmeye çalışma.
4. `pendingLockedAccounts` sıfır değilse **zorunluluğu yayımlama**. Bu hesaplar
   yaş beyanını tamamlamalı veya açık takaslarını mevcut akışta karşılıklı
   kapatmalıdır. Yaşı uygun olmayan birine sahte uygunluk verme; bakiyesini
   silme veya otomatik finansal geçiş başlatma. Yeni test/takasları durdurup
   yayından hemen önce ön kontrolü yinele.
5. Kontrol ve cihaz kabulü tamamlanınca ortak hesap korumasını kullanan mevcut
   Functions ile Firestore/Storage kurallarını koordineli yayımla. Eski token,
   doğrudan istemci yazımı ve güncel uygulamayla tekrar giriş testlerini yap.

Bu ön kontrol bakım penceresi yerine geçmez. Kontrolden sonra eski istemcilerin
yeni kilitli takas başlatmasına izin verilirse sonuç yeniden değerlendirilmelidir.
Geçiş mevcut açık katkıları erişilemez bırakmadan tamamlanmalıdır.

## Doğrulama

Yerel Flutter yerleşim görüntüleri; tarih alanına kaydırılmıştır, gerçek hesap
veya doğum tarihi içermez. Fiziksel telefon ekran görüntüsü değildir.

| 390 × 844 | 320 × 720, %160 yazı |
| --- | --- |
| <img src="ekran-goruntuleri/kayit-16-yas.png" width="220" alt="Türkçe kayıt tarih alanı"> | <img src="ekran-goruntuleri/kayit-16-yas-buyuk-yazi.png" width="180" alt="Küçük ekranda büyük yazıyla tarih alanı"> |

- Flutter: doğum günü sınırı, takvim/yıl sınırı, 29 Şubat, eksik tarih ve
  e-posta/Google kaydının hesap açmadan engellenmesi.
- Firebase emülatörleri: claim olmadan erişim reddi, özel kaydın erişimi ve
  değişmezliği, eşzamanlı tekrarlar, eski bakiye/rol/makbuz koruması, 200 tokenın
  bir defa verilmesi, silme temizliği ve zorunluluk ön kontrolü.
- Chrome + yerel Auth/Firestore/Functions: gerçek `FirebaseAuthRepository` ile
  iki hesapta yaş öncesi profil yokluğu, yaş sonrası tekrar çağrıda 200 token,
  ardından karşılıklı teklif ve kabul.

Bu sonuçlar canlı Google sağlayıcı onayı veya fiziksel telefon kabulü yerine
geçmez. Yeni ücretli doğrulama hizmeti, plan değişikliği veya otomatik deploy yoktur.
