# Aktarma sunucusu

Mac ve bağlanan cihaz aynı ağda değilken ikisini buluşturur. İki taraf da bu sunucuya dışarı
doğru bağlanır; sunucu baytları aktarır. Oturum uçtan uca şifreli olduğu için içeriği okuyamaz.

- TCP 47810: denetim bağlantısı
- UDP 47811: görüntü, ses ve girdi paketleri

## Çalıştırma

    docker compose up -d --build

## Testler

    cd relay && python3 -m unittest test_relay
