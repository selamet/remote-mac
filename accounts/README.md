# Hesap servisi

İsteğe bağlı hesaplar. Hesap bir e-posta adresi ve o adresle giriş yapmış cihazlardır. Servis
cihazları yalnızca tanıştırır: oturum açan bir anahtar tutmaz, Mac yeni bir cihazı içeri almadan
önce yine sahibine sorar. Hesabı olmayan kullanıcı kodla ve QR ile bağlanmaya devam eder.

- TCP 47820: HTTP, yalnızca aynı makinedeki TLS vekilinden erişilir
- Veri: `/data/accounts.db` (SQLite), kap yeniden kurulunca korunur

## Uçlar

| Uç | İş |
|---|---|
| `POST /v1/auth/start` `{email}` | E-postaya 6 haneli kod gönderir |
| `POST /v1/auth/verify` `{email, code, device}` | Kodu belirteçle değiştirir, cihazı hesaba ekler |
| `POST /v1/auth/signout` | Cihazı hesaptan çıkarır |
| `GET /v1/me` | E-posta ve cihaz listesi |
| `DELETE /v1/me` | Hesabı ve tüm verisini siler |
| `PUT /v1/device` `{name?, relay_id?}` | Bu cihazın adını ya da aktarma kimliğini günceller |
| `DELETE /v1/devices/<id>` | Hesaptaki başka bir cihazı çıkarır |

`start` ve `verify` dışındaki çağrılar `Authorization: Bearer <belirteç>` taşır.

## Sınırlar

- Kod 10 dakika geçerli, 5 yanlış denemede geçersiz olur, bir kez kullanılır
- Aynı e-postaya dakikada bir kod, aynı adresten saatte 20 kod
- Hesap başına 20 cihaz
- Kod ve belirteç veritabanında özet olarak durur

## Çalıştırma

    docker compose up -d --build

Ortam değişkenleri (`.env`): `RESEND_API_KEY` verilirse kodlar Resend ile gönderilir, verilmezse
günlüğe yazılır (yalnızca geliştirme için). `MAIL_FROM` gönderen adresidir.

## Test

    python3 -m unittest test_accounts
