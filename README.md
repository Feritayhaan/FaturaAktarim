# FaturaAktarim

e-Fatura / e-Arşiv **ZIP dosyalarını** otomatik açıp içindeki UBL-TR XML faturalarını **SQL Server tablosuna** yazan küçük bir Windows aracı.

ZIP'i `Gelen` klasörüne atarsınız, program gerisini halleder. Ek kurulum gerekmez (Windows'ta hazır gelen PowerShell 5.1 ile çalışır).

---

## Basit anlatım

> **Kısaca:** Fatura ZIP'ini `C:\FaturaAktarim\Gelen` klasörüne atarsın, faturalar birkaç dakika içinde kendiliğinden SQL'deki tabloya yazılır.

### Kurulum (bir kere yapılır, ~5 dakika)

1. **İndir** – [Releases](../../releases/latest) sayfasından `FaturaAktarim-vX.Y.Z.zip` dosyasını indir.
2. **Engeli kaldır** – İnen ZIP'e sağ tık → **Özellikler** → en alttaki **Engellemeyi kaldır** kutusunu işaretle → **Tamam**.
3. **Klasörü koy** – ZIP'i aç. İçinden çıkan **`FaturaAktarim`** klasörünü **`C:\`** sürücüsüne kopyala.
   Sonuç şöyle olmalı: **`C:\FaturaAktarim`**
   *(Masaüstüne ya da OneDrive'a koyma: faturalar buluta gider ve eşitleme dosyaları kilitleyebilir.)*
4. **Ayar dosyasını oluştur** – `C:\FaturaAktarim` içindeki `ayarlar.ornek.json` dosyasını kopyala, aynı yere yapıştır ve kopyanın adını **`ayarlar.json`** yap.
5. **Sunucu bilgisini yaz** – `ayarlar.json`'a sağ tık → **Birlikte aç** → **Not Defteri**. Sadece bu iki satırı değiştir, kaydet:
   ```json
   "Sunucu": "SQL sunucusunun adı veya IP'si",
   "Veritabani": "Veritabanının adı",
   ```
6. **Dene** – Bir fatura ZIP'ini `C:\FaturaAktarim\Gelen` klasörüne kopyala, **20 saniye bekle**, sonra `C:\FaturaAktarim\Calistir.bat`'a çift tıkla.
   Açılan pencerede `TAMAM ... yeni fatura: ...` yazıyorsa her şey çalışıyor.
7. **Otomatiğe al** – Başlat menüsüne **PowerShell** yaz, aç ve şu iki satırı yapıştır:
   ```powershell
   cd C:\FaturaAktarim
   powershell -ExecutionPolicy Bypass -File .\Zamanlayici_Kur.ps1
   ```
   Artık program **5 dakikada bir** `Gelen` klasörüne kendisi bakar.

### Her ay yapacağın tek şey

📥 Yeni fatura ZIP'ini **`C:\FaturaAktarim\Gelen`** klasörüne at. Bu kadar.

Aynı ZIP'i yanlışlıkla iki kez atsan da sorun olmaz; tabloda olan faturalar tekrar eklenmez.

### ZIP'le uğraşmadan: web servisinden otomatik çekme (ICE / Teknobit)

Portaldan ZIP indirmek yerine program faturaları **her gün kendisi** entegratörün web servisinden çekebilir.

1. `ayarlar.json`'u Not Defteri ile aç, `"Servis"` bölümünde şunları doldur, kaydet:
   ```json
   "Aktif": true,
   "Kullanici": "servis kullanıcı adı",
   "Sifre": "servis şifresi",
   "Yon": "OUT",
   ```
   `Yon`: giden (kestiğimiz) faturalar için `OUT`, gelen (aldığımız) faturalar için `IN`, ikisi için `IN,OUT`.
2. **Dene** – `C:\FaturaAktarim\Servisten_Cek.bat`'a çift tıkla. Pencerede `Servis: ... fatura indirildi` ve ardından `TAMAM` satırı görmelisin.
3. Bu kadar. Görev Zamanlayıcı zaten kuruluysa program her gün saat **07:00**'den sonraki ilk turda son 10 günü tarar; tabloda olan faturaları atlar, yenileri yazar.

### Neye, nereden bakarım?

| Merak ettiğin | Bakacağın yer |
|---|---|
| Faturalar aktarıldı mı? | `C:\FaturaAktarim\Log\aktarim_2026-11.md` → ✅ ile başlayan satır |
| İşi biten ZIP'ler nerede? | `C:\FaturaAktarim\Islenen` (30 gün sonra kendiliğinden silinir) |
| Aktarılamayan ZIP var mı? | `C:\FaturaAktarim\Hatali` → yanındaki `.hata.txt` sebebini yazar |

### Bir şey ters giderse

- **ZIP `Hatali` klasörüne düştüyse:** yanındaki `.hata.txt`'yi oku, sorunu düzelt, ZIP'i `Hatali`'dan tekrar `Gelen`'e taşı.
- **Hiçbir şey olmuyorsa:** `Calistir.bat`'a çift tıkla ve pencerede yazan mesajı oku.
- **"Ayar dosyası bulunamadı" diyorsa:** 4. adımı yapmamışsın; `ayarlar.json` dosyası yok.
- **"SQL bağlantısı / tablo hatası" diyorsa:** `ayarlar.json`'daki sunucu / veritabanı adı yanlış ya da bu Windows kullanıcısının SQL'e yetkisi yok.
- **"Servis Login başarısız" diyorsa:** servis kullanıcı adı / şifresi yanlış. Program yanlış şifreyle hesabı kilitlemesin diye en fazla saatte bir dener.
- **"Servise bağlanılamadı" diyorsa:** bilgisayarın internetini kontrol et. Entegratör servise sadece tanımlı IP adreslerinden izin veriyor olabilir; bu bilgisayarın dış IP'sini entegratöre bildir.

### Log nasıl görünür?

Log her ay için ayrı bir Markdown dosyasıdır (`Log\aktarim_YYYY-AA.md`). GitHub, VS Code veya herhangi bir Markdown görüntüleyicide düzgün görünür, Not Defteri'nde de okunur:

```markdown
# FaturaAktarim Logu - Kasım 2026

> ✅ aktarıldı   ℹ️ bilgi   ⚠️ uyarı   ❌ hata

## 27 Kasım 2026, Cuma

- `09:48:29` ℹ️ Islenen temizliği: 1 dosya silindi (30 günden eski)
- `09:48:29` ❌ **HATA** **bozuk.zip**: ZIP açılamadı (bozuk ya da eksik kopyalanmış olabilir): ...
- `09:48:36` ✅ **efatura_ekim.zip** → XML: 264, yeni fatura: 264 (1480 kalem), zaten tabloda: 0, fatura olmayan XML: 0
- `09:48:41` ✅ **earsiv_ekim.zip** → XML: 202, yeni fatura: 202 (1306 kalem), zaten tabloda: 0, fatura olmayan XML: 0
```

---

*Aşağısı teknik ayrıntılardır.*

## Nasıl çalışıyor?

```mermaid
flowchart LR
    A[ZIP dosyası] -->|Gelen klasörüne atılır| B[FaturaAktarim.ps1]
    S[Web servisi<br/>ICE / Teknobit] -->|günde bir kez<br/>XML'ler ZIP'lenir| B
    T[Görev Zamanlayıcı<br/>5 dakikada bir] --> B
    B --> C[ZIP açılır<br/>iç içe ZIP'ler dahil]
    C --> D[XML'ler okunur<br/>fatura olmayanlar atlanır]
    D --> E{UUID tabloda<br/>var mı?}
    E -->|var| F[Atlanır]
    E -->|yok| G[(SQL Server<br/>dbo.Faturalar)]
    G --> H[ZIP → Islenen]
    H -->|30 gün sonra| X[Otomatik silinir]
    B -.hata olursa.-> I[ZIP → Hatali<br/>+ .hata.txt]
    B -.her adım.-> L[Log]
```

1. **ZIP'i bul** – `Gelen` klasöründeki ZIP'leri alır. Son 20 saniyede değişen (kopyalanması bitmemiş) ZIP'i bir sonraki tura bırakır.
2. **Aç** – ZIP'i geçici klasöre açar. XML'ler kökte, alt klasörlerde ya da ZIP içindeki ZIP'te olabilir.
3. **Oku** – Her XML'den fatura başlığını (no, tarih, satıcı, alıcı, toplamlar, vergiler) ve kalemleri çıkarır.
4. **Tekrar kontrolü** – Tabloda aynı **UUID**'li fatura varsa atlar. Aynı ZIP iki kez atılsa da çift kayıt olmaz.
5. **Yaz** – Yeni kalemleri tek seferde (SqlBulkCopy) ve **tek işlem (transaction)** olarak yazar: ya hepsi yazılır ya hiçbiri.
6. **Taşı** – Başarılı ZIP `Islenen`'e, hatalı ZIP `Hatali`'ya gider; dosya adının başına işlenme zamanı eklenir (`20261127_094208_efatura.zip`). Hatanın sebebi yanındaki `.hata.txt`'de ve log'da yazar.
7. **Temizle** – Her çalışmada `Islenen`'deki **30 günden eski** ZIP'ler silinir (bkz. [Saklama süreleri](#saklama-süreleri)).

### Web servisi ayrıntıları

- Servis: `integration.asmx` (SOAP 1.1, namespace `http://tempuri.org/`). Akış `Login` → `GetInvoice` → `Logout`.
- Günde bir kez, `Servis.Saat`'ten sonraki ilk turda çalışır. Son başarılı çekim `Log\servis_durum.txt`'de tutulur. Hemen çekmek için `Servisten_Cek.bat` (ya da `FaturaAktarim.ps1 -ServisSimdi`).
- Her çekimde son `GeriGun` (varsayılan 10) gün **gün gün** taranır. Bilgisayar günlerce kapalı kaldıysa son başarılı çekimden itibaren taranır (en fazla 92 gün geriye).
- Okunmuş / işlenmiş faturalar da istenir (`READ_INCLUDED`, `PROCESSED_INCLUDED` = `true`): portaldan ya da başka bir programdan "okundu" yapılan fatura da tabloya gelir. Tekrarı UUID kontrolü engeller.
- Bir aralıkta `Limit` kadar fatura dönerse (eksik gelmiş olabilir) aralık ikiye bölünüp yeniden sorulur.
- Gelen `CONTENT` (base64) XML olarak yazılır; ZIP'lenmiş gelirse ZIP olarak bırakılır ve normal açma adımı açar.
- İndirilenler `servis_YYYYMMDD_HHMMSS.zip` olarak `Gelen`'e konur ve aynı turda işlenir. `Klasor` kolonu: `servis_giden` / `servis_gelen`.
- Başarısız denemeden sonra 1 saat beklenir (yanlış şifreyle hesap kilitlenmesin).
- `-Deneme` ile birlikte: servisten çeker, sayar, SQL'e yazmaz, ZIP'i siler, `servis_durum.txt`'yi değiştirmez.

| Ayar (`Servis` altında) | Varsayılan | Açıklama |
|---|---|---|
| `Aktif` | `false` | `true` → servisten çekme açık |
| `Adres` | `https://integration.iceteknoloji.com.tr/integration.asmx` | Servis adresi |
| `Kullanici` / `Sifre` | – | Entegratörün verdiği servis kullanıcısı (portal kullanıcısından farklı olabilir) |
| `Yon` | boş | `OUT` giden, `IN` gelen, `IN,OUT` ikisi. Boşsa servisin varsayılanı |
| `Saat` | `07:00` | Bu saatten önce çekmez |
| `GeriGun` | `10` | Her gün kaç gün geriye taranacağı |
| `Limit` | `500` | Tek istekte en fazla fatura |
| `EArsiv` | `false` | `true` → giden **e-Arşiv** faturaları da çekilir (liste `Get_Document_List`, içerik `GetInvoice_XML_List` / `GetDocumnetData`). `Klasor` kolonu: `servis_earsiv` |
| `EkHesaplar` | boş | Başka şirketlerin (VKN) servis hesapları: `[ { "Ad": "Vision", "Kullanici": "...", "Sifre": "..." } ]`. Yazılmayan ayarlar (`Yon`, `EArsiv`, `GeriGun`...) ana bölümden alınır; kullanıcı/şifre alınmaz. `"Aktif": false` ile geçici kapatılır |

> **Doğrulama durumu:** `Login` / `GetInvoice` istekleri ICE'nin *e-Fatura Web Servis Dokümanı*'ndaki (bölüm 1.1 ve 4.1) örnek isteklerle birebir uyumludur (`DIRECTION` = `IN`/`OUT`, `LIMITSpecified` gibi `...Specified` bayrakları, `HEADER_ONLY` = `H`). Doküman `GetInvoice` **yanıtının** yapısını (`INVOICE` / `UUID` / `CONTENT`) göstermiyor; bu kısım hâlâ gerçek servise karşı denenmedi. e-Arşiv faturalarının `GetInvoice` ile gelip gelmediği de belli değil (dokümanda e-Arşiv için `Get_EDocument_Archive` ve `GetInvoice_List` + `FaturaTuru=EArsivGiden` var). Canlı adres `integration.iceteknoloji.com.tr`, test adresi `integrationtest.iceteknoloji.com.tr`.

## Klasör yapısı

```
FaturaAktarim/
├── FaturaAktarim.ps1      # Programın kendisi
├── Calistir.bat           # Elle çalıştırmak için (çift tık)
├── Servisten_Cek.bat      # Web servisinden hemen çekmek için (çift tık)
├── Zamanlayici_Kur.ps1    # Otomatik çalışma (Görev Zamanlayıcı) kurulumu
├── ayarlar.ornek.json     # Ayar şablonu → ayarlar.json olarak kopyalanır
├── ayarlar.json           # Sizin sunucu / veritabanı bilgileriniz (git'e girmez)
├── BENIOKU.txt            # Ayrıntılı kullanım notları
│
│   Çalışma klasörleri: pakette boş gelir, içerikleri git'e girmez
├── Gelen/                 # ZIP'leri buraya atın
├── Islenen/               # Başarıyla aktarılan ZIP'ler  → 30 gün sonra silinir
├── Hatali/                # Aktarılamayan ZIP'ler + .hata.txt  → varsayılan: silinmez
├── Log/                   # aktarim_YYYY-AA.md (Markdown log, ay başına bir dosya), servis_durum.txt
└── Gecici/                # Açma sırasında kullanılan geçici klasör (kendini temizler)
```

## Saklama süreleri

İşi biten ZIP'ler sonsuza kadar birikmesin diye program her çalışmada eski dosyaları temizler. Süreler `ayarlar.json`'dan ayarlanır (gün; `0` = hiç silme):

| Ayar | Varsayılan | Ne yapar |
|---|---|---|
| `IslenenSaklamaGun` | `30` | `Islenen`'deki ZIP'ler aktarıldıktan 30 gün sonra silinir. Veriler SQL tablosunda kalır. |
| `HataliSaklamaGun` | `0` | `Hatali`'daki ZIP'ler incelenmesi gerektiği için varsayılan olarak **silinmez**. |

- Süre, dosyanın adındaki **işlenme zamanından** hesaplanır (kopyalanma tarihinden değil).
- Sadece programın kendi taşıdığı dosyalar (adı `yyyyMMdd_HHmmss_` ile başlayanlar) silinir; klasöre elle koyduğunuz dosyalara dokunulmaz.
- `-Deneme` modunda hiçbir şey silinmez; neyin silineceği log'a yazılır.
- Yarıda kalmış çalışmalardan `Gecici`'de kalan klasörler 1 gün sonra temizlenir.
- Ayar dosyanızda bu anahtarlar yoksa varsayılanlar kullanılır.

## Tablo yapısı

Tek tablo, **her satır = 1 fatura kalemi**. Fatura başlık alanları (`Fat...` ile başlayanlar, satıcı, alıcı vb.) o faturanın her kaleminde tekrar eder.

| Grup | Kolonlar |
|---|---|
| Fatura | Klasor, DosyaAdi, FaturaNo, UUID, Profil, FaturaTipi, Tarih, Saat, ParaBirimi, SatirSayisi, SiparisNo, SiparisTarihi, IcBelgeNo, SaseNo, MotorNo, PlakaNo, AracKm, IadeFaturaNo, IadeFaturaTarihi, IstisnaKodu, IstisnaAciklama, Notlar, EkBilgiler |
| Satıcı | SaticiVKN, SaticiUnvan, SaticiAdres, SaticiIlce, SaticiIl, SaticiVergiDairesi, SaticiTel, SaticiEposta |
| Alıcı | AliciKimlikTipi, AliciVKN, AliciUnvan, AliciAdres, AliciIlce, AliciIl, AliciVergiDairesi, AliciTel, AliciEposta |
| Fatura toplamları | FatMalHizmetToplam, FatIskontoToplam, FatVergiHaricTutar, FatVergiDahilTutar, FatOdenecekTutar, FatKDV, FatOTV, FatTevkifat, FatTevkifatOran, FatTevkifatKodu |
| Kalem | SatirNo, UrunKodu, UrunAdi, Miktar, Birim, BirimFiyat, SatirTutar, SatirIskontoOran, SatirIskonto, SatirKDVOran, SatirKDV, SatirOTVOran, SatirOTV |

- Program tablonun kolonlarını kendisi okur: kolon sırası önemli değil, `Id IDENTITY` gibi ek kolonlar olabilir, tarih kolonu `DATE` / `DATETIME` / `NVARCHAR` olabilir.
- Tabloda olmayan kolonlar atlanır ve log'a uyarı yazılır. **`UUID` kolonu şarttır.**
- Fatura bazında toplam alırken `FaturaNo`'ya göre gruplayıp başlık alanlarında `MAX` kullanın:

```sql
SELECT FaturaNo, MAX(Tarih) Tarih, MAX(AliciUnvan) Alici, MAX(FatOdenecekTutar) Odenecek, COUNT(*) KalemSayisi
FROM dbo.Faturalar
GROUP BY FaturaNo;
```

### Bilinen kaynak veri özellikleri

- **Tevkifat:** Bazı sistemler `WithholdingTaxTotal/TaxAmount` alanına satıcıda kalan KDV'yi yazıyor; program tevkif edilen tutarı alt kırılımdan alır (`vergi dahil − tevkifat = ödenecek`).
- **ÖTV:** Vergiler adına göre değil GİB vergi koduna göre toplanır (`0015` KDV, `9077` ÖTV), böylece "ÖTV 2.LİSTE" gibi adlar da yakalanır. Araç faturalarında kalem tutarı ÖTV dahildir.
- **Saat:** `08:05:51.0000000+03:00` gibi değerler `08:05:51`'e indirilir.
- **Sayılar** bilgisayarın Türkçe ayarlarından bağımsız (nokta ondalık) okunur.

## İndirme

Hazır paket **[Releases](../../releases/latest)** sayfasında: `FaturaAktarim-vX.Y.Z.zip` dosyasını indirip açın.
Paketin içinde ayar dosyası (`ayarlar.json`) yoktur; şablondan oluşturulur (aşağıya bakın).

> İndirdiğiniz ZIP'i açmadan önce sağ tık → **Özellikler** → altta **Engellemeyi kaldır** işaretleyin. Windows internetten inen dosyaları işaretler; bu adım olası güvenlik uyarılarını önler.

## Kurulum

1. Paketi (veya klasörü) kalıcı bir yere açın (örn. `C:\FaturaAktarim`).
2. `ayarlar.ornek.json` dosyasını **`ayarlar.json`** adıyla kopyalayıp doldurun:

   | Alan | Açıklama |
   |---|---|
   | `Sunucu` | SQL Server adresi |
   | `Veritabani` | Veritabanı adı |
   | `Tablo` | Tablo adı (örn. `dbo.Faturalar`) |
   | `WindowsKimlik` | `true` → programı çalıştıran Windows kullanıcısıyla bağlanır (önerilen). `false` → `SqlKullanici` / `SqlSifre` ile SQL kullanıcısı olarak bağlanır |
   | `SqlKullanici` / `SqlSifre` | Sadece `WindowsKimlik: false` ise. Eski ayar adları `Kullanici` / `Sifre` de çalışır. **Servis kullanıcısıyla karıştırmayın**; o `Servis` bölümünün içindedir |
   | `AnaKlasor` | Boşsa programın yanındaki `Gelen`/`Islenen`/... klasörleri kullanılır |
   | `IslenenSaklamaGun` | İşlenen ZIP'lerin kaç gün saklanacağı (varsayılan `30`, `0` = silme) |
   | `HataliSaklamaGun` | Hatalı ZIP'lerin kaç gün saklanacağı (varsayılan `0` = silme) |
   | `Servis` | Web servisinden otomatik çekme (bkz. [Web servisi ayrıntıları](#web-servisi-ayrıntıları)) |

3. Deneme (SQL'e yazmadan sadece sayar): `Gelen`'e bir ZIP atın, 20 sn bekleyin:
   ```powershell
   .\Calistir.bat -Deneme
   ```
4. Kontrollü ilk aktarım (isteğe bağlı): `.\Calistir.bat -Adet 1` → sadece 1 fatura yazılır, ZIP `Gelen`'de kalır. Tabloda kontrol edin.
5. Gerçek aktarım: `Calistir.bat`'a çift tıklayın (kalanlar yazılır, zaten yazılan atlanır).
6. Otomatik çalışma (5 dakikada bir):
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Zamanlayici_Kur.ps1
   ```
   Oturum kapalıyken de çalışsın: `-OturumKapaliykenDe` · Süre: `-Dakika 10` · Kaldırmak: `-Kaldir`

## Güvenlik notları

- `ayarlar.json` ve `Gelen` / `Islenen` / `Hatali` / `Log` klasörleri **`.gitignore`'da**: sunucu bilgileri ve fatura verileri (kişi adları, TCKN'ler) repoya girmez.
- SQL kullanıcısı kullanacaksanız sadece bu tabloya yazma yetkisi olan ayrı bir kullanıcı açın; şifre `ayarlar.json`'da açık durur.
- Servis şifresi de `ayarlar.json`'da açık durur. Mümkünse entegratörden sadece fatura okuma yetkisi olan ayrı bir servis kullanıcısı isteyin ve dosyanın NTFS izinlerini görevi çalıştıran kullanıcıyla sınırlayın.
- XML'ler dış kaynak çözümlemesi kapalı (`XmlResolver = null`) okunur.

## Sürümler

| Sürüm | Değişiklik |
|---|---|
| v1.4.2 | İptal edilmiş e-Arşiv faturaları tabloya yazılmaz; atlananlar loga yazılır (tabloya yazıldıktan sonra iptal edilen fatura tablodan silinmez) |
| v1.4.1 | e-Arşiv listesi `Get_Document_List` ile alınır (`Get_EDocument_Archive` güncel e-Arşiv belgelerini döndürmüyordu); belge durumları loga yazılır |
| v1.4.0 | ZIP'siz tam aktarım için: giden e-Arşiv faturaları servisten (`Servis.EArsiv`); birden fazla şirket için ek servis hesapları (`Servis.EkHesaplar`). Bir hesap başarısız olursa diğerleri çekilir, gün başarılı sayılmaz |
| v1.3.3 | Test için `-Adet N`: her ZIP'ten sadece N yeni fatura yazılır, ZIP `Gelen`'de kalır; `-Adet` olmadan çalıştırınca kalanlar yazılır (`Servisten_Cek.bat -Adet 1`, `Calistir.bat -Adet 1`) |
| v1.3.2 | SQL girişi: Windows kimliği ya da SQL kullanıcısı (`SqlKullanici` / `SqlSifre`; eski `Kullanici` / `Sifre` de okunur); boş sunucu/veritabanı ve eksik SQL şifresi için anlaşılır hata, bağlantı hatasında hangi kullanıcıyla denendiği yazılır. Program her klasörden çalışır: `ayarlar.json` programın yanında yoksa sırayla `C:\FaturaAktarim`, `%ProgramData%\FaturaAktarim`, `%APPDATA%\FaturaAktarim` ve komutun çalıştırıldığı klasörde aranır (Gelen/Log klasörleri `ayarlar.json`'ın bulunduğu yere açılır). `GetInvoice` içerik döndürmezse XML `GetInvoice_XML_List` ile çekilir; hiç içerik gelmezse gün başarılı sayılmaz |
| v1.3.1 | `GetInvoice` isteği ICE dokümanına uyduruldu: `...Specified` bayrakları eklendi (yoksa servis tarih/limit filtresini yok sayabilir), `HEADER_ONLY` = `H`; varsayılan adres `integration.iceteknoloji.com.tr` |
| v1.3.0 | Faturaları ICE / Teknobit web servisinden (`integration.asmx`) günde bir kez otomatik çekme (`Servis` ayarları, `Servisten_Cek.bat`, `-ServisSimdi`) |
| [v1.2.0](../../releases/tag/v1.2.0) | Log Markdown oldu (`Log\aktarim_YYYY-AA.md`: gün başlıkları, ✅ ℹ️ ⚠️ ❌ simgeleri); mesajlar Türkçe karakterli; bozuk ZIP için anlaşılır hata; README'ye adım adım "Basit anlatım" |
| [v1.1.0](../../releases/tag/v1.1.0) | Çalışma klasörleri pakette hazır gelir. İşlenen ZIP'ler 30 gün sonra otomatik silinir (`IslenenSaklamaGun`); hatalı ZIP'ler için isteğe bağlı süre (`HataliSaklamaGun`); yarım kalan geçici klasörlerin temizliği |
| [v1.0.0](../../releases/tag/v1.0.0) | İlk sürüm: ZIP → SQL aktarımı, UUID ile tekrar kontrolü, tek işlem (transaction), deneme modu, Görev Zamanlayıcı kurulumu |

## Gereksinimler

- Windows 10/11 veya Windows Server, PowerShell 5.1 (Windows ile gelir)
- SQL Server 2012 ve üzeri (SQL Server 2019 ve 2025 ile test edildi)
