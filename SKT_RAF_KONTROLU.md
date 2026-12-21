# Terminal SKT Raf Kontrolu

## Kullanim

1. `Stok Islemleri > SKT Raf Kontrolu` acilir.
2. Barkod veya stok kodu okutulur; SKT ve rafta gorulen miktar girilir.
3. `Baska SKT ekle` ile birden fazla tarih birlikte veya ayri kayitlarla gonderilebilir.
4. Ayni sube + urun + tarih yeniden kaydedilirse son miktar kullanilir; miktarlar toplanmaz.
5. Aktif satirin menusunden yeniden kontrol, takibi kapat veya kaydi sil (iptal) secilir.
6. Kapatma/iptal icin en az 5 karakter neden girilip onaylanir. Gecmis AuthDB'de korunur.

Liste stok kodu, urun adi veya barkod ile sunucuda aranir. Sonuclar SKT'ye gore siralidir;
listeleme hatasi kullaniciya gosterilir, bos kayit gibi gizlenmez.
Gosterilen miktar gercek stok degil son raf gozlemidir; satislardan otomatik dusum yapilmaz.

## API ve Yetki

- Liste/kayit: `/api/stok-islemleri/skt-raf-kontrolu`.
- Yeni kayit: mevcut `clientRequestId`, `warehouseNo`, `stockCode`, `barcode`, `note`, `batches` sozlesmesi.
- Kapatma/iptal: `POST /{checkId}/aksiyonlar`, `batchId`, `type`, `note`.
- Turler: `TrackingClosed` veya `RecordCancelled`; miktar gonderilmez.
- Guncelligini yitiren satir: `409 / EXPIRY_SHELF_BATCH_CHANGED`; liste yenilenmelidir.
- Terminal profilinde `page/list/create` gereklidir. Satir kapatma/iptal icin `update` gerekir.
- Webdeki rol/yetki terminal profiline otomatik tasinmaz. Yalniz APK guncellemek yetki vermez.
- Once API yayinlanir. Eski APK'larin kayit sozlesmesi degismez;
  yeni satir komutlari icin bu degisiklikleri iceren APK dagitilmalidir.
- Kaynak surum etiketi degistirilmez; cihazin gercek surumu yayin sirasinda ayrica dogrulanir.
- Ek tablo veya migration gerekmez. Ilk SKT migration'i uygulanmis olmalidir.
