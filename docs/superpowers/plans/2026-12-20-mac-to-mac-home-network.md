# Ev Ağında Mac'ten Mac'e — Uygulama Planı

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Hedef:** Mini'deki ajan ana ekranı yakalayıp HEVC olarak yayınlar; Mac istemcisi görüntüyü gösterir, klavye ve imleç girdisini geri yollar. Aynı ev ağında, tek istemci.

**Mimari:** Tek bir Swift paketi. `RemoteKit` veri biçimlerini, paketlemeyi ve şifrelemeyi taşır ve ekransız test edilir. `RemoteHostCore` ve `RemoteClientCore` yakalama, sıkıştırma, çözme ve ağ oturumunu taşır; `RemoteHost` ve `RemoteClient` ince çalıştırılabilir hedeflerdir. Kontrol TCP, medya UDP üzerinden gider; ikisi de ortak anahtardan türetilen oturum anahtarıyla korunur.

**Teknolojiler:** Swift 6.3 (dil kipi 5), SwiftPM, Swift Testing, ScreenCaptureKit, VideoToolbox, AVFoundation, Network.framework, CryptoKit, AppKit/SwiftUI.

**Tasarım belgesi:** `docs/superpowers/specs/2026-12-19-remote-mac-design.md` (uygulayıcı ikisini birlikte okur). Bu plan belgedeki 2. aşamayı kapsar. 3. aşama (yeniden gönderme, hız kontrolü, ağ değişiminde yeniden bağlanma), iPad/iPhone, ses ve pano bu planın dışındadır.

## Genel kısıtlar

- macOS 26 ya da sonrası, Apple silicon. `Package.swift` içinde `platforms: [.macOS(.v26)]`.
- Üçüncü parti bağımlılık yok. Apple'ın belgelenmemiş API'leri yok.
- Kod, isimler ve kod yorumları İngilizce. Belgeler Türkçe.
- Sıkıştırma: HEVC, yalnızca donanım, kare yeniden sıralama kapalı, gerçek zamanlı. Genişlik × yükseklik 1920 × 1200'ü aşıyorsa olağan hız kontrolü, aşmıyorsa düşük gecikmeli hız kontrolü.
- Yakalanan kareler ajan belleğine kopyalanmaz; `CVPixelBuffer` yakalamadan sıkıştırıcıya olduğu gibi geçer.
- Yakalama, sıkıştırma ve gönderme kuyrukları `.userInteractive` önceliğinde.
- İstemci bağlı değilken yakalama ve sıkıştırıcı yoktur.
- Portlar: kontrol TCP 47800, medya UDP 47801. UDP yükü en fazla 1200 bayt (şifreleme ek yükü dahil).
- Paket kimlikleri: `com.selametsamli.remotemac.host`, `com.selametsamli.remotemac.client`.
- Bütçeler (mini'de, sistem geneli fark): yayın sırasında en fazla 250 MB ve tek çekirdeğin %25'i; bağlı değilken en fazla 30 MB. Gecikme (yakalamadan ekrana, ağ hariç): boşta %95'te 35 ms, tam yükte %95'te 60 ms.
- Uygulamanın adı **Remote Mac** (20 Aralık 2026). Logo: tuvaldeki A önerisi (çentikli oval, ortasında mini); menü çubuğunda düz halka hali.
- Her görev bir GitHub issue'sudur (`selamet/remote-mac`, issue numarası = görev numarası). Commit biçimi: `RM-<issue no>-<tip>: <açıklama>`, AI atfı yok. Her görev kendi `RM-<issue no>` dalında yapılır, testleri geçince `main`'e ileri sarılarak alınır ve itilir; issue commit'e bağlanarak kapatılır.

## İnceleme odağı

Tasarım belgesinin ima ettiği ama açıkça yazmadığı, kullanıcıyı en çok vuracak beş durum. Her birinin testi ilgili görevde.

1. **Bağlantı tuş basılıyken koparsa** mini'de tuş basılı kalmamalı: ajan basılı bütün tuş ve düğmeleri bırakır. (Görev 7)
2. **İstemci penceresi sürüklenerek boyutlandırılırsa** art arda gelen boyut istekleri her seferinde yakalamayı yeniden kurmamalı: 200 ms içindeki istekler tek yeniden ayara iner. (Görev 8)
3. **Yakalama oturum ortasında durursa** (ekran uyudu, ekran düzeni değişti) istemci asılı kalmamalı: ajan nedenini bildirip oturumu kapatır, istemci bunu gösterir. (Görev 8)
4. **Kimliği doğrulanmamış biri bozuk ya da dev uzunlukta mesaj gönderirse** ajan bellek ayırmadan bağlantıyı kapatır: mesaj uzunluğu en fazla 1 MiB. (Görev 2)
5. **Bir istemci bağlıyken ikincisi gelirse** ilk oturum bozulmaz: ikinci "meşgul" yanıtıyla reddedilir. (Görev 8)

---

## Dosya düzeni

```
Package.swift
Sources/RemoteKit/
  Wire.swift              ByteWriter, ByteReader
  ControlMessage.swift    control message enum + codec
  MessageFramer.swift     length-prefixed framing for TCP
  InputEvent.swift        pointer/scroll events sent over UDP
  VideoPacket.swift       header, Packetizer, Reassembler
  SessionCrypto.swift     handshake, key derivation, PacketSealer/Opener
  MediaPacket.swift       UDP envelope: kind byte + sealed payload
  SimulatedLink.swift     lossy/delayed in-memory link for tests
Sources/RemoteHostCore/
  StreamGeometry.swift    letterbox math, EncoderSettings
  FrameSource.swift       protocol + ScreenFrameSource (ScreenCaptureKit)
  VideoEncoder.swift      VideoToolbox wrapper, Annex B output
  InputSink.swift         protocol + CGEventInputSink, PressedKeyTracker, PointerMapper
  HostSession.swift       one client's session state machine
  HostServer.swift        listeners, single-client policy
  KeyStore.swift          Keychain access for the shared key
  PowerGuard.swift        sleep assertion while a client is connected
Sources/RemoteHost/
  main.swift              menu bar app
Sources/RemoteClientCore/
  ClientTransport.swift   connection, handshake, receive loop, input send
  HEVCSampleBuilder.swift Annex B -> CMSampleBuffer
  VideoDisplayView.swift  AVSampleBufferDisplayLayer host view
  InputCapture.swift      NSEvent -> ControlMessage / InputEvent
  LatencyMeter.swift      clock offset + capture-to-display statistics
Sources/RemoteUI/
  Theme.swift             colors, fonts, shared SwiftUI components
  TickGauge.swift         ticked oval gauge + GaugeMath
Sources/RemoteClient/
  main.swift              connect screen + stream window
Tests/RemoteKitTests/…  Tests/RemoteHostCoreTests/…  Tests/RemoteClientCoreTests/…  Tests/EndToEndTests/…
scripts/bundle.sh         builds and signs the two .app bundles
```

---

### Task 1: Paket iskeleti ve bayt okuma/yazma

**Dosyalar:** Oluştur: `Package.swift`, `.gitignore`, `Sources/RemoteKit/Wire.swift`, `Tests/RemoteKitTests/WireTests.swift`; diğer hedefler için boş birer yer tutucu kaynak dosya.

**Arayüzler — üretir:**
```swift
public struct ByteWriter { public init(); public private(set) var data: Data
  public mutating func u8(_ v: UInt8); u16(_ v: UInt16); u32(_ v: UInt32); u64(_ v: UInt64)
  public mutating func bytes(_ d: Data)          // raw
  public mutating func lengthPrefixed(_ d: Data) // u16 length + bytes
}
public struct ByteReader { public init(_ data: Data); public var remaining: Int
  public mutating func u8() throws -> UInt8; u16(); u32(); u64()
  public mutating func bytes(_ count: Int) throws -> Data
  public mutating func lengthPrefixed() throws -> Data
  public mutating func rest() -> Data
}
public enum WireError: Error, Equatable { case truncated, invalid(String) }
```
Bütün tamsayılar big-endian.

- [ ] **Adım 1:** `git init`, `RM-2` dalını aç. `Package.swift`: swift-tools-version 6.0, `swiftLanguageModes: [.v5]`, hedefler `RemoteKit`, `RemoteHostCore` (RemoteKit'e bağlı), `RemoteClientCore` (RemoteKit'e bağlı), çalıştırılabilir `RemoteHost`, `RemoteClient`, ve dört test hedefi (`EndToEndTests` üç kütüphaneye de bağlı).
- [ ] **Adım 2: Başarısız testi yaz.**
```swift
@Test func roundTripsIntegersBigEndian() throws {
    var w = ByteWriter(); w.u8(0xAB); w.u16(0x0102); w.u32(0x0A0B0C0D); w.u64(1 << 40)
    #expect(w.data.prefix(3) == Data([0xAB, 0x01, 0x02]))
    var r = ByteReader(w.data)
    #expect(try r.u8() == 0xAB); #expect(try r.u16() == 0x0102)
    #expect(try r.u32() == 0x0A0B0C0D); #expect(try r.u64() == 1 << 40); #expect(r.remaining == 0)
}
@Test func readingPastEndThrowsTruncated() {
    var r = ByteReader(Data([1])); #expect(throws: WireError.truncated) { try r.u16() }
}
@Test func lengthPrefixedRoundTrips() throws {
    var w = ByteWriter(); w.lengthPrefixed(Data("hi".utf8)); var r = ByteReader(w.data)
    #expect(try r.lengthPrefixed() == Data("hi".utf8))
}
```
- [ ] **Adım 3:** `swift test --filter WireTests` çalıştır; derleme hatasıyla başarısız olduğunu gör.
- [ ] **Adım 4:** `Wire.swift` içinde yukarıdaki arayüzü uygula.
- [ ] **Adım 5:** `swift test --filter WireTests` — 3 test geçer.
- [ ] **Adım 6:** Commit: `RM-1-core: add package scaffold and byte reader/writer`

### Task 2: Kontrol mesajları, girdi olayları ve çerçeveleme

**Dosyalar:** Oluştur: `Sources/RemoteKit/ControlMessage.swift`, `MessageFramer.swift`, `InputEvent.swift`; test: `Tests/RemoteKitTests/ControlMessageTests.swift`, `MessageFramerTests.swift`.

**Arayüzler — tüketir:** `ByteWriter`, `ByteReader`, `WireError`. **Üretir:**
```swift
public let protocolVersion: UInt16 = 1
public enum ByeReason: UInt8 { case userQuit = 0, busy = 1, captureStopped = 2, authFailed = 3, protocolError = 4 }
public enum ControlMessage: Equatable {
  case hello(version: UInt16, clientNonce: Data)            // 0x01, nonce 32 bytes
  case helloAck(hostNonce: Data, proof: Data)               // 0x02
  case clientProof(Data)                                    // 0x03
  case configure(width: UInt16, height: UInt16, fps: UInt8) // 0x10
  case streamInfo(width: UInt16, height: UInt16, displayWidth: UInt16, displayHeight: UInt16) // 0x11
  case requestKeyframe                                      // 0x12
  case key(code: UInt16, down: Bool, flags: UInt32)         // 0x20  (macOS virtual key code, CGEventFlags raw low 32 bits)
  case button(index: UInt8, down: Bool, x: UInt16, y: UInt16, clicks: UInt8) // 0x21
  case ping(clientTime: UInt64)                             // 0x30  nanoseconds, client monotonic clock
  case pong(clientTime: UInt64, hostTime: UInt64)           // 0x31
  case bye(ByeReason)                                       // 0x3F
  public func encoded() -> Data
  public init(decoding: Data) throws    // WireError.invalid("type") for unknown type byte
}
public enum InputEvent: Equatable {     // sent over UDP, loss tolerated
  case pointer(x: UInt16, y: UInt16)                        // 0x01  0…65535 across the streamed picture
  case scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8) // 0x02  pixel deltas
  public func encoded() -> Data; public init(decoding: Data) throws
}
public struct MessageFramer { public static let maxLength = 1 << 20
  public init()
  public static func frame(_ payload: Data) -> Data          // u32 length + payload
  public mutating func append(_ chunk: Data) throws -> [Data] // throws WireError.invalid("length") above maxLength
}
```

- [ ] **Adım 1: Başarısız testleri yaz.** `everyMessageRoundTrips` (yukarıdaki her durum için `ControlMessage(decoding: m.encoded()) == m`), `unknownTypeIsInvalid` (`Data([0x7E])` → `WireError.invalid("type")`), `inputEventsRoundTrip`, ve:
```swift
@Test func framerReassemblesSplitAndCoalescedChunks() throws {
    let a = MessageFramer.frame(Data([1,2,3])), b = MessageFramer.frame(Data([9]))
    var f = MessageFramer(); let all = a + b
    #expect(try f.append(all.prefix(2)).isEmpty)
    #expect(try f.append(all.dropFirst(2)) == [Data([1,2,3]), Data([9])])
}
@Test func framerRejectsOversizedLengthWithoutBuffering() {   // İnceleme odağı 4
    var f = MessageFramer()
    #expect(throws: WireError.invalid("length")) { try f.append(Data([0xFF,0xFF,0xFF,0xFF])) }
}
```
- [ ] **Adım 2:** `swift test --filter RemoteKitTests` — başarısız.
- [ ] **Adım 3:** Üç dosyayı uygula. `append` uzunluğu, gövdeyi beklemeden, dört bayt gelir gelmez denetler.
- [ ] **Adım 4:** `swift test --filter RemoteKitTests` — geçer.
- [ ] **Adım 5:** Commit: `RM-2-core: add control messages, input events and framing`

### Task 3: Video paketleme ve birleştirme

**Dosyalar:** Oluştur: `Sources/RemoteKit/VideoPacket.swift`; test: `Tests/RemoteKitTests/VideoPacketTests.swift`.

**Arayüzler — üretir:**
```swift
public struct EncodedFrame: Equatable { public var number: UInt32; public var isKeyframe: Bool
  public var captureTime: UInt64   // host monotonic nanoseconds
  public var data: Data }          // Annex B; keyframes start with VPS/SPS/PPS
public struct VideoPacket: Equatable {    // 17-byte header, layout below; flags bit0 = keyframe
  public var frame: UInt32; public var index: UInt16; public var count: UInt16
  public var isKeyframe: Bool; public var captureTime: UInt64; public var payload: Data
  public static let headerSize = 17
  public func encoded() -> Data; public init(decoding: Data) throws }
public enum Packetizer { public static func packets(for frame: EncodedFrame, maxPayload: Int) -> [VideoPacket] }
public struct Reassembler { public init()
  public enum Output: Equatable { case frame(EncodedFrame), needKeyframe }
  public mutating func ingest(_ p: VideoPacket) -> [Output] }
```
Başlık düzeni: `frame u32, index u16, count u16, flags u8, captureTime u64` = 17 bayt.

Birleştirici kuralları (testler bunları sabitler): yalnızca en yeni kareyi biriktirir; daha yeni bir karenin paketi gelince eksik kalan eski kare atılır. Anahtar olmayan bir kare, ancak bir önceki numaralı kare teslim edildiyse teslim edilir; değilse atılır ve `needKeyframe` çıkar. `needKeyframe`, bir anahtar kare teslim edilene kadar en fazla bir kez çıkar. Yinelenen ve eski karelere ait paketler yok sayılır.

- [ ] **Adım 1: Başarısız testleri yaz.**
```swift
func frame(_ n: UInt32, key: Bool, size: Int = 3000) -> EncodedFrame {
    EncodedFrame(number: n, isKeyframe: key, captureTime: UInt64(n), data: Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &+ Int(n)) })) }
@Test func splitsAndReassemblesInOrder() {
    let f = frame(1, key: true); let ps = Packetizer.packets(for: f, maxPayload: 1000)
    #expect(ps.count == 3); #expect(ps.allSatisfy { $0.payload.count <= 1000 })
    var r = Reassembler(); #expect(ps.flatMap { r.ingest($0) } == [.frame(f)]) }
@Test func toleratesReorderAndDuplicates() {
    let f = frame(1, key: true); var ps = Packetizer.packets(for: f, maxPayload: 1000); ps.swapAt(0, 2); ps.append(ps[1])
    var r = Reassembler(); #expect(ps.flatMap { r.ingest($0) } == [.frame(f)]) }
@Test func lostPacketAsksForKeyframeOnceThenRecovers() {
    var r = Reassembler(); var out: [Reassembler.Output] = []
    for p in Packetizer.packets(for: frame(1, key: true), maxPayload: 1000) { out += r.ingest(p) }
    for p in Packetizer.packets(for: frame(2, key: false), maxPayload: 1000).dropLast() { out += r.ingest(p) }   // frame 2 incomplete
    for n in UInt32(3)...4 { for p in Packetizer.packets(for: frame(n, key: false), maxPayload: 1000) { out += r.ingest(p) } }
    let k = frame(5, key: true); for p in Packetizer.packets(for: k, maxPayload: 1000) { out += r.ingest(p) }
    #expect(out == [.frame(frame(1, key: true)), .needKeyframe, .frame(k)]) }
@Test func packetHeaderRoundTrips() throws {
    let p = Packetizer.packets(for: frame(7, key: true), maxPayload: 500)[1]
    #expect(try VideoPacket(decoding: p.encoded()) == p) }
@Test func emptyFrameProducesNoPackets() { #expect(Packetizer.packets(for: frame(1, key: true, size: 0), maxPayload: 1000).isEmpty) }
```
- [ ] **Adım 2:** `swift test --filter VideoPacketTests` — başarısız.
- [ ] **Adım 3:** `VideoPacket.swift` dosyasını uygula.
- [ ] **Adım 4:** `swift test --filter VideoPacketTests` — 5 test geçer.
- [ ] **Adım 5:** Commit: `RM-3-core: add video packetizer and reassembler`

### Task 4: Oturum şifrelemesi

**Dosyalar:** Oluştur: `Sources/RemoteKit/SessionCrypto.swift`, `MediaPacket.swift`; test: `Tests/RemoteKitTests/SessionCryptoTests.swift`.

**Arayüzler — üretir:**
```swift
public struct SharedKey: Equatable { public let raw: Data   // 32 bytes
  public init(raw: Data) throws; public static func generate() -> SharedKey
  public var displayString: String; public init(displayString: String) throws }  // base32, groups of 4, dashes ignored on input
public enum Direction { case clientToHost, hostToClient }
public struct SessionKeys { public init(shared: SharedKey, clientNonce: Data, hostNonce: Data)
  public func hostProof() -> Data; public func clientProof() -> Data          // 32 bytes each
  public func sealer(_ d: Direction) -> PacketSealer; public func opener(_ d: Direction) -> PacketOpener }
public struct PacketSealer { public mutating func seal(_ plaintext: Data) -> Data }   // u64 counter + ChaChaPoly ciphertext + 16-byte tag
public struct PacketOpener { public mutating func open(_ sealed: Data) throws -> Data }
public enum CryptoError: Error, Equatable { case badKey, authentication, replay }
public enum MediaKind: UInt8 { case video = 1, input = 2 }
public enum MediaPacket { public static func wrap(_ k: MediaKind, _ body: Data) -> Data
  public static func unwrap(_ d: Data) throws -> (MediaKind, Data) }           // plaintext inside the sealed packet
public let sealOverhead = 24
```
Türetme: HKDF-SHA256, girdi anahtarı ortak anahtar, tuz `clientNonce + hostNonce`, bilgi dizgileri `"remote-mac v1 c2h"`, `"remote-mac v1 h2c"`, `"remote-mac v1 proof"`. Kanıtlar: kanıt anahtarıyla HMAC-SHA256, mesaj `"host"` ya da `"client"`. Sayaç ChaChaPoly nonce'unun son 8 baytıdır. Açıcı 64 paketlik kayan pencereyle tekrarı reddeder: pencerenin gerisindeki ya da daha önce görülmüş sayaç `replay`. Aynı sealer/opener çifti kontrol kanalında her çerçevelenmiş mesaj için de kullanılır (kontrol ve medya için ayrı örnekler; kontrol için bilgi dizgilerine `" ctl"` eklenir).

- [ ] **Adım 1: Başarısız testleri yaz:** `sealOpenRoundTrips`; `tamperedCiphertextFailsAuthentication` (bir bayt çevir → `.authentication`); `replayedPacketIsRejected` (aynı paketi iki kez aç → ikincisi `.replay`); `outOfOrderWithinWindowIsAccepted` (3, 1, 2 sırasıyla açılır); `packetOlderThanWindowIsRejected` (70 paket mühürle, sonuncuyu aç, ilkini aç → `.replay`); `wrongSharedKeyFailsProofAndOpen` (farklı anahtarlı iki `SessionKeys`: `hostProof` farklı, `open` → `.authentication`); `directionsUseDifferentKeys` (c2h ile mühürlenen h2c ile açılamaz); `displayStringRoundTrips`; `sealedSizeIsPlaintextPlusOverhead` (`seal(Data(count: 100)).count == 100 + sealOverhead`).
- [ ] **Adım 2:** `swift test --filter SessionCryptoTests` — başarısız.
- [ ] **Adım 3:** CryptoKit ile uygula.
- [ ] **Adım 4:** `swift test --filter SessionCryptoTests` — 9 test geçer.
- [ ] **Adım 5:** Commit: `RM-4-core: add session key derivation and packet sealing`

### Task 5: Yapay bağlantı ve uçtan uca aktarım testi

**Dosyalar:** Oluştur: `Sources/RemoteKit/SimulatedLink.swift`; test: `Tests/RemoteKitTests/TransportLoopTests.swift`.

**Arayüzler — tüketir:** Görev 3 ve 4'ün türleri. **Üretir:**
```swift
public struct SimulatedLink { public init(lossPercent: Int, reorderWindow: Int, seed: UInt64)
  public mutating func send(_ packet: Data); public mutating func drain() -> [Data] }  // deterministic for a given seed
```

- [ ] **Adım 1: Başarısız testi yaz.** `lossyLinkRecoversThroughKeyframeRequests`: 300 kare üret (ilki anahtar kare, her biri 4000 bayt); her kareyi `Packetizer` (maxPayload `1200 - sealOverhead - 1 - VideoPacket.headerSize`) → `MediaPacket.wrap(.video)` → `seal` → `SimulatedLink(lossPercent: 5, reorderWindow: 3, seed: 42)` → `open` → `unwrap` → `Reassembler` hattından geçir. Birleştirici `needKeyframe` verdiğinde bir sonraki kareyi anahtar kare olarak üret. Beklenenler: mühürlü hiçbir paket 1200 baytı aşmaz; teslim edilen her karenin verisi gönderilenle aynıdır; teslim edilen kare sayısı 150'den fazladır; son 20 kareden en az biri teslim edilmiştir. İkinci test `cleanLinkDeliversEveryFrame`: kayıp 0 iken 300 karenin tamamı sırayla teslim edilir, hiç `needKeyframe` çıkmaz.
- [ ] **Adım 2:** `swift test --filter TransportLoopTests` — başarısız.
- [ ] **Adım 3:** `SimulatedLink` uygula (SplitMix64 ile tohumlanan üreteç).
- [ ] **Adım 4:** `swift test --filter TransportLoopTests` — 2 test geçer. Geçmezse hata Görev 3 ya da 4'tedir; orada düzelt.
- [ ] **Adım 5:** Commit: `RM-5-test: add simulated link and transport loop tests`

### Task 6: Görüntü geometrisi, kare kaynağı ve sıkıştırıcı

**Dosyalar:** Oluştur: `Sources/RemoteHostCore/StreamGeometry.swift`, `FrameSource.swift`, `VideoEncoder.swift`; test: `Tests/RemoteHostCoreTests/StreamGeometryTests.swift`, `VideoEncoderTests.swift`.

**Arayüzler — tüketir:** `EncodedFrame`. **Üretir:**
```swift
public struct PixelSize: Equatable { public var width: Int; public var height: Int }
public enum StreamGeometry {
  /// Largest size with the display's aspect ratio that fits inside `client`, never larger than `display`, both dimensions even, at least 320x200.
  public static func fit(display: PixelSize, into client: PixelSize) -> PixelSize }
public struct EncoderSettings: Equatable { public var size: PixelSize; public var fps: Int
  public var lowLatencyRateControl: Bool; public var averageBitRate: Int
  public static func make(size: PixelSize, fps: Int) -> EncoderSettings }   // lowLatency iff width*height <= 1920*1200; bitrate = clamp(width*height*fps/8, 4_000_000…40_000_000)
public enum FrameSourceEvent { case frame(CVPixelBuffer, captureTime: UInt64), stopped(String) }
public protocol FrameSource: AnyObject { var displaySize: PixelSize { get async throws }
  func start(size: PixelSize, fps: Int, handler: @escaping @Sendable (FrameSourceEvent) -> Void) async throws
  func reconfigure(size: PixelSize, fps: Int) async throws
  func stop() async }
public final class ScreenFrameSource: FrameSource { public init() }   // main display, queueDepth 3, 420v, cursor shown
public final class VideoEncoder { public init(settings: EncoderSettings, output: @escaping @Sendable (EncodedFrame) -> Void) throws
  public func encode(_ buffer: CVPixelBuffer, captureTime: UInt64)
  public func requestKeyframe()         // next encoded frame is forced to be a keyframe
  public func invalidate() }
```
`VideoEncoder` çıktıyı Annex B'ye çevirir (4 baytlık başlangıç kodu); anahtar karelerin başına biçim tanımından alınan VPS, SPS ve PPS eklenir. Kare numarası 1'den başlar ve her çıktıda bir artar.

- [ ] **Adım 1: Başarısız testleri yaz.**
```swift
@Test func fitKeepsAspectAndEvenDimensions() {
    #expect(StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 2880, height: 1800)) == .init(width: 2880, height: 1620))
    #expect(StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 1001, height: 2000)) == .init(width: 1000, height: 562)) }
@Test func fitNeverUpscalesAndHasFloor() {
    #expect(StreamGeometry.fit(display: .init(width: 1920, height: 1080), into: .init(width: 5000, height: 5000)) == .init(width: 1920, height: 1080))
    #expect(StreamGeometry.fit(display: .init(width: 3840, height: 2160), into: .init(width: 10, height: 10)).width >= 320) }
@Test func rateControlModeSwitchesAt1920x1200() {
    #expect(EncoderSettings.make(size: .init(width: 1920, height: 1200), fps: 60).lowLatencyRateControl)
    #expect(!EncoderSettings.make(size: .init(width: 2880, height: 1800), fps: 60).lowLatencyRateControl) }
@Test func encoderEmitsKeyframeFirstWithParameterSetsThenDeltas() async throws   // 640x360 synthetic 420v buffers, 5 frames
    // expects: frame 1 isKeyframe, data starts with 00 00 00 01 and its first NAL type is 32 (VPS); frames 2…5 not keyframes; numbers 1…5
@Test func requestKeyframeForcesNextFrameToBeKeyframe() async throws
```
- [ ] **Adım 2:** `swift test --filter RemoteHostCoreTests` — başarısız.
- [ ] **Adım 3:** Üç dosyayı uygula. `ScreenFrameSource` için birim testi yok (ekran izni ister); Görev 11'de elle doğrulanır. Durum alanı `.complete` olmayan örnekler atlanır; `stream(_:didStopWithError:)` → `.stopped(açıklama)`.
- [ ] **Adım 4:** `swift test --filter RemoteHostCoreTests` — 5 test geçer.
- [ ] **Adım 5:** Commit: `RM-6-feat: add capture source, encoder and stream geometry`

### Task 7: Girdi aktarma

**Dosyalar:** Oluştur: `Sources/RemoteHostCore/InputSink.swift`; test: `Tests/RemoteHostCoreTests/InputSinkTests.swift`.

**Arayüzler — üretir:**
```swift
public protocol InputSink: AnyObject {
  func key(code: UInt16, down: Bool, flags: UInt32)
  func button(index: UInt8, down: Bool, at point: CGPoint, clicks: UInt8)
  func pointer(to point: CGPoint)
  func scroll(dx: Int16, dy: Int16, phase: UInt8, momentum: UInt8) }
public enum PointerMapper {   // normalized 0…65535 -> global display points, clamped inside bounds
  public static func point(x: UInt16, y: UInt16, displayBounds: CGRect) -> CGPoint }
public struct PressedKeyTracker { public init()
  public mutating func key(code: UInt16, down: Bool); public mutating func button(index: UInt8, down: Bool)
  public mutating func releaseAll() -> (keys: [UInt16], buttons: [UInt8]) }   // sorted ascending; tracker is empty afterwards
public final class CGEventInputSink: InputSink { public init() }
public final class TrackingInputSink: InputSink {     // wraps another sink and remembers what is held down
  public init(wrapping: InputSink); public func releaseAll(at point: CGPoint) }
```

- [ ] **Adım 1: Başarısız testleri yaz.** `mapsCornersAndCenter` (sınırlar `CGRect(x: 0, y: 0, width: 1920, height: 1080)`: (0,0) → (0,0); (65535,65535) → (1919,1079); (32768,32768) → yaklaşık (960,540), ±1); `mapsIntoOffsetDisplay` (başlangıcı (-1920, 0) olan ekran); `trackerReportsHeldKeysOnce` (56 ve 0 basılı, 0 bırakıldı → `releaseAll().keys == [56]`, ikinci çağrı boş); ve İnceleme odağı 1: `releaseAllSendsKeyUpForEverythingHeld` — kayıt tutan sahte bir `InputSink` sarmalanır, tuş 55 ve 8 ile düğme 0 basılır, `releaseAll(at:)` çağrılır; sahte sink 55 ve 8 için `down: false`, düğme 0 için `down: false` almıştır.
- [ ] **Adım 2:** `swift test --filter InputSinkTests` — başarısız.
- [ ] **Adım 3:** Uygula. `CGEventInputSink` olayları `.cghidEventTap` üzerinden gönderir; birim testi yok, Görev 11'de elle doğrulanır.
- [ ] **Adım 4:** `swift test --filter InputSinkTests` — 4 test geçer.
- [ ] **Adım 5:** Commit: `RM-7-feat: add input injection with held-key release`

### Task 8: Ajan oturumu ve sunucu

**Dosyalar:** Oluştur: `Sources/RemoteHostCore/HostSession.swift`, `HostServer.swift`, `KeyStore.swift`, `PowerGuard.swift`; test: `Tests/RemoteHostCoreTests/HostSessionTests.swift`.

**Arayüzler — tüketir:** Görev 2–7'nin türleri. **Üretir:**
```swift
public protocol SessionChannel: AnyObject {      // abstracts the sealed control and media connections so the session is testable
  func sendControl(_ m: ControlMessage); func sendMedia(_ sealedPacket: Data); func close() }
public final class HostSession {
  public init(shared: SharedKey, frameSource: FrameSource, inputSink: InputSink, displayBounds: CGRect,
              makeEncoder: @escaping (EncoderSettings, @escaping @Sendable (EncodedFrame) -> Void) throws -> VideoEncoder,
              channel: SessionChannel, clock: @escaping () -> UInt64, reconfigureDebounce: Duration = .milliseconds(200))
  public func receiveControl(_ plaintextMessage: Data) async    // before the handshake completes: plaintext hello; afterwards: opened message
  public func receiveMedia(_ datagram: Data) async
  public func connectionClosed() async
  public var onEnded: (@Sendable () -> Void)? }
public final class HostServer { public init(shared: SharedKey, controlPort: UInt16 = 47800, mediaPort: UInt16 = 47801)
  public func start() throws; public func stop(); public var onStateChange: (@Sendable (Bool) -> Void)? }   // true while a client is connected
public enum KeyStore { public static func loadOrCreate(service: String) throws -> SharedKey
  public static func save(_ k: SharedKey, service: String) throws; public static func load(service: String) throws -> SharedKey? }
public final class PowerGuard { public init(); public func hold(); public func release() }   // prevents idle system and display sleep
```
Oturum akışı: `hello` (sürüm eşleşmezse `bye(.protocolError)`) → `helloAck` → `clientProof` (yanlışsa `bye(.authFailed)` ve kapat) → `configure` → `StreamGeometry.fit` → kaynak ve sıkıştırıcı başlar → `streamInfo` → kareler `Packetizer` + `seal` ile `sendMedia`. `requestKeyframe` → `encoder.requestKeyframe()`. `ping` → `pong`. El sıkışma tamamlanmadan gelen diğer bütün mesajlar `bye(.protocolError)` ile kapatılır. Kapanışta: `inputSink` basılı her şeyi bırakır, kaynak ve sıkıştırıcı durur, `PowerGuard` bırakılır.

- [ ] **Adım 1: Başarısız testleri yaz** (sahte `FrameSource`, kayıt tutan `InputSink` ve `SessionChannel` ile; sıkıştırıcı gerçek, 640x360):
  - `handshakeThenConfigureStartsStreamAndSendsStreamInfo`
  - `wrongProofEndsSessionWithAuthFailedAndNeverStartsCapture`
  - `messageBeforeHandshakeIsProtocolError` (`configure` ilk mesaj olarak)
  - `versionMismatchIsProtocolError`
  - `burstOfConfiguresReconfiguresOnce` — İnceleme odağı 2: 100 ms içinde 5 farklı `configure`; 300 ms sonra sahte kaynakta `reconfigure` tam 1 kez, son boyutla çağrılmıştır.
  - `captureStoppedSendsByeAndEnds` — İnceleme odağı 3: sahte kaynak `.stopped("display asleep")` verir → kanal `bye(.captureStopped)` almış, `close()` çağrılmış, `onEnded` tetiklenmiştir.
  - `connectionClosedReleasesHeldKeysAndStopsSource` — İnceleme odağı 1.
  - `keyAndButtonMessagesReachTheSink`; `pointerDatagramReachesTheSinkMappedToDisplay`; `replayedInputDatagramIsIgnored`.
  - `secondClientIsRejectedWithBusy` — İnceleme odağı 5: `HostServer` yerel döngü adresinde başlatılır, ilk bağlantı el sıkışmayı tamamlar, ikinci bağlantı ilk mesajında `bye(.busy)` alır ve kapanır; ilk oturum `ping`'e hâlâ `pong` verir.
- [ ] **Adım 2:** `swift test --filter HostSessionTests` — başarısız.
- [ ] **Adım 3:** Dört dosyayı uygula. `HostServer`: `NWListener` TCP (noDelay) ve UDP; UDP paketleri, el sıkışması tamamlanmış oturumun açıcısıyla doğrulanabiliyorsa kabul edilir ve istemcinin UDP adresi ilk geçerli paketten öğrenilir. `KeyStore`: `kSecClassGenericPassword`, `kSecAttrAccessibleAfterFirstUnlock`.
- [ ] **Adım 4:** `swift test --filter HostSessionTests` — 11 test geçer.
- [ ] **Adım 5:** Commit: `RM-8-feat: add host session, server, key store and power guard`

### Task 9: İstemci aktarımı ve video çözme

**Dosyalar:** Oluştur: `Sources/RemoteClientCore/ClientTransport.swift`, `HEVCSampleBuilder.swift`, `LatencyMeter.swift`; test: `Tests/RemoteClientCoreTests/HEVCSampleBuilderTests.swift`, `LatencyMeterTests.swift`, `Tests/EndToEndTests/LoopbackSessionTests.swift`.

**Arayüzler — tüketir:** RemoteKit; uçtan uca testte `HostServer`. **Üretir:**
```swift
public enum ClientState: Equatable { case connecting, streaming(PixelSize), ended(String) }   // PixelSize redeclared in RemoteClientCore
public final class ClientTransport {
  public init(host: String, shared: SharedKey, controlPort: UInt16 = 47800, mediaPort: UInt16 = 47801)
  public var onState: (@Sendable (ClientState) -> Void)?
  public var onFrame: (@Sendable (EncodedFrame) -> Void)?
  public func connect(); public func disconnect()
  public func configure(width: Int, height: Int, fps: Int)
  public func send(_ m: ControlMessage); public func send(_ e: InputEvent)
  public var latency: LatencyMeter { get } }
public struct HEVCSampleBuilder { public init()
  /// Returns nil until a keyframe has supplied parameter sets. Marks every sample DisplayImmediately.
  public mutating func sampleBuffer(for frame: EncodedFrame) throws -> CMSampleBuffer? }
public struct LatencyMeter { public init()
  public mutating func pong(clientSent: UInt64, hostTime: UInt64, clientReceived: UInt64)   // keeps the offset from the lowest round trip of the last 16
  public mutating func displayed(captureTime: UInt64, clientNow: UInt64)
  public var p50Ms: Double? { get }; public var p95Ms: Double? { get } }                    // over the last 600 frames
```
`ClientTransport` bağlanınca el sıkışmayı yapar, medya UDP'sinde ilk iş boş bir `InputEvent.pointer` gönderir (ajanın adresimizi öğrenmesi için), saniyede bir `ping` yollar, birleştirici `needKeyframe` verince `requestKeyframe` gönderir. `bye` alınca `ended(neden)` durumuna geçer; nedenler kullanıcıya gösterilecek İngilizce kısa metinlere çevrilir (`busy` → "Another device is connected", `captureStopped` → "The Mac's display stopped", `authFailed` → "Wrong key").

- [ ] **Adım 1: Başarısız testleri yaz.** `builderReturnsNilBeforeFirstKeyframe`; `builderMakesDecodableSamplesFromEncoderOutput` (`EndToEndTests` içinde, çünkü iki çekirdeğe de bağlı: Görev 6'nın `VideoEncoder`'ıyla 640x360 üç kare üret; örnekler `VTDecompressionSession` ile hatasız çözülür ve 640x360'tır); `latencyUsesOffsetFromFastestRoundTrip`; `latencyPercentilesOverWindow`; ve `EndToEndTests`: `clientReceivesDecodableFramesOverLoopback` (`HostServer` sahte kare kaynağı ve kayıt tutan sink ile 127.0.0.1'de; istemci bağlanır, `configure(1280, 800, 60)`; 2 saniye içinde en az 30 kare gelir, ilki anahtar karedir, hepsi `HEVCSampleBuilder`'dan geçer), `keyPressReachesHostSink`, `wrongKeyEndsWithWrongKeyMessage`.
- [ ] **Adım 2:** `swift test --filter "RemoteClientCoreTests|EndToEndTests"` — başarısız.
- [ ] **Adım 3:** Üç dosyayı uygula.
- [ ] **Adım 4:** Aynı komut — 7 test geçer. Ardından `swift test` — bütün paket geçer.
- [ ] **Adım 5:** Commit: `RM-9-feat: add client transport, HEVC sample builder and latency meter`

### Task 10: Uygulamalar ve paketleme

**Dosyalar:** Oluştur: `Sources/RemoteClientCore/VideoDisplayView.swift`, `InputCapture.swift`, `Sources/RemoteHost/main.swift`, `Sources/RemoteClient/main.swift`, `scripts/bundle.sh`, `scripts/Host-Info.plist`, `scripts/Client-Info.plist`; test: `Tests/RemoteClientCoreTests/InputCaptureTests.swift`.

**Arayüzler — tüketir:** `ClientTransport`, `HEVCSampleBuilder`, `HostServer`, `KeyStore`, `PowerGuard`. **Üretir:**
```swift
public final class VideoDisplayView: NSView {     // layer-hosting, AVSampleBufferDisplayLayer, videoGravity .resizeAspect
  public func enqueue(_ sample: CMSampleBuffer); public func flush()
  public var drawablePixelSize: PixelSize { get }
  public var onDrawableSizeChange: ((PixelSize) -> Void)? }
public enum InputCapture {
  /// Maps a location in view points to 0…65535 across the displayed picture, or nil when it falls in the letterbox bars.
  public static func normalized(_ location: CGPoint, viewSize: CGSize, pictureSize: PixelSize) -> (x: UInt16, y: UInt16)?
  public static func controlMessage(for event: NSEvent, at n: (x: UInt16, y: UInt16)) -> ControlMessage?   // keyDown/keyUp/flagsChanged/mouse buttons
  public static func inputEvent(for event: NSEvent, at n: (x: UInt16, y: UInt16)) -> InputEvent? }         // mouse moved/dragged, scroll
```
Ajan (`RemoteHost`): `LSUIElement` menü çubuğu uygulaması. Menü: durum satırı ("Waiting" / "Connected"), "Show Key…" (anahtarın `displayString`'ini ve QR kodunu gösteren pencere), "Start at Login" (`SMAppService.mainApp`), "Quit". Açılışta Ekran Kaydı ve Erişilebilirlik izinlerini ister; eksik olan menüde uyarı satırı olarak görünür.

İstemci (`RemoteClient`): bağlantı penceresi (sunucu adı ya da adresi, anahtar alanı, Connect; ikisi de saklanır, anahtar Keychain'de). Bağlanınca tek pencerede `VideoDisplayView`. Pencere odaktayken klavye ve fare olayları mini'ye gider. Sistem kısayollarını (Cmd-Tab, Cmd-Space) yakalamak için Erişilebilirlik izniyle bir `CGEventTap` kurulur; izin yoksa bu kısayollar yerelde kalır ve pencere başlığında bunu söyleyen kısa bir not çıkar. Ctrl-Opt-Cmd-Q tuş birleşimi yakalamayı bırakır. Ctrl-Opt-Cmd-I, köşede kare hızını ve `LatencyMeter` değerlerini gösteren katmanı açıp kapar. Oturum `ended` olunca neden gösterilir ve bağlantı penceresine dönülür.

**Görünüm (20 Aralık 2026'da seçilen "yumuşak geçişli" tasarım; tuvaldeki `Soft*` ekranları).** Bu bölüm, yukarıdaki iki paragrafta İngilizce yazılmış ekran metinlerinin ve menü düzeninin yerine geçer.

- Arayüz metinleri Türkçe. Oturum bitiş nedenleri: `busy` → "Başka bir cihaz bağlı", `captureStopped` → "Mac'in ekranı durdu", `authFailed` → "Anahtar yanlış", `protocolError` → "Sürümler uyuşmuyor", bağlantı hatası → "Mac'e ulaşılamıyor".
- Ortak stil `Sources/RemoteUI/` hedefinde (SwiftUI, iki uygulama da kullanır): `Theme` (renkler: nane `#C7E5BB`, limon `#F4FBCF`, krem `#FBF3EC`, pudra `#FDDDD7`, mürekkep `#111111`, ikincil metin `#565B50`, deniz yeşili `#399E8E`, sarı etiket `#F7FA9E`), `SoftBackground` (dört renkli geçiş), `SoftCard` (yarı saydam beyaz, köşe 32), `PillButtonStyle(primary:)`, `Chip`, `StatusPill`, `CheckRow`, `TickGauge` (çentikli oval gösterge), `GaugeMath.progress(value:target:)`.
- Yazı tipi Urbanist; pakette ya da sistemde yoksa sistem yazı tipine düşer. Yazı tipi dosyası bu planda pakete eklenmez.
- İstemci ekranları: eşleştirme/bağlantı (`SoftClientWelcome` + `SoftClientConnect` tek pencerede: sunucu adı, anahtar, Bağlan), oturum (`SoftMain`: üst çubukta ad, kare/sn, gecikme, "Tam ekran", "Bağlantıyı kes"; alt çubukta boyut bilgisi ve kısayol notu; görüntü köşesiz), oturum sonu (`SoftReconnect`'in sade hali: neden + "Yeniden bağlan" + "Vazgeç"; kendiliğinden yeniden deneme 3. aşamadadır).
- Ajan ekranları: menü çubuğu paneli (`SoftHostMenu`: durum, izin satırları, "Girişte başlat", "Anahtarı göster", "Bağlantıyı kes", "Çıkış"; ajan kendi gecikme/bellek ölçümünü bu planda göstermez), anahtar penceresi (`SoftHostKey`: QR + anahtar + "Kopyala").
- Bu planın dışında kalan tuval ekranları: ayarlar, ilk kurulum sihirbazı, iPad ve iPhone.

`scripts/bundle.sh`: `swift build -c release`, iki `.app` paketini `build/` altında kurar, `Info.plist` dosyalarını yerleştirir (ajanda `LSUIElement`, `NSScreenCaptureUsageDescription`; ikisinde `NSLocalNetworkUsageDescription`), `SIGN_IDENTITY` ortam değişkenindeki kimlikle `--options runtime` kullanarak imzalar. `SIGN_IDENTITY` yoksa açıklayıcı bir hatayla durur.

- [ ] **Adım 1: Başarısız testleri yaz.** `normalizedMapsPictureCornersInsideLetterbox` (görünüm 1000x1000, resim 1920x1080: resim dikeyde ortalanır; (0, 218.75) → (0,0), (1000, 781.25) → (65535,65535)); `pointInLetterboxBarIsNil` ((500, 100) → nil); `keyEventBecomesKeyMessageWithCodeAndFlags`; `scrollEventCarriesPixelDeltasAndPhases`.
- [ ] **Adım 2:** `swift test --filter InputCaptureTests` — başarısız.
- [ ] **Adım 3:** Dosyaları uygula.
- [ ] **Adım 4:** `swift test` — bütün paket geçer. `SIGN_IDENTITY="<kimlik>" scripts/bundle.sh` — `build/RemoteHost.app` ve `build/RemoteClient.app` oluşur; `codesign --verify --strict build/*.app` çıktı vermeden biter.
- [ ] **Adım 5:** Commit: `RM-10-feat: add host and client apps and bundling script`

### Task 11: Gerçek makinelerde doğrulama ve ölçüm

**Dosyalar:** Değiştir: `docs/superpowers/specs/2026-12-19-remote-mac-design.md` (sonuç bölümü eklenir).

Bu görev kod yazmaz; kullanıcının mini'ye erişimi gerekir. Sonuçlar tasarım belgesine "2. aşama sonuçları" başlığıyla, tarihle yazılır.

- [ ] **Adım 1:** Ajanı mini'ye, istemciyi MacBook'a kur; anahtarı gir; aynı ev ağında bağlan. Görüntü geliyor, imleç ve klavye çalışıyor, Cmd-Tab mini'de uygulama değiştiriyor.
- [ ] **Adım 2:** İstemci penceresini sürükleyerek boyutlandır: görüntü yeni boyuta oturur, oturum kopmaz.
- [ ] **Adım 3:** Bir tuşu basılı tutarken istemciyi kapat: mini'de tuş basılı kalmaz.
- [ ] **Adım 4:** İkinci bir istemciyle bağlanmayı dene: "Another device is connected" görünür, ilk oturum sürer.
- [ ] **Adım 5:** Bütçeleri ölç: `top -l 5 -s 3 -stats command,cpu,mem` ile ajan, `VTEncoderXPCServ`, `WindowServer`, `replayd`; bağlı değilken ve 60 kare/sn yayın sırasında. Beklenen: fark en fazla 250 MB ve tek çekirdeğin %25'i; bağlı değilken ajan en fazla 30 MB.
- [ ] **Adım 6:** Gecikmeyi ölç (istemcideki Ctrl-Opt-Cmd-I katmanı): boşta ve mini'de bütün çekirdekleri dolduran bir derleme çalışırken, her biri en az 60 saniye. Beklenen: %95 değeri boşta en fazla 35 ms, yük altında en fazla 60 ms.
- [ ] **Adım 7:** Tasarım belgesindeki denemenin kalan maddeleri: ekranı kilitle (görüntü sürüyor mu, şifre yazılabiliyor mu), monitörü kapat (yakalama sürüyor mu). Sonuçları yaz. Ayrıca monitörün kablosunu çıkarıp yeniden bağlan: yakalama çalışıyor mu, ekran hangi çözünürlükte görünüyor, yazı ne kadar keskin.
- [ ] **Adım 8:** Tutmayan her beklenti için belgeye ne ölçüldüğünü yaz ve kullanıcıya bildir; düzeltme ayrı bir plan konusudur.
- [ ] **Adım 9:** Commit: `RM-11-docs: record phase 2 measurements`
