# Furpa Merkez Terminal

Flutter tabanlı Furpa el terminali uygulaması.

## Projeyi devralırken

1. [Çalışma rehberi](PROJE_CALISMA_REHBERI.md) ile görev, ekran ve kayıt akışını bulun. [API alanları](API_SOZLESME_REFERANSI.md) ve [istemci örnekleri](UI_API_DOKUMANI.md) ile karşılaştırın.
2. [Güvenli kayıt ve yeniden deneme](TERMINAL_GUVENLI_CREATE_AKISI.md) adımlarını okuyun. Sonucu belirsiz işlemlerde mevcut istek kimliğini ve taslağı koruyun.
3. [Depo kabulü ve fark iadesi](DEPO_MAL_KABUL_BARKOD_VE_FARK_IADESI.md) ve [SKT](SKT_RAF_KONTROLU.md) senaryolarını test ortamında deneyin.
4. Yayın öncesinde [cihaz ölçümleri](TERMINAL_CIHAZ_IZLEME.md) ve [APK güncelleme rehberi](APK_GUNCELLEME_REHBERI.md) üzerinden sürüm ve boş alanı kontrol edin.

Ortak belgelerin kaynağı [API doküman haritasıdır](https://github.com/srdlzsy/MerkezAp-/blob/main/docs/README.md). API deposunda `./tools/Sync-ClientDocs.ps1` ile kopyaları kontrol edin. GitHub bağlantıları için API deposunda okuma erişimi gerekir. Geliştirme sırasında aşağıdaki sunucu adresini kullanmadan önce test hedefini doğrulayın.

## API Konfigürasyonu

Varsayilan API adresi:

`http://10.0.0.100:7508`

Uygulama bu adresi varsayilan olarak kullanir. Gerektiginde derleme aninda `dart-define` ile override edebilirsiniz:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.0.100:7508
flutter build apk --release --dart-define=API_BASE_URL=http://10.0.0.100:7508
```

Isterseniz platform bazli override da verebilirsiniz:

```bash
flutter run --dart-define=API_BASE_URL_ANDROID=http://10.0.0.100:7508
flutter run --dart-define=API_BASE_URL_DESKTOP=http://localhost:7508
```

## Android Release

Android release build artik `android/key.properties` dosyasi varsa onu kullanir. Ornek dosya:

`android/key.properties.example`

Izlenecek adimlar:

1. Kendi upload keystore dosyanizi olusturun veya mevcut keystore'unuzu kullanin.
2. `android/key.properties.example` dosyasini `android/key.properties` olarak kopyalayip gercek bilgilerle doldurun.
3. `storeFile` alanini `android/` klasorune gore verin. Ornek: `app/upload-keystore.jks`
4. Ardindan release paket alin:

```bash
flutter build appbundle --release --dart-define=API_BASE_URL=http://10.0.0.100:7508
```

`key.properties` yoksa release derlemesi durdurulur. Gecici debug imzali paketler
canli dagitim icin kullanilmaz; guncelleme mevcut kurulumla ayni release imzasini tasimalidir.

## Offline Form ve Kayit Guvenligi

- Offline Sayim ve Offline Firma Mal Kabul yarim formlari 300 ms bekleme ile cihazda otomatik saklanir. Geri donuste `Yeni` altindan `Devam Et` ile acilir; bekleyen urun, miktarlar ve ayni istek kimligi korunur.
- Yarim form ile gonderim kuyrugu ayridir. Yalniz acik `Cihaza Kaydet` islemi, dogrulanmis formu offline kuyruga alir; yarim form kendiliginden POST edilmez. Kuyruga kayit basarili olduktan sonra yarim form temizlenir.
- Ana sayfadaki `Internetsiz Islem`, kuyruk bosken ve depo dogrulamasi beklerken de yetkili kullaniciyi offline sayim veya firma mal kabule goturur. Yeni islem kisayolu yalniz ilgili gorunur menunun olusturma yetkisiyle sunulur.
- Uygulamadaki offline girisler urun/cari aramasini dogrudan cihaz katalogunda yapar; baglanti zaman asimini beklemez. Kataloglar internet varken onceden indirilmelidir. Bulunamayan urun icin katalog yenileme mesaji, cari icin bilinen kodu elle girme secenegi korunur.
- Yerel katalog sunucudaki yeni is kurallarini veya cari/urun baglamindaki anlik kararlarini garanti etmez. Gonderim sirasinda API yeniden dogrular; mevcut taslaga kaydedilmis sifir kabul karari korunur. Offline ekranda yeni siparis baglamak sunucu gerektirir.
- `Cihaza Kaydet` Mikro belgesi olusturmaz. Ilk gonderim `Sunucuya Gonder` ile yapilir; baglanti geri gelmesi tek basina yeni evrak POST etmez. Daha once gonderilmis kayitlar mevcut guvenli sonuc kontrolu kurallariyla izlenir.
- Yerel taslak degisiklikleri ayni veritabani/tablo icin siralanir. Paralel kaydetme, silme ve tamamlanma islemleri birbirinin kayitlarini ezmez.
- Offline mal kabulde API'nin `COMPANY_RECEIVING_ZERO_ACCEPTANCE_REQUIRED` karari ilk/tekrar okutmada ve taslaga donuste korunur. Fiili miktar sifir kalir; zorunlu firma iadesi kapatilamaz.
- Mal kabul cevabi ve `Completed` sonucu, gonderilen seri/sira/cari ile eslesmeden yerel snapshot silinmez. Eksik veya farkli sonuc yeniden POST edilmez; yerel kayit inceleme icin korunur.
- Kesin basarili kayit liste GET'ini beklemez. Liste arka planda yenilenir; yenileme hatasi basarili kaydi basarisiz saymaz.
- PDA dogrulamasi widget testlerinde dar ekran, klavye ve buyuk yazi senaryolarini kapsar. Fiziksel okuyucu/IME davranisi ve canli API ayrica gercek cihazda dogrulanmalidir.

## Yayin Notlari

- Android release icin internet izni ve cleartext HTTP destegi acilmistir.
- iOS tarafinda HTTP API icin App Transport Security istisnasi eklenmistir.
- Verilen API adresi ozel ag IP'sidir (`10.0.0.100`). Uygulama sadece ayni agda veya VPN uzerinden bu sunucuya erisebilir.
- Web yayini dusunuluyorsa HTTP yerine HTTPS ve uygun CORS/proxy yapisi gereklidir.
