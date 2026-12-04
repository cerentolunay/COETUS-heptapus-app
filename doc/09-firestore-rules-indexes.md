# Firestore ve Storage güvenliği, indeksler ve yayın kontrolü

Bu belge çalışan karşılıklı takas modelini açıklar. İki kişi de öğretir ve öğrenir; her biri kendi katkısını kilitler, kapanışta kendi tokenlarını geri alır. Yeni hesap hediyesi bir kez 200 tokendır; eski 50/20 token kayıtları tekrar verilmez veya yeniden hesaplanmaz.

## Veri ve erişim sınırları

| Yol | Okuma | İstemci yazması |
| --- | --- | --- |
| `users/{uid}` | Hesap sahibi; özel alan içermeyen tekil profil için giriş yapmış hesaplar | Kendi genel profil alanları; atomik ve doğrulanan cüzdan/geçiş işlemleri |
| `users/{uid}/private/account` | Yalnızca etkin hesap sahibi, tekil belge | Auth kimliğindeki e-posta ve sunucu zamanı; başka alan eklenemez |
| `teachSkills`, `learnSkills` | Giriş yapmış hesaplar | Sahibi, sunucu onayı alanlarına dokunmadan |
| `matches`, `sessions`, `chats`, `profileConnections` | İlgili katılımcılar | Katılımcı ve durum geçişi kontrolleriyle |
| `chats/{id}/messages`, `schedule` | Sohbet katılımcıları | Kendi mesajı/kendi okundu bilgisi; zaman önerisi ve onayı eşleşen atomik işlemle |
| `notifications` | Alıcı | Oluşturma kurallarına uygun bildirim; sonrasında yalnızca alıcı `read: true` yapabilir veya silebilir |
| `transactions`, `escrows` | İlgili katılımcı | Kapalı; güvenilir sunucu yazar |
| `skillVerifications`, `communityPosts`, yorum/beğeni kayıtları | Yayın durumu, sahiplik ve mevcut kurallara göre | Kapalı; güvenilir sunucu yazar |
| `userSafety`, `moderationAccess` | Yalnızca kendi tekil belgesi | Kapalı |
| `contentReports` | Şikâyeti yapan veya yetkili moderatör | Kapalı |
| Moderasyon özgün içerikleri/eylem geçmişi | Yetkili moderatör | Kapalı |

Firestore bir belgenin bazı alanlarını saklayıp kalanını istemciye döndüremez. Bu nedenle e-posta genel profil belgesinden ayrılır. Telefon, doğum tarihi ve hassas koordinatlar da genel belgeye yazılamaz. Şehir/metin biçimindeki isteğe bağlı `location`, kullanıcı tarafından görünen profil bilgisidir.

Mevcut atomik takas protokolü iki cüzdan belgesini okuduğu için `credits`, `lockedCredits` ve takas referansı kökte kalır; bu alanlar gizli kabul edilemez. Tam bakiye gizliliği için bütün cüzdan okumaları ve işlemleri ayrıca sunucuya taşınmalıdır. Bu görev token protokolünü değiştirmez. Genel profil listesi kapalıdır; keşif sunucunun izinli alanlarla filtrelediği `discoverProfiles` üzerinden yapılır.

Eski kök belgede özel alan kalmışsa başka hesapların belgeyi okuması reddedilir. Hesap sahibi girişte e-postasını atomik olarak özel belgeye taşır. Bütün eski hesapların yayın öncesinde yönetici geçiş aracıyla temizlenmesi gerekir; yalnızca tekrar giriş yapan hesapları beklemek yeterli değildir. Temizlenmemiş bir kök belge karşı tarafın cüzdan okumasını ve dolayısıyla takas işlemini engeller.

Yaş sınırı görevi #48 bu ayrımı kullanmalı: doğum tarihi genel profile eklenmez. `private/account` için yeni alan kuralları ve sunucuda yaş doğrulaması ayrıca tasarlanmalıdır; mevcut istemci kuralları e-posta dışındaki yeni özel alanları kabul etmez. Bu değişiklik yaş sınırını uygulamaz.

## Storage

- Profil fotoğrafı: sahibi yeni JPG/PNG/WebP yükler, en fazla 5 MB; giriş yapmış hesaplar okur. Aynı dosyanın üzerine yazılamaz.
- Topluluk/portföy: sahibi yeni JPG/PNG/WebP yükler, en fazla 10 MB; yayın kaydı oluştuktan sonra dosya ekleme veya değiştirme kapalıdır. Başka hesap, yalnızca yayın kaydı aynı sahibine aitse okur.
- Eski `verificationEvidence`: özel yükleme sahibi veya eski inceleyici okur; genel okumada onaylı kaydın sahibi ile klasördeki UID aynı olmalıdır. Onaylı kayda yeni dosya eklenemez.
- Moderasyon karantinası: yalnızca hem moderatör claim'i hem etkin erişim belgesi olan hesap okur. Normal hesaplar, içerik sahibi dahil, okuyamaz/yazamaz.
- Silinme sürecindeki hesap yeni yükleme yapamaz. Video, boş dosya, fazla boyut, yabancı klasör ve dosya üzerine yazma reddedilir.

Storage kurallarındaki Firestore erişimi tek değerlendirmede en fazla iki ayrı belge kullanır: silinme işareti ve içerik/erişim belgesi. Üçüncü belge gerektiren ek koşullar doğrudan eklenmemelidir.

İndirme URL'si taşıyan bir dosya, bağlantıyı bilenlerce SDK kurallarından bağımsız açılabilir. Bu URL'ler özel kimlik/yaş kanıtları için paylaşılmaz. Moderasyon, yayın fotoğrafını özel karantinaya kopyalayıp özgün nesneyi kaldırır; geri yüklemede yeni indirme tokenı kullanır. Önceden indirilmiş kopyalar geri alınamaz.

## Gerçek sorgu ve indeks envanteri

Çalıştırılabilir sorgu listesi: `functions/release_queries.js`. İstemci ve sunucu sorguları ayrı yetkiyle test edilir. Her canlı sorgu yalnızca belge kimliği seçer ve `limit: 1` kullanır; dönen kimlik rapora yazılmaz.

| Sorgu | Gereken indeks |
| --- | --- |
| Topluluk: `status == published`, `createdAt DESC` | `communityPosts`: status ASC, createdAt DESC |
| Moderasyon: `status == open`, `createdAt DESC` | `contentReports`: status ASC, createdAt DESC |
| Başkasının portföyü: ownerId + status IN approved/published | `skillVerifications`: ownerId ASC, status ASC |
| Kendi portföyü; kullanıcı bildirimleri; okunmamış bildirimler | Tek alan indeksleri / eşitlik indeks birleştirmesi |
| Sohbet, eşleşme, oturum, yüz yüze bağlantı, escrow: participants array-contains | Tek alan dizi indeksi |
| Ledger: fromUserId veya toUserId | Tek alan indeksleri |
| Son ödeme zamanı: dueAt <= zaman, dueAt ASC | Tek alan indeksi; yalnızca sunucu |
| Hesap silme: comments.authorId, likes.userId collection group | `fieldOverrides` içindeki COLLECTION_GROUP ASC indeksleri; yalnızca sunucu |

Diğer mesaj/yorum/eylem geçmişi sıralamaları tek alan indeksi kullanır. Sohbet, bildirim ve takas listeleri şu anda bellekte sıralanır; bu listeler için kullanılmayan `updatedAt` birleşik indeksleri eklenmez. Yeni filtre/sıralama ekleyen geliştirici sorgu listesini ve gerekiyorsa `firestore.indexes.json` dosyasını birlikte günceller.

Emülatör izinleri test eder; birleşik indeks zorunluluğunu üretim gibi uygulamaz. Bu nedenle emülatör başarısı canlı READY kanıtı değildir.

## Yerel doğrulama

```text
node functions/node_modules/firebase-tools/lib/bin/firebase.js emulators:exec --project demo-coetus --config firebase.emulators.json --only firestore,storage,auth "node functions/ci_tests.cjs"
```

CI sıfır atlamayla bütün testlerin geçmesini şart koşar. Ek testler: özel alan kaçakları, geçişte bakiye koruması, yanlış onaylı medya sahibini kullanma, bildirim içeriği/alıcı değiştirme, sahte okundu bilgisi, üçüncü hesap, grup sorguları ve yetkisiz moderasyon.

## Salt okunur canlı kontrol

Proje erişimi olan bir Firebase CLI oturumuyla:

```text
node functions/audit_release_readiness.js --project <proje-kimliği> --account <yetkili-hesap>
```

Araç yayımlanmış kural kaynağını yerelle karşılaştırır, bütün sayfalardaki indeksleri ve field override durumlarını kontrol eder, sınırlı sorguları çalıştırır ve App Check hizmet durumlarını okur. API etkinleştirmez; IAM, plan, faturalandırma, veri veya yayın ayarı değiştirmez. Yetki/API hatası başarı sayılmaz. Çıktı `.dart_tool/release-readiness.local.json` içindedir, Git'e eklenmez. Çıkış kodu 0 kural/indeks/sorgu uyumunu, 2 eksik hazırlığı, 1 araç/oturum hatasını belirtir.

Canlı sorgular yönetici OAuth yetkisiyle çalışır: gerçek indeks uygunluğunu ölçer, kullanıcı güvenlik kurallarını kanıtlamaz. Kullanıcı izinleri emülatörde; son cihaz denemeleri #52'de doğrulanır. Sorgular sınırlı olsa da normal Firestore okuma kotasını kullanır. Kural karşılaştırması, özel profil verilerinin gerçekten taşındığını kanıtlamaz; geçiş aracı ve ayrıca veri sahibi kontrolü gerekir.

## Onaylı yayın sırası

Bu adımlar mevcut görev veya CI tarafından kendiliğinden çalıştırılmaz. Koordineli yayın için:

1. Yerel testler ve PR incelemesi geçer. Eski mobil sürüm genel profil köküne e-posta yazdığı için yeni kurallarla kayıt olamaz; yeni sürüme geçiş planlanır.
2. Güvenilir ADC yetkisiyle kuru geçiş raporu alınır. Araç hiçbir e-posta/UID/değer yazdırmaz:
   `node functions/migrate_profile_privacy.js --project <proje-kimliği>`
3. Çakışmalar yerelde çözülür. Açık yayın onayından sonra aynı araca `--apply --confirm-project <aynı-proje-kimliği>` eklenerek taşıma yapılır. İşlem her profilde atomiktir, tekrar çalıştırılabilir; mevcut özel veriyle farklı değer varsa silmeden/ezmeden durumu bildirir. Silinen hesap yeniden oluşturulmaz. Cüzdan, hediyeler ve takaslar değişmez.
4. Taşıma sonrasında kuru raporda `changed: 0`, `conflicts: 0` doğrulanır. Eski istemcinin yeniden özel alan eklemesini önlemek için bakım penceresi veya eski sürümü durdurma gerekir.
5. #43 dahil gereken sunucu işlevleri, indeksler ve yeni mobil sürüm birlikte hazırlanır. İndekslerin READY olması beklenir; kurallar ve Storage erişim bağlantısı ayrıca yayımlanır. `--force` ile kaynak/indeks temizliği yapılmaz.
6. Salt okunur kontrol yeniden çalıştırılır. İki gerçek test hesabıyla profil/QR, keşif, fotoğraf, sohbet, 60/70 asimetrik kilitleme ve her iki kişiye kendi iadesi denenir. Üçüncü hesap özel veri/mesaj/ledger okuyamaz.
7. Hata varsa yeni yazmalar durdurulur. Güvenli önceki kural sürümü ve mobil sürüm birlikte değerlendirilir; e-postaları tekrar genel profile taşıyan bir geri dönüş yapılmaz. Geçiş öncesi güvenli yedek ve operatör kaydı yerelde tutulur.

## App Check ve hız sınırlama kararı

App Check bu PR ile **zorunlu hâle gelmez** ve yeni ücretli sağlayıcı etkinleştirilmez. Kimlik doğrulama, kural kontrolleri veya kullanıcı hız sınırı yerine geçmez.

1. Android release SHA-256/Play dağıtımı, iOS imzalı paket ve gerçek cihaz listesi hazırlanır. Debug/emülatör ile yayın imzası aynı kabul edilmez.
2. Önce Flutter App Check sağlayıcısı ölçüm amacıyla eklenir: Android Play Integrity, iOS desteklenen App Attest/DeviceCheck. Debug sağlayıcısı yalnızca debug derlemede kullanılır; debug tokenı repoya/loga yazılmaz. Preview yolu Firebase çağırmaz.
3. Enforcement kapalıyken ilgili hizmetlerin doğrulanmış/doğrulanmamış istek oranları izlenir. Eski sürümler ve gerçek imzalı cihazlar ayrı denenir. Doğrulanmamış meşru cihaz varken zorunluluk açılmaz.
4. Cihaz ve imza kontrolleri geçince proje sahibinin ayrı onayıyla hizmet bazında enforcement açılır; erişim sorunu olursa aynı hizmette enforcement geri alınır. Test hesabı/moderatör/hesap silme akışı dahil kontrol edilir.
5. Şikâyet sınırı sunucuda kişi başına 24 saatte 20 yeni hedeftir; aynı hedefe tekrar şikâyet yeni kayıt açmaz. Sayfa/medya sayısı ve dosya boyutu ayrıca sınırlıdır. `maxInstances` kişi başına hız sınırı değildir.
6. Sohbet, keşif ve fotoğraf için kesin kişi başı hız limitleri henüz uygulanmaz. Gerçek kullanım ölçümünden sonra sunucuda atomik sayaç veya doğrulanan işlem kotası planlanır; yalnızca istemcide debounce güvenlik sayılmaz. Bir takasın kabul/kapanış/itiraz ve kendi iadesini bloklayan genel bir kota eklenmez.

Kaynaklar: [Alan bazlı Firestore erişimi](https://firebase.google.com/docs/firestore/security/rules-fields), [Storage koşulları ve iki belge sınırı](https://firebase.google.com/docs/storage/security/rules-conditions), [Flutter App Check kurulumu](https://firebase.google.com/docs/app-check/flutter/default-providers), [Ölçüm](https://firebase.google.com/docs/app-check/monitor-metrics), [Enforcement](https://firebase.google.com/docs/app-check/enable-enforcement).
