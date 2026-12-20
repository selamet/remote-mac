# Remote Mac — Tasarım

Tarih: 19 Aralık 2026
Durum: onaylandı (20 Aralık 2026). İlk sürümün kapsamı: Mac'ten Mac'e.

## Amaç

Evde, fiziksel bir monitöre ve ev ağına bağlı bir Mac mini duruyor. Sahibi
yazılım geliştirici; bu Mac'in masaüstünü ev dışından görmek ve kontrol etmek
istiyor. Önce M2 MacBook'tan, sonra iPad ve iPhone'dan.

Mini güçlü makine ve ağır işler yapıyor (derlemeler, uzun süren süreçler).
Uzak oturum bu işler çalışırken de akıcı kalmalı; uzaktan kontrol yazılımının
kendisi de mini'nin belleğinden ve işlemcisinden kayda değer bir pay
almamalı.

Kullanıcı sürekli ev dışında çalışıyor ve yanında yalnızca güçsüz cihazlar
taşıyor. Mini onun asıl çalışma bilgisayarı olacak; uzak oturum arada bir
bakılan bir ekran değil, bütün gün içinde çalışılan ortam. Uzak bir sunucu
kiralamak işe yaramıyor, çünkü orada masaüstü arayüzü yok; ihtiyaç tam bir
Mac masaüstü.

Bunun sonucu olarak üç şey birinci sınıf gereksinimdir:

- Metin keskinliği: saatlerce kod okunacak; bulanık yazı kabul edilemez.
- Klavye sadakati: Cmd-Tab, Cmd-Space gibi sistem kısayolları dahil, tuşlar
  mini'ye gitmeli, istemcide kalmamalı.
- Saatler süren oturumda kararlılık: ağ değişince (Wi-Fi'dan mobil veriye)
  oturum kendiliğinden sürmeli.

Önce tek kişilik kişisel bir araç olarak yapılır. Ürüne dönüşme ihtimali açık
tutulur: Apple'ın belgelenmemiş API'leri kullanılmaz ve uygulamalar ücretli
geliştirici hesabıyla imzalanır. Ürün kararı, araç en az bir ay günlük
kullanıldıktan sonra verilir.

## Hedefler

1. Mini'nin gerçek ana ekranını istemcide tam ekran göstermek, klavye ve
   imleç girdisini geri göndermek.
2. Ev dışından, mobil veri ya da yabancı Wi-Fi üzerinden çalışmak; paket
   kaybı olan ve bant genişliği değişen bağlantılar dahil.
3. Mini ağır işlemci ve bellek yükü altındayken akıcı kalmak.
4. Mini'deki ajanı küçük tutmak. Mini üzerinde ölçülecek bütçeler:
   - bağlı değilken: ekran yakalama çalışmıyor, en fazla 30 MB bellek,
     işlemci kullanımı sıfıra yakın;
   - 60 kare/sn yayın sırasında: en fazla 150 MB bellek, tek bir performans
     çekirdeğinin en fazla %15'i.

   Bu bütçeler yalnızca ajanın kendi süreci için değil, "ajan yayın yapıyor"
   ile "ajan çalışmıyor" arasındaki sistem geneli fark olarak ölçülür. Ekran
   yakalama ve sıkıştırma işinin bir kısmı WindowServer'a ve sistemin medya
   süreçlerine düşer; o maliyet de sayılır. (Yazarın kararı.)
5. İstemciyi ince tutmak: donanım çözücüsüyle çözer, çizer, girdiyi iletir.
   Bütün ölçekleme ve bütün hız kararları mini'de verilir.
6. Eklenen gecikme (yakalamadan ekrana, ağ gidiş-dönüş süresi hariç) iyi bir
   bağlantıda ölçümlerin %95'inde en fazla 35 ms.

## Kapsam dışı

- Pencere pencere yayın, pencere yönetimi, uygulama başlatma.
- Sanal ekran. Yayınlanan şey fiziksel monitörün ekranıdır.
- Hesaplar, başkaları için eşleştirme arayüzü, abonelik, App Store dağıtımı,
  çoklu dil.
- Kendi aktarma ya da sinyal sunucumuz.
- Dosya aktarımı.
- Aynı anda birden çok istemci.

Mini'nin sesi ve ortak pano sonradan, ikinci aşama olarak isteniyor. İlk
sürümün kapsamında değiller, ama kontrol protokolü onlara yer bırakmalı
(bkz. Protokol).

## Başarısızlık sayılacak durumlar

Çalışsa bile aşağıdakilerden biri doğruysa proje başarısızdır:

- Mini'deki ajan belleğin ya da işlemcinin büyük bir kısmını kullanıyorsa.
- Mini meşgul olduğu için görüntü ya da imleç takılıyorsa.
- İstemci ağır iş yapmak zorunda kalıyorsa (yazılımla çözme, kendi ekranından
  büyük bir görüntüyü küçültme).

## Kısıtlar

- Sunucu taraf: Mac mini, Apple silicon, macOS 26 ya da sonrası, monitör
  bağlı.
- İlk istemci: M2 işlemcili MacBook, 8 GB bellek, macOS 26.
- Sonraki istemciler: iPadOS/iOS 26 yüklü iPad ve iPhone.
- Ev dışından erişimi Tailscale sağlar; kullanıcı onu her cihaza kurar. NAT
  aşma işini biz yapmıyoruz.
- Bu belgede istisna olarak adı geçenler dışında yalnızca Apple'ın açık
  kütüphaneleri kullanılır. İlk sürümde üçüncü parti bağımlılık yok.
- Kod, isimler ve kod yorumları İngilizce yazılır.
- Sıfırdan yazılır. Benzer amaçlı ticari bir uygulama (mPad), böyle bir
  aracın hangi sistem kütüphanelerini kullandığını anlamak için dışarıdan
  incelendi; onun kodu, görselleri, isimleri ya da protokolü kullanılmıyor.

## Değerlendirilen yollar

1. **Tamamen kendi yazdığımız, Swift ile (seçilen).** Mini'de küçük bir ajan
   ekranı yakalar, istemcinin piksel boyutuna ölçekler, donanımda HEVC'ye
   sıkıştırır ve kendi UDP aktarım katmanımız üzerinden gönderir. Tek bir
   SwiftUI kod tabanından Mac, iPad ve iPhone istemcileri çıkar. Gecikme ve
   kayıp davranışı tamamen bizim elimizde, bağımlılık yok. Bedeli: kötü
   bağlantıda dayanıklılık (kayıp telafisi, hız ayarı) en büyük iş kalemi ve
   onu biz yazarız.
2. **Yakalama ve sıkıştırma bizden, aktarım WebRTC'den.** Kayıp telafisi ve
   hız ayarı hazır gelir, kötü bağlantıda ilk günden çalışır. Bedeli: iki
   tarafta da büyük bir bağımlılık, istemcide ve mini'de daha fazla bellek
   ve işlemci kullanımı, gecikme üzerinde daha az kontrol. İnce istemci ve
   küçük ajan hedefine ters düşer.
3. **Sunshine ve Moonlight kullanmak, hiçbir şey yazmamak.** Bir akşamda
   kurulur, üç platform için de istemcisi var. Bedeli: Sunshine'ın macOS
   tarafı Windows tarafına göre zayıf ve davranışı değiştirmek başkasının
   kod tabanında çalışmak demek. Yine de aşılacak çıtayı görmek için bir
   akşam denemeye değer.

Seçilen: 1. yol. Kullanıcı geliştirici, kapsam küçük (tek kullanıcı, tek
ekran) ve aradığı kalite farkı tam olarak aktarım katmanında; 2. yol o kısmı
hazır bir kütüphaneye bırakırdı.

## Mimari

Üç parça: bir Swift paketi ve iki uygulama hedefi.

### `RemoteKit` (ortak kütüphane)

Hem mini'deki ajan hem istemciler kullanır.

- Veri biçimleri: kontrol mesajları, video paketi başlığı, girdi olayları.
- Sıkıştırılmış kareleri paketlere bölen ve geri birleştiren kısım.
- Oturum şifrelemesi: anahtar türetme ve paket başına doğrulamalı şifreleme.
- Saat ve istatistik tipleri (gidiş-dönüş süresi, kayıp, kare zamanlaması).

İçinde yakalama, sıkıştırma, çözme ya da arayüz kodu yoktur; böylece ekran
olmadan test edilebilir.

### Mini'deki ajan (macOS)

Menü çubuğunda simgesi olan bir arka plan ajanı (Dock simgesi ve ana
penceresi yok). Oturum açılınca kendiliğinden başlar.

- **Dinleyici.** Kontrol bağlantısı için sabit bir TCP portunu dinler. Bağlı
  istemci yokken başka hiçbir şey yapmaz.
- **Yakalama.** Bağlantı gelince ana ekran için tek bir ScreenCaptureKit
  akışı başlatır. Akış, istemcinin istediği çıktı boyutuyla ayarlanır;
  böylece sistem ölçeklemeyi ekran kartında yapar ve kareler istemcinin
  piksel boyutunda gelir.
- **Sıkıştırıcı.** Tek bir VideoToolbox oturumu: HEVC, yalnızca donanım,
  düşük gecikmeli hız kontrolü, kare yeniden sıralama yok, gerçek zamanlı.
  Kareler yakalamadan sıkıştırıcıya kadar ekran kartı belleğinde kalır; ajan
  pikselleri kendi belleğine hiç kopyalamaz.
- **Gönderici.** Her sıkıştırılmış kareyi UDP paketlerine böler ve gönderir.
  Yeniden gönderme ve anahtar kare isteklerini yanıtlar.
- **Hız denetleyici.** İstemcinin raporlarına göre bit hızını ve kare hızını
  belirler.
- **Girdi aktarıcı.** Girdi olaylarını `CGEvent` ile sisteme iletir (klavye,
  imleç hareketi, tuşlar, kaydırma).
- **Güç.** İstemci bağlıyken mini ve ekranı oturum ortasında uyumasın diye
  bir güç kilidi tutar. Bağlantı kesilince bırakır.

Bağlantı kesilince her şey durur ve serbest bırakılır. Oturumlar arasındaki
bellek kullanımı, boşta bütçesidir.

Ajanın yakalama çıktısını, sıkıştırmayı ve göndermeyi yürüten iş parçacıkları
en yüksek kullanıcı önceliğinde çalışır; böylece işletim sistemi onları bir
derlemenin önüne alır. Yük altında takılmaya karşı ana savunma budur;
sıkıştırmanın işlemci çekirdeklerinde değil ayrı donanımda yapılması da buna
eklenir.

### İstemci uygulaması (önce macOS, sonra iPadOS ve iOS)

Çok platformlu tek bir SwiftUI hedefi.

- **Bağlantı ekranı.** Kayıtlı tek bir sunucu (Tailscale adı ya da adresi) ve
  bir Bağlan düğmesi. İlk sürümde cihaz listesi yok.
- **Alıcı.** Kareleri birleştirir, kaybı raporlar, eksik paketlerin yeniden
  gönderilmesini ya da anahtar kare ister.
- **Çözücü ve görüntü.** Sıkıştırılmış veriyi `AVSampleBufferDisplayLayer`'a
  verir; o da donanımda çözüp en az gecikmeyle gösterir. Çözülmüş hiçbir
  kareye bizim kodumuz dokunmaz.
- **Girdi yakalama.** Mac'te: klavye (sistemin izin verdiği ölçüde, normalde
  yerel sistemin alacağı kısayollar dahil), imleç, tuşlar, ivmeli kaydırma.
  iPad ve iPhone'da, sonradan: dokunmanın imlece çevrilmesi, varsa donanım
  klavyesi ve trackpad.
- **Raporlayıcı.** Mini'ye düzenli istatistik gönderir.

İstemci, bağlanırken ve boyut her değiştiğinde (pencere boyutlandırma, ekran
döndürme) çizim alanının piksel boyutunu mini'ye bildirir. Mini yakalamayı ve
sıkıştırıcıyı o boyuta göre yeniden ayarlar; mini ekranının en-boy oranı
korunur, kalan alan boş bırakılır.

## Protokol

İstemci ile mini arasında, ikisi de Tailscale tünelinin içinde iki kanal.

**Kontrol kanalı: TCP.** Uzunluk önekli ikili mesajlar. El sıkışmayı, akış
ayarını (boyut, kare hızı üst sınırı), istatistik raporlarını, anahtar kare
isteklerini ve hız kontrol durumunu taşır. Her mesaj bir tip baytıyla başlar
ve el sıkışmada sürüm bilgisi değiş tokuş edilir; böylece ikinci aşamada ses
ve pano mesajları eski sürümleri bozmadan eklenebilir.

**Medya kanalı: UDP.** Mini'den istemciye video paketlerini, istemciden
mini'ye girdi olaylarını ve yeniden gönderme isteklerini taşır.

- Bir kare, Tailscale tünelinden parçalanmadan geçecek boyutu aşmayan
  paketlere bölünür. Her paket kare numarasını, paket sırasını, paket
  sayısını ve anahtar kare işaretini taşır.
- Kayıp telafisi: ölçülen gidiş-dönüş süresi paketin gösterim anından önce
  gelmesini mümkün kılıyorsa istemci eksik paketleri bir kez ister; değilse
  ya da bu başarısız olursa anahtar kare ister. Akış eski bir kareyi asla
  beklemez: daha yeni ve tam bir kare her zaman öne geçer.
- Hız kontrolü: istemci artan tek yönlü gecikme ya da kayıp bildirince mini
  bit hızını düşürür, bağlantı temizken yavaşça yükseltir. Baskı altında,
  görüntünün birikmesine izin vermeden önce kare hızını düşürür.
- Ekran hareketsizken mini yeni bir şey göndermez; yalnızca duran görüntüyü
  tam kaliteye çıkaran kısa bir dizi iyileştirme karesi gönderir.
- Girdi olayları küçüktür ve hemen gönderilir. İmleç konumu mutlak
  koordinatla gönderilir; kaybolan bir hareketi bir sonraki düzeltir. Tuş ve
  düğme basma/bırakma olayları güvenilir yoldan (kontrol kanalından) gider,
  çünkü kaybolan bir tuş bırakma olayı kabul edilemez.

### Güvenlik

Tailscale tüneli zaten şifreliyor ve kimlik doğruluyor; ağda yalnızca
kullanıcının cihazları var. Bunun üstüne mini ve istemci rastgele 256 bitlik
bir anahtar paylaşır:

- Mini anahtarı ilk açılışta üretir ve bir kez QR kod ve metin olarak
  gösterir. Kullanıcı her istemciye girer. İki tarafta da Keychain'de
  saklanır.
- El sıkışma, anahtara sahip olunduğunu iki yönde de kanıtlar ve her oturum
  için yeni anahtarlar türetir.
- Her UDP paketi oturum anahtarı ve bir paket sayacıyla şifrelenir ve
  doğrulanır; sahte ya da tekrar oynatılan girdi reddedilir.
- Kontrol kanalı da aynı şekilde korunur.
- Anahtar tek başına yetmez (protokol sürümü 2): her istemci cihazı kendi
  imza anahtarını üretir ve Keychain'de saklar. El sıkışmadan sonra açık
  anahtarını, adını ve o oturumun rastgele değerleri üzerine attığı imzayı
  gönderir. Mini yalnızca onaylanmış cihazların açık anahtarlarını saklar.
- Mini'nin tanımadığı cihaz içeri alınmaz: Mac'in ekranında cihazın adı ve
  dört haneli bir kod çıkar, aynı kod cihazda da görünür. İzin verilirse cihaz
  güvenilenlere eklenir ve sonraki bağlantılarda sorulmaz; reddedilirse ya da
  60 saniye yanıt gelmezse bağlantı kapanır. Bu yüzden Mac'in başında kimse
  yokken yeni cihaz eklenemez.
- Güvenilen cihazlar Ayarlar'da listelenir ve tek tek kaldırılabilir. QR
  yenilenince liste de boşalır.

Ajan bütün ağ arayüzlerini dinler ama anahtar olmadan hiçbir şeyi kabul
etmez.

## Kilit ekranı

Çözülmedi; kullanıcı denemeden sonra karar verecek (bkz. Deneme).

Uzaktan kontrol aracı, mini kilitliyken de çalışabiliyorsa en kullanışlı
halindedir. macOS 26'da kullanıcı oturumundaki bir ajanın kilit ekranını
yakalayıp yakalayamadığı ve şifreyi yazıp yazamadığı henüz bilinmiyor. İki
sonuç olabilir:

- **Çalışıyor.** Mini başında kimse yokken kilitli kalabilir; istemci kilit
  ekranını gösterir, kullanıcı şifreyi yazar.
- **Çalışmıyor.** İlk sürüm mini'nin oturumu açık ve kilitsiz kalmasını
  gerektirir; koruma eve fiziksel erişim, Tailscale ve ortak anahtardan
  oluşur. Bunun kabul edilebilir olup olmadığı kullanıcının kararı.

Her iki durumda da mini yeniden başladıktan sonra otomatik oturum açmalıdır;
yoksa biri klavyeden giriş yapana kadar ajan çalışmaz. macOS otomatik
oturum açmaya yalnızca FileVault kapalıyken izin verir.

## Bilinen sınırlama: oturum sırasında monitör açık

Yayınlanan şey fiziksel ekran olduğu için, oturum sürerken evdeki monitör
uyanıktır ve kullanıcının yaptığı her şeyi gösterir. Odadaki herkes
izleyebilir. Görüntüyü yerelde gizlemek sanal ekran gerektirir, o da kapsam
dışı.

Deneme, monitör uyuduğunda, kapatıldığında ya da başka bir girişe
alındığında yakalamanın durduğunu gösterirse çözüm, mini'nin ikinci video
çıkışına takılan ve yayınlanan ekran olarak kullanılan sahte bir HDMI
adaptörüdür (HDMI dummy plug). Sanal ekran kapsam dışı kalır. (Yazarın
kararı.)

### Monitörsüz kullanım

Kullanıcı 20 Aralık 2026'da mini'nin monitör bağlı olmadan da kullanılıp
kullanılamayacağını sordu. Beklenti: macOS monitör yokken de bir ekran
sunar ve yakalama çalışır, ama bu ekran sabit ve düşük çözünürlüklüdür,
yazı keskin olmaz. Mini'de doğrulanmadı; 2. aşamanın ölçüm adımına eklendi.
Keskin görüntü için çözüm yukarıdaki sahte HDMI adaptörüdür. Monitörsüz
kullanımda "oturum sırasında monitör açık" sınırlaması da ortadan kalkar.

## Deneme

Bu belgeden yazılacak ilk plan yalnızca denemeyi kapsar. 2. ve sonraki
aşamaların planı, denemenin sonuçları buraya işlendikten sonra yazılır.
Gerçek donanımda yapılan, sonra atılacak bir deneme, tasarımın dayandığı
soruları yanıtlar. Ondan hiçbir şey saklanmaz.

1. Ana ekranı ScreenCaptureKit ile 60 kare/sn yakala, MacBook boyutunda bir
   çıktıya ölçekle, donanımda HEVC'ye sıkıştır, çıktıyı at. Boştayken ve
   ağır bir derleme çalışırken bellek ve işlemci kullanımını kaydet. Bu,
   Hedefler'deki bütçeleri doğrular ya da düzeltir.
2. Ekranı kilitle; yakalamanın sürüp sürmediğine ve gönderilen klavye
   olaylarının şifre alanına ulaşıp ulaşmadığına bak.
3. Monitörü kapat ya da uyumasını bekle; yakalamanın sürüp sürmediğine bak.

1. madde M2 MacBook'ta yapılabilir; 2. ve 3. maddeler yalnızca monitörüyle
birlikte mini üzerinde anlamlıdır.

### Deneme sonuçları: 1. madde (20 Aralık 2026)

M2 MacBook (8 GB, macOS 26.5.1) üzerinde, ekranın tamamı 2880x1800 piksel,
60 kare/sn hedefiyle yakalandı ve donanımda HEVC'ye sıkıştırıldı. Ekranda
her karede değişen bir test penceresi vardı. Mini'de ölçülmedi.

Bellek (yayın sırasında, sistem geneli ek kullanım):

| Kalem | Ölçülen |
|---|---|
| Ajanın kendi süreci | 31–46 MB |
| Sistemin sıkıştırma servisi (VTEncoderXPCService) | 132 MB |
| WindowServer'daki artış | yaklaşık 25 MB |
| Ekran yakalama servisi (replayd) artışı | yaklaşık 2 MB |
| **Toplam** | **yaklaşık 190–205 MB** |

İşlemci (tek çekirdeğin yüzdesi): ajan %4–6, sıkıştırma servisi %6,
WindowServer'da yaklaşık %6–12 artış, replayd %2–3. Toplam yaklaşık %20–25.

Kare hızı: makine boştayken 57,3, bütün çekirdekler tam yükteyken 57,4
kare/sn. Yük altında kare kaybı yok, sıkıştırma hatası yok.

Sıkıştırma gecikmesi (karenin sıkıştırıcıya verilmesinden çıktının
alınmasına):

| Durum | Orta değer | %95 | En yüksek |
|---|---|---|---|
| Makine boşta | 16 ms | 29 ms | 61 ms |
| Bütün çekirdekler tam yükte | 37 ms | 79 ms | 120 ms |

Sonuç:

- Bellek ve işlemci, Hedefler'deki sistem geneli bütçeyi (150 MB, %15) aşıyor.
  Aşan kısım bizim sürecimiz değil, sistemin sıkıştırma servisi. Bütçenin
  250 MB ve %25 olarak güncellenmesi ya da daha düşük çözünürlükte yeniden
  ölçülmesi gerekiyor; karar kullanıcının.
- Kare hızı yük altında korunuyor.
- Gecikme yük altında iki katından fazla artıyor ve 35 ms hedefini tek başına
  aşıyor. Bu, tasarımın en önemli açık riski. Denenecekler: çıktı işleyicisinin
  önceliğini yükseltmek, çözünürlüğü düşürmek, sıkıştırıcı ayarları.

### Deneme sonuçları: gecikme incelemesi (20 Aralık 2026)

Aynı MacBook'ta, aynı test penceresiyle, her ayar 8 saniye ölçüldü. Her ayar
bir kez çalıştırıldı; değerler kabaca doğrudur, kesin değildir. Sıkıştırma
gecikmesi, ms:

| Ayar | Boşta orta / %95 | Tam yükte orta / %95 |
|---|---|---|
| 2880x1800, HEVC, düşük gecikmeli hız kontrolü (ilk denemedeki ayar) | 16 / 23 | 54 / 88 |
| 2880x1800, HEVC, aynısı + hız öncelikli | 16 / 30 | 69 / 109 |
| 2880x1800, H.264, düşük gecikmeli hız kontrolü | 15 / 19 | 31 / 73 |
| **2880x1800, HEVC, olağan hız kontrolü** | **9 / 11** | **11 / 26** |
| 1920x1200, HEVC, düşük gecikmeli hız kontrolü | 9 / 10 | 10 / 25 |
| 1440x900, HEVC, düşük gecikmeli hız kontrolü | 7 / 9 | 8 / 22 |

Yakalama tarafında (karenin ekrandan bize ulaşması) tam yük altında %95
değeri 11–27 ms arasında ek gecikme görüldü; bir ölçümde 43 ms.

Bulgular:

- Yük altındaki büyük gecikmenin kaynağı işlemci önceliği değil, sıkıştırıcının
  "düşük gecikmeli hız kontrolü" kipinin tam Retina çözünürlükte yavaş
  çalışması. Aynı kip 1920x1200 ve altında sorunsuz.
- Tam çözünürlükte olağan hız kontrolüyle gecikme boşta 9 ms, tam yükte
  11 ms (orta değer). Kare yeniden sıralama bu ayarda da kapalı.
- Olağan hız kontrolü bit hızını daha gevşek tutar (aynı içerikte 14 Mb/sn,
  düşük gecikmeli kipte 3 Mb/sn). Ev dışı bağlantıda bit hızının sıkı
  sınırlanması gerekir; bunun bu kipte ne kadar iyi tutturulabildiği
  ölçülmedi.
- Tam yük altında yakalama ve sıkıştırma birlikte %95'te kabaca 40–50 ms
  ediyor. Hedefler'deki 35 ms, makine boştayken tutuyor; bütün çekirdekler
  tam yükteyken tutmuyor.

Karar (yazarın kararı, onaya açık): tam çözünürlükte olağan hız kontrolü,
1920x1200 ve altında düşük gecikmeli kip kullanılır. Gecikme hedefi "boşta
%95'te 35 ms, tam yük altında %95'te 60 ms" olarak ikiye ayrılır.

2. ve 3. maddeler (kilit ekranı, monitör uykusu) mini üzerinde yapılmadı.

## Aşamalar

1. **Deneme** (yukarıda).
2. **Ev ağında Mac'ten Mac'e.** Ajan ve Mac istemcisi, video ve girdi; kayıp
   için yalnızca anahtar kare isteği. Hattın çalıştığını ve gecikme hedefini
   kanıtlar.
3. **Ev dışı.** Yeniden gönderme, hız kontrolü, ağ değişince yeniden
   bağlanma. Tailscale üzerinden mobil veriyle test edilir.
4. **iPad ve iPhone istemcileri.** Aynı kod tabanı, dokunma girdisinin
   çevrilmesi.
5. **İkinci aşama özellikleri.** Ses, ortak pano.

Her aşama, Hedefler'deki bütçelerin mini üzerinde yeniden ölçülmesiyle
biter.

## Test

- `RemoteKit` birim testleriyle kapsanır: düşen, çoğaltılan ve sırası
  değişen paketlerle bölme ve birleştirme; şifreleme gidiş-dönüşleri ve
  değiştirilmiş ya da tekrar oynatılmış paketlerin reddi; senaryolu rapor
  dizileri için hız denetleyici kararları.
- Bir döngü test düzeneği, göndericiyi ve alıcıyı tek süreçte yapay bir
  bağlantıyla (ayarlanabilir kayıp, gecikme, bant genişliği) çalıştırır;
  böylece aktarım davranışı iki makine olmadan tekrarlanabilir.
- Yakalama, sıkıştırma, çözme ve girdi aktarma gerçek makinelerde elle
  doğrulanır; Hedefler'deki ölçümler alınır.

## Uygulayıcıya bırakılanlar

- Mesaj düzenlerinin ayrıntısı, port numaraları, paket boyutu, zamanlayıcı
  değerleri ve hız denetleyici sabitleri.
- Paket içindeki modül ve dosya düzeni.
- Menü çubuğu öğesinin durum, anahtar gösterimi ve Çıkış dışındaki içeriği.
- Mac istemcisinin sistem kısayollarını, macOS'in izin verdiği ölçüde nasıl
  yakalayacağı.
- CryptoKit'ten hangi doğrulamalı şifrenin ve anahtar türetme işlevinin
  seçileceği.

## Açık sorular

Kullanıcı belgeyi 20 Aralık 2026'da onayladı ve ilk sürümü Mac cihazlarla
sınırladı: mini'deki ajan ve Mac istemcisi. iPad ve iPhone istemcileri
(4. aşama) sonraya kaldı. Aşağıdaki 1. ve 3. sorular açık; ikisi de 2. aşamayı
(ev ağında Mac'ten Mac'e) engellemiyor.

1. Mini'de FileVault kapatılabilir mi? Kapatılamazsa ajanın giriş ekranından
   önce çalışan bir sistem servisi olarak yazılması gerekir; bu farklı bir
   mimaridir.
2. ~~Ücretli Apple Developer hesabı var mı?~~ Cevaplandı (20 Aralık 2026):
   var. İki uygulama da Developer ID ile imzalanır.
3. Mini'ye bağlı monitörün çözünürlüğü nedir? Küçük ekranda kodun okunabilir
   olması için oturum sırasında ekran modunu değiştirmek ya da yakınlaştırma
   eklemek gerekebilir.
