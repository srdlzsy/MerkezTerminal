# APK Guncelleme Rehberi

Bu rehber Android terminal guncellemesini daha kucuk APK dosyalariyla dagitmak icindir.

## 1. Versiyon Artir

`pubspec.yaml` icindeki `version` alanini artir.

`+` isaretinden sonraki temel build numarasi her yayinda artirilmalidir.
`--split-per-abi` kullanildiginda Flutter bu temel degere ABI farki ekler.
Bu nedenle terminalde gorunen gercek Android `versionCode`, `pubspec.yaml`
icindeki temel build numarasindan farkli olabilir.

Ornek:

```yaml
version: 1.1.124+2124
```

Kontrol:

```powershell
Select-String -Path pubspec.yaml -Pattern "^version:"
```

## 2. Test Et

```powershell
flutter analyze
flutter test
```

## 3. ABI Bazli APK Uret

```powershell
flutter build apk --release --split-per-abi
```

Olusan dosyalar:

```text
build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk
build/app/outputs/flutter-apk/app-x86_64-release.apk
```

Terminal cihazlar genelde `arm64-v8a` veya `armeabi-v7a` kullanir.

## 4. Istege Bagli Universal APK Uret

ABI eslesmezse fallback olarak universal APK kullanmak icin:

```powershell
flutter build apk --release
```

Olusan dosya:

```text
build/app/outputs/flutter-apk/app-release.apk
```

## 5. APK Adlarini Degistirmeden Sunucuya Kopyala

Flutter'in standart APK adlari korunur. Sunucu klasorunu kendi ortamina gore
degistir. Ayni URL'ler kullanildigi icin kopyalama sonrasinda sunucunun eski
APK'yi onbellekten sunmadigini ve APK surumunun 1.1.124 oldugunu kontrol et.

```powershell
$ServerPath = "\\10.0.0.100\Terminal"
Copy-Item "build/app/outputs/flutter-apk/app-arm64-v8a-release.apk" "$ServerPath\app-arm64-v8a-release.apk" -Force
Copy-Item "build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk" "$ServerPath\app-armeabi-v7a-release.apk" -Force
Copy-Item "build/app/outputs/flutter-apk/app-x86_64-release.apk" "$ServerPath\app-x86_64-release.apk" -Force
Copy-Item "build/app/outputs/flutter-apk/app-release.apk" "$ServerPath\app-release.apk" -Force
```

## 6. version.json Guncelle

APK dosyalarini sunucuya kopyalayip URL'lerini kontrol ettikten sonra
`version.json` dosyasini en son yayinla. Coklu ABI dagitiminda APK'lar farkli
gercek `versionCode` degerleri tasidigi icin manifestte tek bir global
`buildNumber` yayinlama. Guncelleme karari `version` uzerinden verilir; indirilen
APK'nin gercek yapi numarasi kurulumdan once cihazdaki APK ile karsilastirilir.

Ornek yeni manifest (`version: 1.1.124+2124` icin):

```json
{
  "version": "1.1.124",
  "apk": "http://10.0.0.100:802/Terminal/app-release.apk",
  "android": {
    "universalUrl": "http://10.0.0.100:802/Terminal/app-release.apk",
    "apks": {
      "arm64-v8a": "http://10.0.0.100:802/Terminal/app-arm64-v8a-release.apk",
      "armeabi-v7a": "http://10.0.0.100:802/Terminal/app-armeabi-v7a-release.apk",
      "x86_64": "http://10.0.0.100:802/Terminal/app-x86_64-release.apk"
    }
  }
}
```

`version: 1.1.124+2124` ile uretilen APK'larda beklenen gercek kodlar:

```text
universal:   2124
armeabi-v7a: 3124
arm64-v8a:   4124
x86_64:      6124
```

Bu nedenle arm64 terminalde `4124` gorulmesi normaldir. Manifestte global
`buildNumber: 2124` verilirse arm64 cihazdaki kurulu surum ile yanlis
karsilastirma yapilip guncelleme bulunamayabilir.

Eski uygulamalar sadece `apk` alanini okur. Yeni uygulamalar cihaz ABI'sine uygun APK'yi `android.apks` icinden secer.

Yeni uygulama indirdigi APK'nin paket adini, imzasini, `version` ve gercek
Android `versionCode` degerini kurulumdan once dogrular. Yanlis/eski APK
sunulursa kurulum ekrani acilmaz ve kullaniciya Turkce hata gosterilir.

## 7. Sunucudan Kontrol Et

```powershell
Invoke-WebRequest "http://10.0.0.100:802/Terminal/version.json" | Select-Object -ExpandProperty Content
Invoke-WebRequest "http://10.0.0.100:802/Terminal/app-arm64-v8a-release.apk" -Method Head
Invoke-WebRequest "http://10.0.0.100:802/Terminal/app-armeabi-v7a-release.apk" -Method Head
```

Kontrol listesi:

- APK URL'leri `200` donuyor mu?
- `Content-Length` sifirdan buyuk mu?
- APK release anahtariyla imzalandi mi?
- `version.json` icindeki `version`, APK ile ayni mi?
- Secilen ABI APK'sinin gercek `versionCode` degeri kurulu APK'dan buyuk mu?
- `version.json`, tum APK dosyalari kopyalandiktan sonra mi yayinlandi?

## 8. Hizli Tek Komut Akisi

```powershell
flutter analyze
flutter test
flutter build apk --release --split-per-abi
flutter build apk --release
```

Sonra APK dosyalarini surumlu adlarla sunucuya kopyala. URL'leri kontrol et ve
`version.json` dosyasini en son yeni `version` ile yayinla.

## 9. Guncelleme Tekrar Gorunuyorsa

Kurulumdan sonra ayni guncelleme tekrar cikiyorsa su noktalari kontrol et:

1. Android kurulum ekraninda `Kur` secenegine basildi mi? Sadece ekranin
   acilmasi kurulumun tamamlandigi anlamina gelmez.
2. Cihazda yeterli bos alan var mi? Uygulama artik indirmeden once alan kontrolu
   yapar ve yetersizse gerekli/kullanilabilir MB bilgisini gosterir.
3. Sunucudaki APK gercekten yeni `versionCode` degerini tasiyor mu?
4. APK ayni release sertifikasiyla imzalandi mi?
5. Sabit/eski bir APK URL'si cache'ten donuyor mu? Her yayin icin yukaridaki
   surumlu dosya adlarini kullan.

## 10. Terminalde Guncelleme Akisi

- Home ekraninda kurulu `versionName` ve Android `versionCode` birlikte
  gosterilir: `Surum <versionName> (<versionCode>)`.
- `Kontrol` dugmesiyle sunucu manifesti elle yeniden kontrol edilebilir.
- Yeni surum varsa hedef surum Home ekraninda gorunur ve `Guncelle` dugmesi
  aktif olur.
- Indirme boyunca yuzde ve indirilen boyut gosterilir. APK paket adi, surumu,
  yapi numarasi ve imzasi dogrulanmadan Android kurulum ekrani acilmaz.
- Kurulum iptal edilirse Home ekraninda durum acikca belirtilir ve ayni gecerli
  APK tekrar indirilmeden kurulum yeniden acilir.
- Sonraki surum indirilirken eski APK cache dosyalari otomatik temizlenir.

## 11. Canlida Sorun Cikaran Surumden Geri Donus

Android, daha dusuk `versionCode` tasiyan APK'yi kurulu uygulamanin uzerine
normal guncelleme olarak kurmaz. Ornegin `1.1.109` kurulu cihaza `1.1.108`
APK'si dogrudan kurulamaz.

Bu kural, APK dogru oldugu halde yeni kodun sahada hata cikarmasi durumunda da
gecerlidir. Yani `1.1.109` canlida sorun cikardi diye saklanan `1.1.108` APK'si
kurulu uygulamanin uzerine normal yoldan geri kurulamaz.

Geri donus icin iki guvenli secenek vardir:

1. Guncel dalda soruna neden olan commitleri geri alip yeni bir surum ve daha
   yuksek build numarasiyla tekrar yayinlamak. Ornek: `1.1.110+2110`. Tavsiye
   edilen yontem budur; sonraki API/veri uyumlulugu ile cihazdaki taslaklar ve
   yerel veriler korunur.
2. Uygulamayi cihazdan kaldirip eski APK'yi temiz kurmak. Bu yontem uygulamanin
   cihazdaki yerel verilerini, kataloglarini ve gonderilmemis taslaklarini
   silebilir; saha cihazlarinda normal geri donus yontemi olarak kullanilmaz.

Yedek APK dosyasini saklamak yine faydalidir; ancak geri donus paketi olarak
kullanilacaksa eski kod tabanindan daha yuksek `versionCode` ile yeni APK
uretilmelidir. Debug ve release imzalari birbirinin uzerine kurulamaz.

Her yayin icin son sorunsuz kaynak commit'i veya Git etiketi saklanmalidir.
Ornek: `release/1.1.108`. Acil geri donuste tercihen sorunlu commitler guncel
dalda `git revert` ile geri alinir. Eski kaynak dogrudan kullanilacaksa mevcut
API sozlesmesi ve cihazdaki yerel veri formatiyla uyumlu oldugu kontrol edilir;
sonra surum numarasi ileri alinir ve ayni release anahtariyla yeniden derlenir.

### 1.1.108 Kaynak Siniri ve Geri Alinacak Commitler

Bu depoda `1.1.108+2108` surumunu hazirlayan son kaynak commit'i:

```text
728d572 chore(release): 1.1.108+2108 surumunu ve dokumanlari hazirla
```

`1.1.108` sonrasinda uygulama davranisini degistiren commitler eskiden yeniye
su siradadir:

```text
e4bfda0 feat(pda): create ve liste deneyimini optimize et
ef8d093 Firma mal kabul miktar sinirini dogrula
0f08c65 Firma mal kabul fiyat bilgisini netlestir
09a0db3 feat(pda): firma mal kabul akisini netlestir ve 1.1.109'u hazirla
6cddd36 Terminalde pasif ve DLS urun kontrollerini esitle
49961a7 fix(pda): en dar ekran ve buyuk yazi duzenlerini guclendir
```

`6402729` yalnizca guncelleme rehberindeki kurulu surum etiketini aciklar;
uygulama davranisini degistirmez. Birebir kaynak karsilastirmasi istenirse bu
commit de 108 tabaninda bulunmaz, ancak canli hatayi olusturan kod degisikligi
degildir.

110 icin hazirlanan fakat henuz commitlenmemis degisikliklerin commit kimligi
bu listede yer almaz. Bu degisiklikler commitlendikten sonra geri donus
yapilacaksa, olusan 110 commit'i de once geri alinmalidir.

#### Tavsiye Edilen Birebir 108 Tabanli Acil Paket

Mevcut calisma dalini geri sarmak yerine 108 commit'inden ayri dal ac:

```powershell
git switch -c hotfix/1.1.111-from-108 728d572
```

Ardindan `pubspec.yaml` surumunu eskiye dusurmeden ileri al:

```yaml
version: 1.1.117+2117
```

Bu paket 108'in uygulama kodunu tasir fakat Android tarafinda 109/110 kurulu
cihazlarin ustune kurulabilmesi icin daha yuksek surum numarasina sahip olur.
Derlemeden once guncel API sozlesmesi, yerel veritabani ve taslak uyumlulugu
mutlaka test edilmelidir.

#### Mevcut Dalda Revert Ile Geri Donus

110 degisiklikleri ayri bir commit olarak kaydedildikten sonra, once o commit'i;
ardindan asagidaki commitleri en yeniden en eskiye geri al:

```powershell
git revert --no-commit 49961a7 6cddd36 09a0db3 0f08c65 ef8d093 e4bfda0
```

Sonra cakismalari cozup surumu mevcut canli surumden ileri bir numaraya getir,
testleri calistir ve tek bir geri donus commit'i olustur. Kirli calisma agacinda
`git revert`, `git reset --hard` veya dal degistirme uygulanmaz; once mevcut
degisiklikler commitlenir ya da guvenli bir dala alinir.

Not: Sadece sorunlu bir 109 davranisini kaldirmak isteniyorsa butun bu zinciri
geri almak yerine ilgili commit secilerek revert edilmelidir. Yukaridaki tam
liste, uygulama davranisini gercekten 108 tabanina dondurmek icindir.

## 12. Kademeli Canli Yayin

Yeni APK'lari sunucuya yuklemek tek basina tum cihazlari guncellemez.
`version.json` eski surumde tutulurken yeni APK once pilot cihazlara elle
kurulabilir.

Tavsiye edilen sira:

1. Her cihaz modelinden en az bir terminal sec: Zebra, Honeywell ve telefon.
2. Yeni APK'yi bu 2-3 pilot cihaza elle kur.
3. Giris, sayim adi yazma, 13 haneli barkod okutma, miktar girme, kaleme ekleme,
   taslak, kaydetme ve uygulamayi yeniden acma akisini kontrol et.
4. Offline sayim ve offline firma mal kabulde birer taslak olusturup geri ac.
5. Pilot cihazlar temizse APK URL'lerini kontrol et ve `version.json` dosyasini
   en son yayinla.
6. Ilk 5-10 cihaz guncellendikten sonra hata kayitlarini izle; sorun yoksa tum
   cihazlara devam et.

Farkli kurulu surumler ayni anda bulunabilir. Ornegin `1.1.108`, `1.1.109`,
`1.1.110`, `1.1.111`, `1.1.112`, `1.1.113`, `1.1.114`, `1.1.115`, `1.1.116`, `1.1.117`, `1.1.118`, `1.1.119`, `1.1.120`, `1.1.121`, `1.1.122` ve `1.1.123` kullanan cihazlar, paket adi ve release imzasi ayni oldugu surece
uygun ABI paketiyle dogrudan `1.1.124` surumune guncellenebilir. Ara surumleri tek tek kurmak gerekmez.

ABI paketi kurulu cihaza daha dusuk Android versionCode tasiyan universal APK'yi
elle kurmayin. Ornegin arm64 `1.1.123 (4123)` uzerine yeni universal `2124`
kurulamaz; arm64 `1.1.124 (4124)` kullanilmalidir. Uygulama ici guncellemede
manifestin ABI adresleri bu nedenle eksiksiz olmalidir.

## 13. 1.1.124 Yayin Kontrolu

- Zebra TC20 (320x461, %130) ve Honeywell EDA51 (360x616) üzerinde kayıt özetini kontrol edin. Geri Dön ve cihazın geri tuşu verileri korumalı; okuyucunun Enter tuşu evrağı göndermemeli.
- Aynı stok ve birimde iki barkodla 12 + 1 adet okutun. Uyumlu satır 13 olmalı; farklı parti, sipariş bağlantısı veya virman yönü birleştirilmemeli. KG ile ADET ayrı gösterilmeli.
- Offline sayım ve firma mal kabulde özeti kapatınca kuyruğa belge eklenmemeli. Onaylayınca tek kayıt oluşmalı.

- Önce Furpa üzerinde API deposundaki `docs/ETIKET_BELGESI_TEKRAR_KORUMASI.sql` uygulanır. Sonra API ve terminal güncellenir.
- Etikette aynı ürünü iki kez ekleyip gönderin. Yanıt kaybı sonrası tekrar kaydetme aynı belgeyi, yeni taslak ise ayrı bir belgeyi vermelidir.
- Firma mal kabulünde aynı teslimatı farklı seriyle tekrar girerek benzerlik uyarısını kontrol edin. İptal edince yeni belge açılmamalı. Ayrı bir teslimat olduğu onaylanırsa diğer kurallar geçerli kalmalı.

- Paket: `1.1.124+2124`. Universal ve uc ABI APK'si ayni kaynak ve release imzasiyla uretilir.
- Standart APK ciktilari: `build/app/outputs/flutter-apk/`. Dosya adlari
  degistirilmez. Rehberdeki `version.json` ornegi, APK'lar sunucuya kopyalanmadan yayinlanmaz.
- Once cihazdaki taslaklar korunarak 123 uzerine guncelleme pilotta denenir.
- Depo mal kabul taslağında e-irsaliye sonradan kesildiyse Durumu Yenile ile sayım ve onaylar korunmalı. Değişmiş, kapanmış veya doğrulanamayan evrak gönderilmemeli.
- Barkod ve stok kodu farklı ürünlere karşılık gelirse satır seçimi istenmeli. Vazgeç ile miktar değişmemeli. İade satırında da ilk eşleşmede evrak miktarı önerilmeli.
- Depo mal kabulde `2500 ADET` icin `2.500` yazildiginda sayilan `2500`, fark `0` olmali. Kesirli adet onaylanmamali.
- `0,320 KG` ile `2,500 KG` sevklerinde eslesen ilk barkod evrak miktarini onermeli. Tekrar okutma manuel duzeltmeyi ezmemeli.
- Eski `2.500 ADET` taslagi yeniden onay istemeli. Supheli bekleyen istek tekrar gonderilmeden Mikro kabul ve fark iadesi incelenmeli.
- Depo mal kabulde barkodla satir eslestirme, bos miktar, satir onayi ve
  Gelmedi (0) akisi denenir; tekrar okutma miktari kendiliginden artirmamalidir.
- Normal sevkte fazla kabul engellenmeli; eksik varsa fark iadesi ozeti
  Onayla ve Gonder ile acikca onaylanmadan sunucuya istek gitmemelidir.
- Kesin dogrulama hatasi sonrasi miktar duzeltilebilmeli; timeout veya bekleyen
  fark iadesinde ise ilk miktarlar degismeden korunmalidir.
- Fark raporundaki yeniden deneme yalniz yetkili hedef depo kullanicisina
  acilmali ve sunucuda saklanan planla calismalidir; yeni miktar gonderilmez.
- Yeni fark iadesi API endpointleri ve createDifferenceReturn destegi
  terminalden once yayinlanmali, ilgili depo otomasyon ayarlari dogrulanmalidir.
- Her cihaz modelinde 13 haneli barkod, miktar duzeltme, kart ac/kapat,
  Kaydet sirasinda Geri, basari ve hata sonrasi liste/detay kontrol edilir.
- Internet kapaliyken ana sayfadan Offline Sayim ve Firma Mal Kabul acilir;
  katalogdan urun bulunur, cihaza kaydedilir ve uygulama yeniden acilarak taslak dogrulanir.
- SKT icin API'nin guncel aksiyon sozlesmesi ve terminalin `update` yetkisi kontrol edilir.
- SKT'deki ortak Giris satirinda barkod/stok arama, Urun ve kamera ile Oku;
  dar ekran, buyuk yazi ve klavye acikken pilot cihazda denenir.
- Otomatik test ve derleme, fiziksel okuyucu/IME ile canli API is kurallarinin
  pilot cihazda dogrulanmasinin yerine gecmez. Pilot temizse manifest en son yayinlanir.

