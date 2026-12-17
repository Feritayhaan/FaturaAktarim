#requires -Version 5.1
<#
  FaturaAktarim.ps1
  "Gelen" klasorune atilan ZIP dosyalarini acar, icindeki UBL-TR e-Fatura / e-Arsiv XML'lerini okur
  ve SQL Server'daki tabloya yazar (her satir = 1 fatura kalemi, baslik alanlari her kalemde tekrar eder).

  - Tabloda ayni UUID'li fatura varsa tekrar eklenmez (ayni ZIP iki kez atilsa da cift kayit olmaz).
  - Her ZIP tek islemdir (transaction): ya tamami yazilir ya hic yazilmaz.
  - Basarili ZIP -> Islenen, hatali ZIP -> Hatali klasorune tasinir. Ayrinti -> Log klasoru.
  - Islenen klasorundeki ZIP'ler IslenenSaklamaGun (varsayilan 30) gun sonra otomatik silinir.
    Hatali klasoru HataliSaklamaGun ile (varsayilan 0 = hic silinmez).

  - Ayarlarda "Servis" aciksa faturalari gunde bir kez ICE / Teknobit web servisinden (integration.asmx) de ceker:
    indirilen XML'ler bir ZIP'e konur ve yukaridaki ZIP akisiyla ayni sekilde islenir.

  Kullanim:
    powershell -ExecutionPolicy Bypass -File FaturaAktarim.ps1                (normal calisma)
    powershell -ExecutionPolicy Bypass -File FaturaAktarim.ps1 -Deneme        (sadece oku/say, SQL'e yazma, ZIP'i tasima)
    powershell -ExecutionPolicy Bypass -File FaturaAktarim.ps1 -ServisSimdi   (servisten saati beklemeden hemen cek)
    powershell -ExecutionPolicy Bypass -File FaturaAktarim.ps1 -Adet 1        (test: her ZIP'ten sadece 1 yeni fatura yaz,
                                                                               ZIP Gelen'de kalir; kalanlar sonraki normal
                                                                               calismada yazilir)
#>
param(
    [string]$AyarDosyasi = '',
    [switch]$Deneme,
    [switch]$ServisSimdi,
    [int]$Adet = 0
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
Add-Type -AssemblyName System.Data
$INV = [Globalization.CultureInfo]::InvariantCulture
$NS_CBC = 'urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2'
$NS_CAC = 'urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2'
$KDV = '0015'; $OTV = '9077'                                   # GIB vergi kodlari
$SASI = [string][char]0x015E + 'AS' + [string][char]0x0130   # "SASI" (Turkce S-cedilla ve noktali I ile)

# Tablo kolonlari: ad ve tur (s=metin, d=tarih, t=saat, n=ondalik, i=tamsayi)
$KOLONLAR = @(
  'Klasor:s','DosyaAdi:s','FaturaNo:s','UUID:s','Profil:s','FaturaTipi:s','Tarih:d','Saat:t','ParaBirimi:s',
  'SatirSayisi:i','SiparisNo:s','SiparisTarihi:d','IcBelgeNo:s','SaseNo:s','MotorNo:s','PlakaNo:s','AracKm:s',
  'IadeFaturaNo:s','IadeFaturaTarihi:d','IstisnaKodu:s','IstisnaAciklama:s','Notlar:s','EkBilgiler:s',
  'SaticiVKN:s','SaticiUnvan:s','SaticiAdres:s','SaticiIlce:s','SaticiIl:s','SaticiVergiDairesi:s','SaticiTel:s','SaticiEposta:s',
  'AliciKimlikTipi:s','AliciVKN:s','AliciUnvan:s','AliciAdres:s','AliciIlce:s','AliciIl:s','AliciVergiDairesi:s','AliciTel:s','AliciEposta:s',
  'FatMalHizmetToplam:n','FatIskontoToplam:n','FatVergiHaricTutar:n','FatVergiDahilTutar:n','FatOdenecekTutar:n',
  'FatKDV:n','FatOTV:n','FatTevkifat:n','FatTevkifatOran:n','FatTevkifatKodu:s',
  'SatirNo:i','UrunKodu:s','UrunAdi:s','Miktar:n','Birim:s','BirimFiyat:n','SatirTutar:n','SatirIskontoOran:n','SatirIskonto:n',
  'SatirKDVOran:n','SatirKDV:n','SatirOTVOran:n','SatirOTV:n'
) | ForEach-Object { $p = $_.Split(':'); [pscustomobject]@{ Ad = $p[0]; Tur = $p[1] } }

# ---------------------------------------------------------------- ayarlar ve klasorler
# Program herhangi bir klasorden calistirilabilir. ayarlar.json su sirayla aranir (-AyarDosyasi verilmediyse):
#   1) programin yanindaki  2) C:\FaturaAktarim  3) %ProgramData%\FaturaAktarim  4) %APPDATA%\FaturaAktarim  5) komutun calistirildigi klasor
if (-not $AyarDosyasi) {
    $adaylar = @(
        (Join-Path $PSScriptRoot 'ayarlar.json'),
        'C:\FaturaAktarim\ayarlar.json',
        (Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'FaturaAktarim\ayarlar.json'),
        (Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'FaturaAktarim\ayarlar.json'),
        (Join-Path (Get-Location).Path 'ayarlar.json')
    )
    $AyarDosyasi = @($adaylar | Where-Object { Test-Path -LiteralPath $_ })[0]
    if (-not $AyarDosyasi) {
        $nl = [Environment]::NewLine
        throw ("Ayar dosyası (ayarlar.json) bulunamadı. Şu yerlere bakıldı:" + $nl + "  " + ($adaylar -join ($nl + "  ")) + $nl +
               "ayarlar.ornek.json dosyasını bu yerlerden birine ayarlar.json adıyla kopyalayıp doldurun.")
    }
}
if (-not (Test-Path -LiteralPath $AyarDosyasi)) {
    throw "Ayar dosyası bulunamadı: $AyarDosyasi - ayarlar.ornek.json dosyasını ayarlar.json adıyla kopyalayıp sunucu/veritabanı bilgilerini doldurun."
}
$AyarDosyasi = (Resolve-Path -LiteralPath $AyarDosyasi).Path
$ayar = Get-Content -LiteralPath $AyarDosyasi -Raw -Encoding UTF8 | ConvertFrom-Json
# Calisma klasorleri (Gelen, Log...): AnaKlasor ayarliysa orasi, degilse ayarlar.json'in bulundugu klasor
$ana = if ($ayar.AnaKlasor) { $ayar.AnaKlasor } else { Split-Path -Parent $AyarDosyasi }
$dir = @{}
foreach ($k in 'Gelen', 'Islenen', 'Hatali', 'Log', 'Gecici') {
    $dir[$k] = Join-Path $ana $k
    New-Item -ItemType Directory -Force -Path $dir[$k] | Out-Null
}
$tablo = [string]$ayar.Tablo
if ($tablo -notmatch '^[\w\.\[\] ]+$') { throw "Tablo adı geçersiz: $tablo" }

# Saklama sureleri (gun). 0 = hic silme. Ayar dosyasinda yoksa varsayilan kullanilir.
function Get-Ayar([string]$Ad, $Varsayilan) {
    if (($ayar.PSObject.Properties.Name -contains $Ad) -and ("$($ayar.$Ad)" -ne '')) { return $ayar.$Ad }
    return $Varsayilan
}
$islenenGun = [int](Get-Ayar 'IslenenSaklamaGun' 30)   # basariyla aktarilan ZIP'ler 30 gun sonra silinir
$hataliGun  = [int](Get-Ayar 'HataliSaklamaGun' 0)     # hatali ZIP'ler incelenmeli; varsayilan: silinmez

# ---------------------------------------------------------------- log (Markdown)
# Log\aktarim_YYYY-AA.md : ay basina bir dosya, gun basina "## " basligi, her olay bir madde:
#   - `09:42:08` (simge) **earsiv.zip** -> XML: 202, yeni fatura: 202 ...
# Simgeler kod noktasi olarak yazili. Bu dosya UTF-8 (BOM'lu) kaydedilmeli; yoksa PowerShell 5.1 Turkce harfleri bozar.
$TR = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
$IKON = @{
    TAMAM = [char]::ConvertFromUtf32(0x2705)                       # yesil tik
    BILGI = [char]::ConvertFromUtf32(0x2139) + [char]0xFE0F        # bilgi
    UYARI = [char]::ConvertFromUtf32(0x26A0) + [char]0xFE0F        # uyari ucgeni
    HATA  = [char]::ConvertFromUtf32(0x274C)                       # kirmizi carpi
}
$OK = [char]::ConvertFromUtf32(0x2192)                             # sag ok
$UTF8 = New-Object System.Text.UTF8Encoding($false)
$script:logGunu = $null

function Write-Log([string]$Mesaj, [string]$Seviye = 'BILGI') {
    $simdi = Get-Date
    Write-Host ('{0} [{1}] {2}' -f $simdi.ToString('yyyy-MM-dd HH:mm:ss'), $Seviye, $Mesaj)

    $dosya = Join-Path $dir.Log ('aktarim_{0}.md' -f $simdi.ToString('yyyy-MM'))
    $md = New-Object System.Text.StringBuilder
    if (-not (Test-Path -LiteralPath $dosya)) {
        [void]$md.AppendLine('# FaturaAktarim Logu - ' + $TR.TextInfo.ToTitleCase($simdi.ToString('MMMM yyyy', $TR)))
        [void]$md.AppendLine()
        [void]$md.AppendLine(('> {0} aktarıldı &nbsp; {1} bilgi &nbsp; {2} uyarı &nbsp; {3} hata' -f $IKON.TAMAM, $IKON.BILGI, $IKON.UYARI, $IKON.HATA))
    }
    $baslik = '## ' + $simdi.ToString('d MMMM yyyy, dddd', $TR)
    if ($script:logGunu -ne $baslik) {
        $varMi = (Test-Path -LiteralPath $dosya) -and (Select-String -LiteralPath $dosya -SimpleMatch -Pattern $baslik -Quiet)
        if (-not $varMi) { [void]$md.AppendLine(); [void]$md.AppendLine($baslik); [void]$md.AppendLine() }
        $script:logGunu = $baslik
    }

    $metin = ($Mesaj -replace '\s*\r?\n\s*', ' ').Trim()
    $tur = $Seviye
    if ($Seviye -eq 'BILGI' -and $metin.StartsWith('TAMAM ')) {
        # "TAMAM dosya.zip -> ozet"  ==>  "**dosya.zip** -> ozet"
        $tur = 'TAMAM'; $metin = $metin.Substring(6)
        $i = $metin.IndexOf(' -> ')
        if ($i -gt 0) { $metin = '**' + $metin.Substring(0, $i) + '** ' + $OK + ' ' + $metin.Substring($i + 4) }
    } elseif ($metin.StartsWith('[DENEME] ')) {
        # "[DENEME] dosya.zip -> ozet"  ==>  "*Deneme:* **dosya.zip** -> ozet"
        $metin = $metin.Substring(9)
        $i = $metin.IndexOf(' -> ')
        if ($i -gt 0) { $metin = '**' + $metin.Substring(0, $i) + '** ' + $OK + ' ' + $metin.Substring($i + 4) }
        $metin = '*Deneme:* ' + $metin
    } elseif ($Seviye -eq 'HATA' -and $metin.StartsWith('HATA ')) {
        # "HATA dosya.zip: sebep"  ==>  "**HATA** **dosya.zip**: sebep"
        $metin = $metin.Substring(5)
        $i = $metin.IndexOf(': ')
        if ($i -gt 0) { $metin = '**' + $metin.Substring(0, $i) + '**' + $metin.Substring($i) }
    }
    if (-not $IKON.ContainsKey($tur)) { $tur = 'BILGI' }
    $etiket = if ($Seviye -eq 'HATA' -or $Seviye -eq 'UYARI') { " **$Seviye**" } else { '' }
    [void]$md.AppendLine(('- `{0}` {1}{2} {3}' -f $simdi.ToString('HH:mm:ss'), $IKON[$tur], $etiket, $metin))
    [IO.File]::AppendAllText($dosya, $md.ToString(), $UTF8)
}

# ---------------------------------------------------------------- XML okuma yardimcilari
function Get-Txt($Node, [string]$XPath) {
    if ($null -eq $Node) { return $null }
    $x = $Node.SelectSingleNode($XPath, $script:ns)
    if ($null -eq $x) { return $null }
    $v = $x.InnerText.Trim()
    if ($v.Length -eq 0) { return $null }
    return $v
}

function Get-Num([string]$Metin) {
    if ([string]::IsNullOrWhiteSpace($Metin)) { return $null }
    $d = [decimal]0
    if ([decimal]::TryParse($Metin.Trim(), [Globalization.NumberStyles]::Float, $INV, [ref]$d)) { return $d }
    return $null
}

function Get-Party($Party) {
    $r = @{ tip = $null; vkn = $null; unvan = $null; adres = $null; ilce = $null; il = $null; vd = $null; tel = $null; mail = $null }
    if ($null -eq $Party) { return $r }
    $ids = @{}
    foreach ($i in $Party.SelectNodes('cac:PartyIdentification/cbc:ID', $script:ns)) {
        $sch = $i.GetAttribute('schemeID')
        if (-not $ids.ContainsKey($sch)) { $ids[$sch] = $i.InnerText.Trim() }
    }
    if ($ids.ContainsKey('VKN')) { $r.tip = 'VKN' } elseif ($ids.ContainsKey('TCKN')) { $r.tip = 'TCKN' }
    if ($r.tip) { $r.vkn = $ids[$r.tip] }
    $ad = Get-Txt $Party 'cac:PartyName/cbc:Name'
    if (-not $ad) {
        $parca = @((Get-Txt $Party 'cac:Person/cbc:FirstName'), (Get-Txt $Party 'cac:Person/cbc:FamilyName')) | Where-Object { $_ }
        if ($parca) { $ad = $parca -join ' ' }
    }
    $r.unvan = $ad
    $r.adres = Get-Txt $Party 'cac:PostalAddress/cbc:StreetName'
    $r.ilce  = Get-Txt $Party 'cac:PostalAddress/cbc:CitySubdivisionName'
    $r.il    = Get-Txt $Party 'cac:PostalAddress/cbc:CityName'
    $r.vd    = Get-Txt $Party 'cac:PartyTaxScheme/cac:TaxScheme/cbc:Name'
    $r.tel   = Get-Txt $Party 'cac:Contact/cbc:Telephone'
    $r.mail  = Get-Txt $Party 'cac:Contact/cbc:ElectronicMail'
    return $r
}

# vergi kodu -> @{Amt=toplam tutar; Pct=en yuksek oran}, ayrica istisna kod/aciklama listesi
function Get-Taxes($TaxTotal) {
    $v = @{}; $ist = New-Object System.Collections.ArrayList
    if ($null -ne $TaxTotal) {
        foreach ($s in $TaxTotal.SelectNodes('cac:TaxSubtotal', $script:ns)) {
            $code = Get-Txt $s 'cac:TaxCategory/cac:TaxScheme/cbc:TaxTypeCode'
            if (-not $code) { $code = Get-Txt $s 'cac:TaxCategory/cac:TaxScheme/cbc:Name' }
            if (-not $code) { $code = '?' }
            if (-not $v.ContainsKey($code)) { $v[$code] = @{ Amt = [decimal]0; Pct = $null } }
            $a = Get-Num (Get-Txt $s 'cbc:TaxAmount')
            if ($null -ne $a) { $v[$code].Amt = $v[$code].Amt + $a }
            $p = Get-Num (Get-Txt $s 'cbc:Percent')
            if ($null -ne $p -and ($null -eq $v[$code].Pct -or $p -gt $v[$code].Pct)) { $v[$code].Pct = $p }
            $kc = Get-Txt $s 'cac:TaxCategory/cbc:TaxExemptionReasonCode'
            $kr = Get-Txt $s 'cac:TaxCategory/cbc:TaxExemptionReason'
            if ($kc) {
                $key = "$kc`t$kr"
                if (-not ($ist | Where-Object { $_.Key -eq $key })) { [void]$ist.Add(@{ Key = $key; Kod = $kc; Aciklama = $kr }) }
            }
        }
    }
    return @{ V = $v; Ist = $ist }
}
function Get-TaxVal($Taxes, [string]$Code, [string]$Alan) {
    if ($Taxes.V.ContainsKey($Code)) { return $Taxes.V[$Code][$Alan] }
    return $null
}

# Bir XML dosyasini okur; fatura degilse $null, fatura ise kalem satirlari (hashtable listesi) dondurur
function Read-Invoice([string]$Yol, [string]$Klasor) {
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $doc.Load($Yol)
    $r = $doc.DocumentElement
    if ($r.LocalName -ne 'Invoice') { return $null }
    $script:ns = New-Object System.Xml.XmlNamespaceManager($doc.NameTable)
    $script:ns.AddNamespace('cbc', $NS_CBC); $script:ns.AddNamespace('cac', $NS_CAC)

    $supNode = $r.SelectSingleNode('cac:AccountingSupplierParty/cac:Party', $script:ns)
    $cusNode = $r.SelectSingleNode('cac:AccountingCustomerParty/cac:Party', $script:ns)
    $sup = Get-Party $supNode
    $cus = Get-Party $cusNode

    $ref = @{ SASI = $null; MOTOR = $null; PLAKA = $null; KM = $null }; $icno = $null; $ek = @()
    foreach ($d in $r.SelectNodes('cac:AdditionalDocumentReference', $script:ns)) {
        if ((Get-Txt $d 'cbc:DocumentType') -ceq 'XSLT') { continue }
        $code = Get-Txt $d 'cbc:DocumentTypeCode'; $id = Get-Txt $d 'cbc:ID'; $desc = Get-Txt $d 'cbc:DocumentDescription'
        if (-not $desc) { $desc = '' }
        $descU = $desc.ToUpperInvariant()
        $key = $null
        if ($descU.Contains($SASI)) { $key = 'SASI' } elseif ($descU.Contains('MOTOR')) { $key = 'MOTOR' } elseif ($descU.Contains('PLAKA')) { $key = 'PLAKA' } elseif ($descU.Contains('KM')) { $key = 'KM' }
        if ($key) { if (-not $ref[$key]) { $ref[$key] = $id } }
        elseif ($code -ceq 'CUST_INV_ID') { if (-not $icno) { $icno = $id } }
        elseif (@('OUTPUT_TYPE', 'TRANSPORT_TYPE', 'EREPSENDT', 'FATURA_TURU') -cnotcontains $code) {
            $ek += ('{0}{1}={2}' -f $code, $(if ($desc) { '/' + $desc } else { '' }), $id)
        }
    }

    $notlar = @()
    foreach ($n in $r.SelectNodes('cbc:Note', $script:ns)) {
        $tx = $n.InnerText
        if ($tx -and $tx.Trim()) { $notlar += $tx.Trim().Replace("`r", '').Replace("`n", ' / ') }
    }

    $ttNode = $r.SelectSingleNode('cac:TaxTotal', $script:ns); $tt = Get-Taxes $ttNode
    $lm = $r.SelectSingleNode('cac:LegalMonetaryTotal', $script:ns)

    # Tevkif edilen KDV = alt kirilim tutarlari (bazi sistemler ust TaxAmount'a saticida kalan KDV'yi yaziyor)
    $wht = $null; $whp = $null; $whk = $null
    $wh = $r.SelectSingleNode('cac:WithholdingTaxTotal', $script:ns)
    if ($null -ne $wh) {
        $whs = $wh.SelectNodes('cac:TaxSubtotal', $script:ns)
        if ($whs.Count -gt 0) {
            $wht = [decimal]0
            $kodlar = @()
            foreach ($s in $whs) {
                $a = Get-Num (Get-Txt $s 'cbc:TaxAmount'); if ($null -ne $a) { $wht = $wht + $a }
                $c = Get-Txt $s 'cac:TaxCategory/cac:TaxScheme/cbc:TaxTypeCode'
                if ($c -and ($kodlar -cnotcontains $c)) { $kodlar += $c }
            }
            $whp = Get-Num (Get-Txt $whs[0] 'cbc:Percent')
            if ($kodlar.Count) { $whk = $kodlar -join ', ' }
        }
    }
    $br = $r.SelectSingleNode('cac:BillingReference/cac:InvoiceDocumentReference', $script:ns)
    $lines = $r.SelectNodes('cac:InvoiceLine', $script:ns)
    $saat = Get-Txt $r 'cbc:IssueTime'; if ($saat -and $saat.Length -gt 8) { $saat = $saat.Substring(0, 8) }
    $sipNo = Get-Txt $r 'cac:OrderReference/cbc:ID'

    $head = @{
        Klasor = $Klasor; DosyaAdi = [IO.Path]::GetFileName($Yol); FaturaNo = (Get-Txt $r 'cbc:ID'); UUID = (Get-Txt $r 'cbc:UUID')
        Profil = (Get-Txt $r 'cbc:ProfileID'); FaturaTipi = (Get-Txt $r 'cbc:InvoiceTypeCode'); Tarih = (Get-Txt $r 'cbc:IssueDate'); Saat = $saat
        ParaBirimi = (Get-Txt $r 'cbc:DocumentCurrencyCode'); SatirSayisi = [int]$lines.Count; SiparisNo = $sipNo
        SiparisTarihi = $(if ($sipNo) { Get-Txt $r 'cac:OrderReference/cbc:IssueDate' } else { $null })
        IcBelgeNo = $icno; SaseNo = $ref.SASI; MotorNo = $ref.MOTOR; PlakaNo = $ref.PLAKA; AracKm = $ref.KM
        IadeFaturaNo = (Get-Txt $br 'cbc:ID'); IadeFaturaTarihi = (Get-Txt $br 'cbc:IssueDate')
        IstisnaKodu = $(if ($tt.Ist.Count) { ($tt.Ist | ForEach-Object { $_.Kod }) -join ', ' } else { $null })
        IstisnaAciklama = $(if ($tt.Ist.Count) { $x = @($tt.Ist | Where-Object { $_.Aciklama } | ForEach-Object { $_.Aciklama }); if ($x.Count) { $x -join ' | ' } else { $null } } else { $null })
        Notlar = $(if ($notlar.Count) { $notlar -join ' | ' } else { $null })
        EkBilgiler = $(if ($ek.Count) { $ek -join '; ' } else { $null })
        FatMalHizmetToplam = (Get-Num (Get-Txt $lm 'cbc:LineExtensionAmount')); FatIskontoToplam = (Get-Num (Get-Txt $lm 'cbc:AllowanceTotalAmount'))
        FatVergiHaricTutar = (Get-Num (Get-Txt $lm 'cbc:TaxExclusiveAmount')); FatVergiDahilTutar = (Get-Num (Get-Txt $lm 'cbc:TaxInclusiveAmount'))
        FatOdenecekTutar = (Get-Num (Get-Txt $lm 'cbc:PayableAmount'))
        FatKDV = (Get-TaxVal $tt $KDV 'Amt'); FatOTV = (Get-TaxVal $tt $OTV 'Amt')
        FatTevkifat = $wht; FatTevkifatOran = $whp; FatTevkifatKodu = $whk
        AliciKimlikTipi = $cus.tip
    }
    foreach ($pair in @(@('Satici', $sup), @('Alici', $cus))) {
        $p = $pair[1]
        $head[$pair[0] + 'VKN'] = $p.vkn; $head[$pair[0] + 'Unvan'] = $p.unvan; $head[$pair[0] + 'Adres'] = $p.adres
        $head[$pair[0] + 'Ilce'] = $p.ilce; $head[$pair[0] + 'Il'] = $p.il; $head[$pair[0] + 'VergiDairesi'] = $p.vd
        $head[$pair[0] + 'Tel'] = $p.tel; $head[$pair[0] + 'Eposta'] = $p.mail
    }

    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($l in $lines) {
        $ltNode = $l.SelectSingleNode('cac:TaxTotal', $script:ns); $lt = Get-Taxes $ltNode
        $q = $l.SelectSingleNode('cbc:InvoicedQuantity', $script:ns)
        $ac = $l.SelectSingleNode('cac:AllowanceCharge', $script:ns)
        $row = $head.Clone()
        $row.SatirNo = [int](Get-Txt $l 'cbc:ID')
        $row.UrunKodu = Get-Txt $l 'cac:Item/cac:SellersItemIdentification/cbc:ID'
        $row.UrunAdi = Get-Txt $l 'cac:Item/cbc:Name'
        if ($null -ne $q) {
            $row.Miktar = Get-Num $q.InnerText
            $u = $q.GetAttribute('unitCode'); $row.Birim = $(if ($u) { $u } else { $null })
        } else { $row.Miktar = $null; $row.Birim = $null }
        $row.BirimFiyat = Get-Num (Get-Txt $l 'cac:Price/cbc:PriceAmount')
        $row.SatirTutar = Get-Num (Get-Txt $l 'cbc:LineExtensionAmount')
        $row.SatirIskontoOran = Get-Num (Get-Txt $ac 'cbc:MultiplierFactorNumeric')
        $row.SatirIskonto = Get-Num (Get-Txt $ac 'cbc:Amount')
        $row.SatirKDVOran = Get-TaxVal $lt $KDV 'Pct'; $row.SatirKDV = Get-TaxVal $lt $KDV 'Amt'
        $row.SatirOTVOran = Get-TaxVal $lt $OTV 'Pct'; $row.SatirOTV = Get-TaxVal $lt $OTV 'Amt'
        $rows.Add($row)
    }
    return , $rows
}

# ---------------------------------------------------------------- SQL yardimcilari
# SQL girisi iki turlu:
#   Windows kimligi : "WindowsKimlik": true  -> programi calistiran Windows kullanicisiyla baglanir
#   SQL kullanicisi : "WindowsKimlik": false + "SqlKullanici" / "SqlSifre"
#                     (eski ayar adlari "Kullanici" / "Sifre" de okunur)
# "WindowsKimlik" hic yazilmamissa: SqlKullanici doluysa SQL kullanicisi, bossa Windows kimligi kullanilir.
function Get-SqlGiris {
    $kul = [string](Get-Ayar 'SqlKullanici' (Get-Ayar 'Kullanici' ''))
    $sif = [string](Get-Ayar 'SqlSifre' (Get-Ayar 'Sifre' ''))
    $wk = -not $kul
    if ($ayar.PSObject.Properties.Name -contains 'WindowsKimlik') {
        $v = $ayar.WindowsKimlik
        # "false" tirnak icinde yazilirsa da dogru okunsun ([bool]'false' PowerShell'de true verir)
        $wk = if ($v -is [string]) { $v.Trim() -match '^(true|1|evet)$' } else { [bool]$v }
    }
    return @{ Windows = $wk; Kullanici = $kul; Sifre = $sif }
}
function New-SqlConnection {
    $sunucu = ([string]$ayar.Sunucu).Trim(); $vt = ([string]$ayar.Veritabani).Trim()
    if (-not $sunucu -or $sunucu -eq 'SUNUCU_ADI_VEYA_IP') { throw 'ayarlar.json içinde "Sunucu" doldurulmamış (SQL Server adı veya IP; adlandırılmış örnek için SUNUCU\ORNEK, farklı port için SUNUCU,1433).' }
    if (-not $vt -or $vt -eq 'VERITABANI_ADI') { throw 'ayarlar.json içinde "Veritabani" doldurulmamış.' }
    $g = Get-SqlGiris
    $csb = New-Object System.Data.SqlClient.SqlConnectionStringBuilder
    $csb['Data Source'] = $sunucu
    $csb['Initial Catalog'] = $vt
    if ($g.Windows) {
        $csb['Integrated Security'] = $true
        $kim = 'Windows kimliği (' + [Security.Principal.WindowsIdentity]::GetCurrent().Name + ')'
    } else {
        if (-not $g.Kullanici -or -not $g.Sifre) { throw '"WindowsKimlik": false ama ayarlar.json içinde "SqlKullanici" / "SqlSifre" boş.' }
        $csb['Integrated Security'] = $false
        $csb['User ID'] = $g.Kullanici; $csb['Password'] = $g.Sifre
        $kim = 'SQL kullanıcısı (' + $g.Kullanici + ')'
    }
    $csb['Application Name'] = 'FaturaAktarim'
    $csb['Connect Timeout'] = 30
    $c = New-Object System.Data.SqlClient.SqlConnection($csb.ConnectionString)
    try { $c.Open() }
    catch {
        $ic = $_.Exception; while ($ic.InnerException) { $ic = $ic.InnerException }
        throw "$sunucu sunucusundaki $vt veritabanına $kim ile bağlanılamadı: $($ic.Message)"
    }
    return $c
}

# Hedef tablonun kolonlarini ve tiplerini okur (kendi kurdugunuz tablo farkli tiplerde olabilir)
function Get-TargetSchema($Conn) {
    $cmd = $Conn.CreateCommand()
    $cmd.CommandText = "SELECT TOP 0 * FROM $tablo"
    $rd = $cmd.ExecuteReader([System.Data.CommandBehavior]::SchemaOnly -bor [System.Data.CommandBehavior]::KeyInfo)
    $st = $rd.GetSchemaTable(); $rd.Close()
    $res = @{}
    foreach ($c in $st.Rows) {
        $res[[string]$c.ColumnName] = @{ Type = [type]$c.DataType; Size = [int]$c.ColumnSize; Auto = [bool]($c.IsAutoIncrement -eq $true) }
    }
    return $res
}

# Okunan degeri hedef kolonun tipine kultur-bagimsiz cevirir
function Convert-ForColumn($Deger, [string]$Tur, $Kolon, [string]$KolonAdi) {
    if ($null -eq $Deger) { return [DBNull]::Value }
    $t = $Kolon.Type
    if ($t -eq [string]) {
        $s = if ($Deger -is [decimal]) { $Deger.ToString($INV) } else { [string]$Deger }
        if ($Kolon.Size -gt 0 -and $Kolon.Size -lt 1000000 -and $s.Length -gt $Kolon.Size) {
            throw "Kolon '$KolonAdi' kısa kalıyor: değer $($s.Length) karakter, tabloda $($Kolon.Size). Kolonu büyütün (ör. NVARCHAR(MAX))."
        }
        return $s
    }
    if ($t -eq [datetime]) {
        if ($Tur -eq 't') { return [datetime]::ParseExact('1900-01-01 ' + $Deger, 'yyyy-MM-dd HH:mm:ss', $INV) }
        return [datetime]::ParseExact($Deger.Substring(0, 10), 'yyyy-MM-dd', $INV)
    }
    if ($t -eq [timespan]) { return [timespan]::ParseExact($Deger, 'hh\:mm\:ss', $INV) }
    if ($t -eq [datetimeoffset]) { return New-Object DateTimeOffset([datetime]::ParseExact($Deger.Substring(0, 10), 'yyyy-MM-dd', $INV)) }
    return [Convert]::ChangeType($Deger, $t, $INV)
}

function Get-ExistingUuids($Conn) {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $cmd = $Conn.CreateCommand(); $cmd.CommandTimeout = 300
    $cmd.CommandText = "SELECT DISTINCT UUID FROM $tablo WHERE UUID IS NOT NULL"
    $rd = $cmd.ExecuteReader()
    while ($rd.Read()) { [void]$set.Add([string]$rd.GetValue(0)) }
    $rd.Close()
    return , $set
}

# ---------------------------------------------------------------- ZIP isleme
function Test-FileReady($Dosya) {
    # Kopyalanmasi bitmemis dosyayi alma: son 20 sn icinde degistiyse veya baska program aciksa bekle
    if (((Get-Date) - $Dosya.LastWriteTime).TotalSeconds -lt 20) { return $false }
    try { $s = [IO.File]::Open($Dosya.FullName, 'Open', 'Read', 'None'); $s.Close(); return $true } catch { return $false }
}

function Expand-ZipDeep([string]$Zip, [string]$Hedef) {
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip, $Hedef)
    # ZIP icinden ZIP cikarsa onlari da ac (en fazla 3 seviye)
    for ($seviye = 0; $seviye -lt 3; $seviye++) {
        $ic = @(Get-ChildItem -LiteralPath $Hedef -Recurse -File -Filter *.zip)
        if (-not $ic.Count) { break }
        foreach ($z in $ic) {
            $alt = Join-Path $z.DirectoryName ([IO.Path]::GetFileNameWithoutExtension($z.Name))
            if (Test-Path -LiteralPath $alt) { $alt = $alt + '_' + [guid]::NewGuid().ToString('N').Substring(0, 6) }
            [IO.Compression.ZipFile]::ExtractToDirectory($z.FullName, $alt)
            Remove-Item -LiteralPath $z.FullName -Force
        }
    }
}

function Invoke-Zip($Zip, $Conn, $Schema) {
    $calisma = Join-Path $dir.Gecici ('{0}_{1}' -f [IO.Path]::GetFileNameWithoutExtension($Zip.Name), [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        try { Expand-ZipDeep $Zip.FullName $calisma }
        catch {
            $ic = $_.Exception; while ($ic.InnerException) { $ic = $ic.InnerException }
            throw "ZIP açılamadı (bozuk ya da eksik kopyalanmış olabilir): $($ic.Message)"
        }
        $xmls = @(Get-ChildItem -LiteralPath $calisma -Recurse -File | Where-Object { $_.Extension -eq '.xml' } | Sort-Object FullName)
        if (-not $xmls.Count) { throw 'ZIP içinde XML dosyası yok.' }

        $mevcut = Get-ExistingUuids $Conn
        $yeniSatir = New-Object System.Collections.Generic.List[object]
        $faturaYeni = 0; $faturaVar = 0; $faturaDegil = 0; $faturaKalan = 0
        foreach ($x in $xmls) {
            $klasor = if ($x.DirectoryName.TrimEnd('\') -eq $calisma.TrimEnd('\')) { [IO.Path]::GetFileNameWithoutExtension($Zip.Name) } else { $x.Directory.Name }
            try { $satirlar = Read-Invoice $x.FullName $klasor }
            catch { throw "XML okunamadı: $($x.FullName.Substring($calisma.Length + 1)) - $($_.Exception.Message)" }
            if ($null -eq $satirlar) { $faturaDegil++; continue }
            if ($satirlar.Count -eq 0) { Write-Log "Kalemsiz fatura atlandı: $($x.Name)" 'UYARI'; continue }
            $uuid = $satirlar[0].UUID
            if (-not $uuid) { throw "UUID'si olmayan fatura: $($x.Name)" }
            if ($mevcut.Contains($uuid)) { $faturaVar++; continue }
            if ($Adet -gt 0 -and $faturaYeni -ge $Adet) { $faturaKalan++; continue }     # test: -Adet kadar yaz, kalani sonraki calismaya
            [void]$mevcut.Add($uuid)            # ayni ZIP icinde iki kez gelirse de bir kez ekle
            $faturaYeni++
            foreach ($s in $satirlar) { $yeniSatir.Add($s) }
        }
        $ozet = "XML: $($xmls.Count), yeni fatura: $faturaYeni ($($yeniSatir.Count) kalem), zaten tabloda: $faturaVar, fatura olmayan XML: $faturaDegil"
        if ($faturaKalan) { $ozet += ", sonraya kalan (-Adet $Adet): $faturaKalan" }
        if ($Deneme) { Write-Log "[DENEME] $($Zip.Name) -> $ozet (SQL'e yazılmadı)"; return }

        if ($yeniSatir.Count -gt 0) {
            # Hedef tabloda olan kolonlarla DataTable kur
            $kullan = @($KOLONLAR | Where-Object { $Schema.ContainsKey($_.Ad) -and -not $Schema[$_.Ad].Auto })
            $dt = New-Object System.Data.DataTable
            foreach ($k in $kullan) { [void]$dt.Columns.Add($k.Ad, $Schema[$k.Ad].Type) }
            foreach ($s in $yeniSatir) {
                $dr = $dt.NewRow()
                foreach ($k in $kullan) {
                    try { $dr[$k.Ad] = Convert-ForColumn $s[$k.Ad] $k.Tur $Schema[$k.Ad] $k.Ad }
                    catch { throw "Fatura $($s.FaturaNo) kalem $($s.SatirNo), kolon $($k.Ad): $($_.Exception.Message)" }
                }
                $dt.Rows.Add($dr)
            }
            $tran = $Conn.BeginTransaction()
            try {
                $opt = [System.Data.SqlClient.SqlBulkCopyOptions]::CheckConstraints -bor [System.Data.SqlClient.SqlBulkCopyOptions]::FireTriggers
                $bc = New-Object System.Data.SqlClient.SqlBulkCopy($Conn, $opt, $tran)
                $bc.DestinationTableName = $tablo
                $bc.BulkCopyTimeout = 600
                foreach ($k in $kullan) { [void]$bc.ColumnMappings.Add($k.Ad, $k.Ad) }
                $bc.WriteToServer($dt)
                $tran.Commit()
            } catch { try { $tran.Rollback() } catch {}; throw }
        }
        if ($faturaKalan) {
            # Test modu: ZIP Gelen'de kalir; -Adet olmadan calistirinca kalan faturalar yazilir (yazilanlar UUID ile atlanir)
            Write-Log "TEST $($Zip.Name) -> $ozet. ZIP Gelen'de bekliyor; kalanlar için -Adet olmadan çalıştırın."
            return
        }
        $hedef = Join-Path $dir.Islenen ('{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $Zip.Name)
        Move-Item -LiteralPath $Zip.FullName -Destination $hedef
        Write-Log "TAMAM $($Zip.Name) -> $ozet"
    } finally {
        if (Test-Path -LiteralPath $calisma) { Remove-Item -LiteralPath $calisma -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------- web servisi (ICE / Teknobit integration.asmx)
# Akis: Login -> GetInvoice (gun gun, her yon icin) -> Logout. Yanittaki CONTENT = base64 UBL XML (ya da ZIP).
# Indirilenler Gecici'de bir ZIP'e konur; bu ZIP Gelen'e atilmis gibi islenir (UUID kontrolu, transaction, Islenen/Hatali).
# Her gun son GeriGun gunu yeniden taranir: gec dusen faturalar da yakalanir, tabloda olanlar UUID ile atlanir.
# Okunmus/islenmis faturalar da istenir (READ_INCLUDED/PROCESSED_INCLUDED = true): portal ya da baska bir
# program faturayi "okundu" yapsa bile tabloya yine gelir.
$TNS = 'http://tempuri.org/'
# PowerShell 5.1 / eski .NET varsayilan olarak TLS 1.2 acmayabilir
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$servisAyar = Get-Ayar 'Servis' $null
# Birden fazla sirket (VKN) icin: Servis.EkHesaplar = [ { "Ad": "...", "Kullanici": "...", "Sifre": "..." }, ... ]
# Ek hesapta yazilmayan ayarlar (Adres, Yon, EArsiv, GeriGun, Limit...) ana Servis bolumunden alinir; Kullanici/Sifre asla.
$script:hesapAyar = $null; $script:hesapEtiket = ''
function Get-ServisAyar([string]$Ad, $Varsayilan) {
    foreach ($kaynak in @($script:hesapAyar, $servisAyar)) {
        if ($null -eq $kaynak) { continue }
        if (($kaynak.PSObject.Properties.Name -contains $Ad) -and ("$($kaynak.$Ad)" -ne '')) { return $kaynak.$Ad }
    }
    return $Varsayilan
}
function Test-Evet($Deger) { return ("$Deger".Trim() -match '^(true|1|evet)$') }
function Get-ServisHesaplari {
    $anaAd = if ($servisAyar -and ($servisAyar.PSObject.Properties.Name -contains 'Ad') -and $servisAyar.Ad) { ' [' + $servisAyar.Ad + ']' } else { '' }
    $l = @([pscustomobject]@{ Ayar = $null; Etiket = $anaAd; Ek = '' })
    $ekler = if ($servisAyar -and ($servisAyar.PSObject.Properties.Name -contains 'EkHesaplar')) { @($servisAyar.EkHesaplar) } else { @() }
    foreach ($h in $ekler) {
        if ($null -eq $h) { continue }
        if (($h.PSObject.Properties.Name -contains 'Aktif') -and -not (Test-Evet $h.Aktif)) { continue }
        $ad = if (($h.PSObject.Properties.Name -contains 'Ad') -and $h.Ad) { [string]$h.Ad } else { [string]$h.Kullanici }
        $l += [pscustomobject]@{ Ayar = $h; Etiket = ' [' + $ad + ']'; Ek = '_' + ($ad -replace '[^\w\-]', '_') }
    }
    return $l
}
$servisAktif = [bool](Get-ServisAyar 'Aktif' $false)
$servisDurumYolu = Join-Path $dir.Log 'servis_durum.txt'

function Read-ServisDurum {
    $d = @{ SonBasarili = $null; SonDeneme = $null }
    if (-not (Test-Path -LiteralPath $servisDurumYolu)) { return $d }
    foreach ($satir in [IO.File]::ReadAllLines($servisDurumYolu)) {
        $p = $satir.Split('=', 2)
        if ($p.Count -ne 2 -or -not $d.ContainsKey($p[0].Trim())) { continue }
        $t = [datetime]::MinValue
        if ([datetime]::TryParseExact($p[1].Trim(), 'yyyy-MM-dd HH:mm:ss', $INV, [Globalization.DateTimeStyles]::None, [ref]$t)) { $d[$p[0].Trim()] = $t }
    }
    return $d
}
function Save-ServisDurum($Durum) {
    $satirlar = foreach ($k in 'SonBasarili', 'SonDeneme') {
        if ($Durum[$k]) { '{0}={1}' -f $k, $Durum[$k].ToString('yyyy-MM-dd HH:mm:ss', $INV) }
    }
    [IO.File]::WriteAllLines($servisDurumYolu, [string[]]@($satirlar | Where-Object { $_ }), $UTF8)
}

# Gunde bir kez, ayardaki saatten sonra. Basarisiz denemeden sonra 1 saat bekler (yanlis sifreyle her 5 dk'da bir deneyip hesabi kilitlemesin).
function Test-ServisZamani {
    if (-not $servisAktif) { return $false }
    if ($ServisSimdi) { return $true }
    $simdi = Get-Date
    $saat = [timespan]::Zero
    if (-not [timespan]::TryParse([string](Get-ServisAyar 'Saat' '07:00'), [ref]$saat)) { $saat = [timespan]'07:00' }
    if ($simdi.TimeOfDay -lt $saat) { return $false }
    $d = Read-ServisDurum
    if ($d.SonBasarili -and $d.SonBasarili.Date -ge $simdi.Date) { return $false }
    if ($d.SonDeneme -and ($simdi - $d.SonDeneme).TotalMinutes -lt 60) { return $false }
    return $true
}

function Find-Yerel($Node, [string]$Ad) {
    if ($null -eq $Node) { return $null }
    return , $Node.SelectSingleNode(".//*[local-name()='$Ad']")     # virgul: XmlNode pipeline'da acilmasin
}
function Get-YerelTxt($Node, [string]$Ad) {
    $x = Find-Yerel $Node $Ad
    if ($null -eq $x) { return $null }
    return $x.InnerText.Trim()
}

# SOAP 1.1 zarfi. $Govde: metot elemani (xmlns tempuri). Icinde <OTURUM/> varsa yerine Login'den donen oturum basligi konur.
function New-SoapZarf([string]$Govde, $Oturum) {
    $doc = New-Object System.Xml.XmlDocument
    $doc.XmlResolver = $null
    $doc.LoadXml('<?xml version="1.0" encoding="utf-8"?><soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body>' + $Govde + '</soap:Body></soap:Envelope>')
    $yer = $doc.SelectSingleNode("//*[local-name()='OTURUM']")
    if ($null -ne $yer) { [void]$yer.ParentNode.ReplaceChild($doc.ImportNode($Oturum, $true), $yer) }
    return , $doc
}

function Send-Soap([string]$Islem, [Xml.XmlDocument]$Zarf) {
    $bayt = $UTF8.GetBytes($Zarf.OuterXml)
    $req = [Net.HttpWebRequest]::Create([string](Get-ServisAyar 'Adres' 'https://integration.iceteknoloji.com.tr/integration.asmx'))
    $req.Method = 'POST'
    $req.ContentType = 'text/xml; charset=utf-8'
    $req.Headers.Add('SOAPAction', '"' + $TNS + $Islem + '"')
    $req.Timeout = 120000; $req.ReadWriteTimeout = 600000
    $req.AutomaticDecompression = [Net.DecompressionMethods]::GZip -bor [Net.DecompressionMethods]::Deflate
    $resp = $null
    try {
        $s = $req.GetRequestStream(); $s.Write($bayt, 0, $bayt.Length); $s.Close()
        $resp = $req.GetResponse()
    } catch {
        # SOAP hatalari HTTP 500 ile gelir: govdeyi yine de oku
        $we = $_.Exception
        while ($null -ne $we -and -not ($we -is [Net.WebException])) { $we = $we.InnerException }
        if ($null -eq $we -or $null -eq $we.Response) {
            $ic = $_.Exception; while ($ic.InnerException) { $ic = $ic.InnerException }
            throw "Servise bağlanılamadı ($Islem): $($ic.Message)"
        }
        $resp = $we.Response
    }
    try {
        $kod = [int]$resp.StatusCode
        $sr = New-Object IO.StreamReader($resp.GetResponseStream(), $UTF8)
        $metin = $sr.ReadToEnd(); $sr.Close()
    } finally { $resp.Close() }

    $cevap = New-Object System.Xml.XmlDocument
    $cevap.XmlResolver = $null
    try { $cevap.LoadXml($metin) }
    catch {
        $kisa = ($metin -replace '\s+', ' ').Trim(); if ($kisa.Length -gt 300) { $kisa = $kisa.Substring(0, 300) + '...' }
        throw "Servis ($Islem) XML olmayan yanıt döndü (HTTP $kod): $kisa"
    }
    $fault = $cevap.SelectSingleNode("//*[local-name()='Fault']")
    if ($null -ne $fault) {
        $fs = Get-YerelTxt $fault 'faultstring'; if (-not $fs) { $fs = $fault.InnerText.Trim() }
        throw "Servis hatası ($Islem): $fs"
    }
    if ($kod -ge 400) { throw "Servis ($Islem) HTTP $kod döndü." }
    return , $cevap
}

# Yanit "basarisiz" diyorsa (isSuccecss = false; WSDL'deki yazim boyle) hata mesajiyla durur
function Assert-ServisBasari($Sonuc, [string]$Islem) {
    $b = $Sonuc.SelectSingleNode("*[local-name()='isSuccecss' or local-name()='isSuccess' or local-name()='IsSuccess']")
    if ($null -eq $b -or $b.InnerText.Trim() -ine 'false') { return }
    $e = Find-Yerel $Sonuc 'Exception_Type'
    $mesaj = Get-YerelTxt $e 'Message'; $kod = Get-YerelTxt $e 'Error_Code'
    if (-not $mesaj) { $mesaj = 'sebep belirtilmedi' }
    throw "Servis $Islem başarısız: $mesaj$(if ($kod) { " (kod $kod)" })"
}

function Connect-Servis {
    if ($script:hesapAyar) {
        # Ek hesap: kullanici/sifre ana hesaptan devralinmaz (yanlis sifreyle ana hesap kilitlenmesin)
        $kul = [string]$script:hesapAyar.Kullanici; $sif = [string]$script:hesapAyar.Sifre
        if (-not $kul -or -not $sif) { throw "ayarlar.json içinde Servis.EkHesaplar$($script:hesapEtiket) için Kullanici / Sifre boş." }
    } else {
        $kul = [string](Get-ServisAyar 'Kullanici' ''); $sif = [string](Get-ServisAyar 'Sifre' '')
        if (-not $kul -or -not $sif) { throw 'ayarlar.json içinde Servis.Kullanici / Servis.Sifre boş.' }
    }
    $esc = { param($v) [Security.SecurityElement]::Escape($v) }
    $govde = '<Login xmlns="http://tempuri.org/"><_Login_Request><UserName>' + (& $esc $kul) + '</UserName><Password>' + (& $esc $sif) +
             '</Password><Application_Name>FaturaAktarim</Application_Name><Application_Version>1.4.2</Application_Version></_Login_Request></Login>'
    $c = Send-Soap 'Login' (New-SoapZarf $govde $null)
    $sonuc = Find-Yerel $c 'LoginResult'
    if ($null -eq $sonuc) { throw 'Servis Login yanıtı boş.' }
    Assert-ServisBasari $sonuc 'Login'
    $oturum = Find-Yerel $sonuc 'Login_Request_Header'
    if ($null -eq $oturum) { throw 'Servis Login yanıtında oturum bilgisi (Login_Request_Header) yok.' }
    return , $oturum
}

function Disconnect-Servis($Oturum) {
    try { [void](Send-Soap 'Logout' (New-SoapZarf '<Logout xmlns="http://tempuri.org/"><OTURUM/></Logout>' $Oturum)) }
    catch { Write-Log "Servis oturumu kapatılamadı (önemsiz): $($_.Exception.Message)" 'UYARI' }
}

# Bir tarih araligindaki faturalari $Liste'ye ekler. Sonuc LIMIT'e dayanirsa (eksik gelmis olabilir) araligi ikiye boler.
function Get-ServisFaturalari($Oturum, [datetime]$Bas, [datetime]$Bit, [string]$Yon, $Liste) {
    $limit = [int](Get-ServisAyar 'Limit' 500)
    $yonXml = if ($Yon) { '<DIRECTION>' + [Security.SecurityElement]::Escape($Yon) + '</DIRECTION>' } else { '' }
    # ICE e-Fatura Web Servis Dokumani 4.1: her filtrenin yanina "...Specified = true" gonderilmezse servis o filtreyi yok sayar.
    # Eleman sirasi dokumandaki sirayla ayni olmali. HEADER_ONLY: "H" = UBL (icerik) de gelsin, "Y" = sadece baslik.
    $govde = '<GetInvoice xmlns="http://tempuri.org/"><GetInvoiceRequest><OTURUM/><INVOICE_SEARCH_KEY>' +
             "<LIMIT>$limit</LIMIT><LIMITSpecified>true</LIMITSpecified>" +
             '<START_DATE>' + $Bas.ToString('yyyy-MM-ddTHH:mm:ss', $INV) + '</START_DATE><START_DATESpecified>true</START_DATESpecified>' +
             '<END_DATE>' + $Bit.ToString('yyyy-MM-ddTHH:mm:ss', $INV) + '</END_DATE><END_DATESpecified>true</END_DATESpecified>' +
             '<READ_INCLUDED>true</READ_INCLUDED><READ_INCLUDEDSpecified>true</READ_INCLUDEDSpecified>' +
             '<PROCESSED_INCLUDED>true</PROCESSED_INCLUDED><PROCESSED_INCLUDEDSpecified>true</PROCESSED_INCLUDEDSpecified>' + $yonXml +
             '</INVOICE_SEARCH_KEY><HEADER_ONLY>' + [Security.SecurityElement]::Escape([string](Get-ServisAyar 'HeaderOnly' 'H')) + '</HEADER_ONLY></GetInvoiceRequest></GetInvoice>'
    $c = Send-Soap 'GetInvoice' (New-SoapZarf $govde $Oturum)
    $sonuc = Find-Yerel $c 'GetInvoiceResult'
    if ($null -eq $sonuc) { $sonuc = $c.DocumentElement }
    Assert-ServisBasari $sonuc 'GetInvoice'
    $faturalar = @($sonuc.SelectNodes(".//*[local-name()='INVOICE'][*[local-name()='UUID']]"))

    $sureSn = [math]::Floor(($Bit - $Bas).TotalSeconds)
    if ($faturalar.Count -ge $limit -and $sureSn -gt 3600) {
        $orta = $Bas.AddSeconds([math]::Floor($sureSn / 2))
        Get-ServisFaturalari $Oturum $Bas $orta $Yon $Liste
        Get-ServisFaturalari $Oturum $orta.AddSeconds(1) $Bit $Yon $Liste
        return
    }
    if ($faturalar.Count -ge $limit) {
        Write-Log "Servis: $($Bas.ToString('dd.MM.yyyy HH:mm')) aralığında $limit fatura sınırına ulaşıldı, eksik gelmiş olabilir (Servis.Limit'i büyütün)." 'UYARI'
    }
    foreach ($f in $faturalar) { $Liste.Add($f) }
}

# Servisten gelen bir belge icerigini $Hedef klasorune XML olarak yazar. Icerik base64 (XML ya da ZIP) ya da duz XML olabilir.
# ZIP gelirse icindeki XML'ler dogrudan $Hedef'e acilir (Klasor kolonu alt klasor adi degil $Hedef'in adi olsun diye).
# Dondurdugu: yazilan XML sayisi.
function Save-ServisIcerik([string]$Metin, [string]$Hedef, [string]$Ad) {
    $Metin = $Metin.Trim().TrimStart([char]0xFEFF)
    if (-not $Metin) { return 0 }
    $Ad = ($Ad -replace '[^\w\-]', '_')
    $bayt = $null
    if ($Metin.StartsWith('<')) { $bayt = $UTF8.GetBytes($Metin) }
    else {
        try { $bayt = [Convert]::FromBase64String($Metin) }
        catch { throw "Belge $Ad içeriği ne XML ne base64." }
    }
    if ($bayt.Length -ge 2 -and $bayt[0] -eq 0x50 -and $bayt[1] -eq 0x4B) {
        $ms = New-Object IO.MemoryStream(, $bayt)
        $za = New-Object IO.Compression.ZipArchive($ms, [IO.Compression.ZipArchiveMode]::Read)
        $n = 0
        try {
            foreach ($e in $za.Entries) {
                if (-not $e.Name.ToLowerInvariant().EndsWith('.xml')) { continue }
                $dosya = Join-Path $Hedef ('{0}_{1}' -f $Ad, ($e.Name -replace '[^\w\-\.]', '_'))
                $s = $e.Open(); $fs = [IO.File]::Create($dosya)
                try { $s.CopyTo($fs) } finally { $fs.Close(); $s.Close() }
                $n++
            }
        } finally { $za.Dispose(); $ms.Dispose() }
        return $n
    }
    $dosya = Join-Path $Hedef ($Ad + '.xml')
    if (Test-Path -LiteralPath $dosya) { $dosya = Join-Path $Hedef ($Ad + '_' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.xml') }
    [IO.File]::WriteAllBytes($dosya, $bayt)
    return 1
}

# e-Arsiv (giden) faturalari.
#  1) Liste: ICE e-Fatura dokumani 4.12 Get_Document_List (Type = EArsiv, DateType = CreateDate) -> ID, UUID, durum.
#     (4.13 Get_EDocument_Archive denendi: guncel e-Arsiv belgelerini dondurmedi.)
#  2) Icerik: once 4.9 GetInvoice_XML_List (20'serli), gelmeyenler 4.10 GetDocumnetData (type = EArsiv, get_xml) ile tek tek.
# Dondurdugu: @{ Sayi = yazilan XML; Bos = icerigi alinamayan; Toplam = servisin listeledigi belge }
function Get-ServisEArsiv($Oturum, [datetime]$Bas, [datetime]$Bugun, [string]$Hedef) {
    New-Item -ItemType Directory -Force -Path $Hedef | Out-Null
    $govde = '<Get_Document_List xmlns="http://tempuri.org/"><Document_List_Request><OTURUM/><Type>EArsiv</Type>' +
             '<START_DATE>' + $Bas.ToString('yyyy-MM-dd', $INV) + '</START_DATE>' +
             '<END_DATE>' + $Bugun.AddDays(1).ToString('yyyy-MM-dd', $INV) + '</END_DATE>' +
             '<DateType>CreateDate</DateType></Document_List_Request></Get_Document_List>'
    $c = Send-Soap 'Get_Document_List' (New-SoapZarf $govde $Oturum)
    $sonuc = Find-Yerel $c 'Get_Document_ListResult'
    if ($null -eq $sonuc) { throw 'e-Arşiv: yanıtta Get_Document_ListResult yok.' }
    $ok = $sonuc.SelectSingleNode("*[local-name()='Success' or local-name()='success']")
    if ($ok -and $ok.InnerText.Trim() -ieq 'false') {
        $ayrinti = (@($sonuc.ChildNodes | Where-Object { $_.NodeType -eq 'Element' -and $_.LocalName -ine 'Success' } |
            ForEach-Object { $_.LocalName + '=' + $_.InnerText.Trim() }) -join '; ')
        if ($ayrinti.Length -gt 300) { $ayrinti = $ayrinti.Substring(0, 300) + '...' }
        throw "e-Arşiv: Get_Document_List başarısız döndü ($ayrinti)"
    }
    $gorulen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $uuidler = New-Object System.Collections.Generic.List[string]
    $durumlar = @{}; $iptal = New-Object System.Collections.Generic.List[string]
    foreach ($d in @($sonuc.SelectNodes(".//*[local-name()='Document_Detail']"))) {
        $uuid = Get-YerelTxt $d 'UUID'
        if (-not $uuid -or -not $gorulen.Add($uuid)) { continue }
        $durum = Get-YerelTxt $d 'Status_Description'; if (-not $durum) { $durum = '?' }
        $durumlar[$durum] = 1 + [int]$durumlar[$durum]
        # Iptal edilmis e-Arsiv faturalari tabloya yazilmaz ("IPTAL EDILDI ..."; "iptal reddedildi" gibi durumlar iptal sayilmaz)
        $buyuk = $durum.ToUpperInvariant()
        if ($buyuk.Contains('PTAL') -and -not $buyuk.Contains('RED')) {
            $id = Get-YerelTxt $d 'ID'; $iptal.Add($(if ($id) { $id } else { $uuid })); continue
        }
        $uuidler.Add($uuid)
    }
    if ($gorulen.Count) {
        $dYazi = (@($durumlar.Keys | Sort-Object | ForEach-Object { '{0}: {1}' -f $_, $durumlar[$_] }) -join ', ')
        Write-Log "Servis e-Arşiv: $($gorulen.Count) belge listelendi (durumlar: $dYazi)"
    }
    if ($iptal.Count) { Write-Log "Servis e-Arşiv: $($iptal.Count) iptal edilmiş belge atlandı: $($iptal -join ', ')" }

    # Icerik 1: GetInvoice_XML_List (e-Arsiv icin de calisirsa hizli yol). Hata verirse hepsi GetDocumnetData'ya kalir.
    $alinan = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $sayi = 0
    try {
        for ($i = 0; $i -lt $uuidler.Count; $i += 20) {
            $grup = @($uuidler[$i..([math]::Min($i + 19, $uuidler.Count - 1))])
            $ettn = ($grup | ForEach-Object { '<string>' + [Security.SecurityElement]::Escape($_) + '</string>' }) -join ''
            $govde = '<GetInvoice_XML_List xmlns="http://tempuri.org/"><getInvoice_ETTN_List><OTURUM/><ETTNs>' + $ettn + '</ETTNs></getInvoice_ETTN_List></GetInvoice_XML_List>'
            $c = Send-Soap 'GetInvoice_XML_List' (New-SoapZarf $govde $Oturum)
            $r = Find-Yerel $c 'GetInvoice_XML_ListResult'
            $xmller = if ($r) { @($r.SelectNodes("*[local-name()='string']")) } else { @() }
            $k = 0
            foreach ($xn in $xmller) {
                $txt = $xn.InnerText.Trim()
                if (-not $txt -or $txt -notmatch '<cbc:UUID[^>]*>\s*([0-9A-Fa-f\-]{36})\s*<') { continue }
                $u = $Matches[1]
                if (-not $gorulen.Contains($u) -or -not $alinan.Add($u)) { continue }
                $sayi += Save-ServisIcerik $txt $Hedef $u
                $k++
            }
            if ($i -eq 0) { Write-Log "Servis e-Arşiv: GetInvoice_XML_List ilk grup: $($grup.Count) UUID istendi, $k e-Arşiv XML'i döndü" }
            if ($i -eq 0 -and $k -eq 0) { break }       # ilk grupta hic donmediyse bu yol e-Arsiv icin calismiyor
        }
    } catch {
        Write-Log "Servis e-Arşiv: GetInvoice_XML_List kullanılamadı, belgeler tek tek istenecek ($($_.Exception.Message))" 'UYARI'
    }

    # Icerik 2: kalanlar GetDocumnetData ile tek tek
    $bos = 0; $ilkHata = $null; $tekTek = 0
    foreach ($uuid in $uuidler) {
        if ($alinan.Contains($uuid)) { continue }
        $tekTek++
        $govde = '<GetDocumnetData xmlns="http://tempuri.org/"><DocumentDataRequest><type>EArsiv</type><uuid>' +
                 [Security.SecurityElement]::Escape($uuid) + '</uuid><get_xml>true</get_xml><get_html>false</get_html><get_pdf>false</get_pdf>' +
                 '<OTURUM/></DocumentDataRequest></GetDocumnetData>'
        $c = Send-Soap 'GetDocumnetData' (New-SoapZarf $govde $Oturum)
        $r = Find-Yerel $c 'GetDocumnetDataResult'
        $xml = if ($r) { Get-YerelTxt $r 'xml_data' } else { $null }
        $n = if ($xml) { Save-ServisIcerik $xml $Hedef $uuid } else { 0 }
        if ($n) { $sayi += $n; [void]$alinan.Add($uuid); continue }
        $bos++
        if (-not $ilkHata) {
            $ilkHata = if ($r) { (@($r.ChildNodes | Where-Object { $_.NodeType -eq 'Element' } | ForEach-Object { '{0}={1}' -f $_.LocalName, $_.InnerText.Trim() }) -join '; ') } else { 'GetDocumnetDataResult yok' }
            if ($ilkHata.Length -gt 300) { $ilkHata = $ilkHata.Substring(0, 300) + '...' }
        }
    }
    if ($tekTek) { Write-Log "Servis e-Arşiv: $tekTek belge GetDocumnetData ile istendi; alınamayan: $bos$(if ($ilkHata) { " (ilk yanıt: $ilkHata)" })" }
    return @{ Sayi = $sayi; Bos = $bos; Toplam = $uuidler.Count }
}

# Servisten ceker, faturalari ZIP olarak dondurur (FileInfo). Fatura yoksa $null.
function Invoke-ServisCekim([string]$Ek = '') {
    $bugun = (Get-Date).Date
    $geriGun = [int](Get-ServisAyar 'GeriGun' 10)
    if ($geriGun -lt 0) { $geriGun = 0 }
    $bas = $bugun.AddDays(-$geriGun)
    $durum = Read-ServisDurum
    # Bilgisayar birkac gun kapali kaldiysa son basarili cekimden itibaren tara (en fazla 92 gun geriye)
    if ($durum.SonBasarili -and $durum.SonBasarili.Date.AddDays(-1) -lt $bas) { $bas = $durum.SonBasarili.Date.AddDays(-1) }
    if ($bas -lt $bugun.AddDays(-92)) { $bas = $bugun.AddDays(-92) }

    $yonler = @(([string](Get-ServisAyar 'Yon' '')).Split(',') | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ })
    if (-not $yonler.Count) { $yonler = @('') }

    $calisma = Join-Path $dir.Gecici ('servis_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $kok = Join-Path $calisma 'icerik'
    $zipYolu = Join-Path $calisma ('servis_{0}{1}.zip' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $Ek)
    $sayi = 0; $bos = 0; $earsivYazi = ''
    $oturum = Connect-Servis
    try {
        foreach ($yon in $yonler) {
            $klasor = switch ($yon) { 'IN' { 'servis_gelen' } 'OUT' { 'servis_giden' } '' { 'servis' } default { 'servis_' + $yon.ToLowerInvariant() } }
            $hedef = Join-Path $kok $klasor
            New-Item -ItemType Directory -Force -Path $hedef | Out-Null
            $liste = New-Object System.Collections.Generic.List[object]
            for ($g = $bas; $g -le $bugun; $g = $g.AddDays(1)) {
                Get-ServisFaturalari $oturum $g $g.AddDays(1).AddSeconds(-1) $yon $liste
            }
            $gorulen = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            $eksik = New-Object System.Collections.Generic.List[string]
            foreach ($f in $liste) {
                $uuidNode = $f.SelectSingleNode("*[local-name()='UUID']")
                $uuid = if ($uuidNode) { $uuidNode.InnerText.Trim() } else { $null }
                if (-not $uuid -or -not $gorulen.Add($uuid)) { continue }
                $b64 = $f.SelectSingleNode("*[local-name()='CONTENT']")
                if ($null -eq $b64 -or -not $b64.InnerText.Trim()) {
                    if (-not $eksik.Count) {
                        $alanlar = (@($f.ChildNodes | Where-Object { $_.NodeType -eq 'Element' } | ForEach-Object { '{0}({1})' -f $_.LocalName, $_.InnerText.Length }) -join ', ')
                        Write-Log "Servis: içeriksiz fatura örneği, alanlar (uzunluk): $alanlar" 'UYARI'
                    }
                    $eksik.Add($uuid); continue
                }
                $bayt = [Convert]::FromBase64String($b64.InnerText.Trim())
                $idNode = $f.SelectSingleNode("*[local-name()='ID']")
                $ad = if ($idNode -and $idNode.InnerText.Trim()) { $idNode.InnerText.Trim() } else { $uuid }
                $ad = ($ad -replace '[^\w\-]', '_')
                # CONTENT bazen ZIP'lenmis gelir ("PK" ile baslar): ZIP olarak birakilir, Expand-ZipDeep acar
                $uzanti = if ($bayt.Length -ge 2 -and $bayt[0] -eq 0x50 -and $bayt[1] -eq 0x4B) { '.zip' } else { '.xml' }
                $dosya = Join-Path $hedef ($ad + $uzanti)
                if (Test-Path -LiteralPath $dosya) { $dosya = Join-Path $hedef ($ad + '_' + $uuid + $uzanti) }
                [IO.File]::WriteAllBytes($dosya, $bayt)
                $sayi++
            }
            # GetInvoice icerik (CONTENT) dondurmediyse: ICE dokumani 4.9 GetInvoice_XML_List ile UUID'lere gore XML'i cek (20'serli)
            for ($i = 0; $i -lt $eksik.Count; $i += 20) {
                $grup = @($eksik[$i..([math]::Min($i + 19, $eksik.Count - 1))])
                $ettn = ($grup | ForEach-Object { '<string>' + [Security.SecurityElement]::Escape($_) + '</string>' }) -join ''
                $govde = '<GetInvoice_XML_List xmlns="http://tempuri.org/"><getInvoice_ETTN_List><OTURUM/><ETTNs>' + $ettn + '</ETTNs></getInvoice_ETTN_List></GetInvoice_XML_List>'
                $c = Send-Soap 'GetInvoice_XML_List' (New-SoapZarf $govde $oturum)
                $sonuc = Find-Yerel $c 'GetInvoice_XML_ListResult'
                $xmller = if ($sonuc) { @($sonuc.SelectNodes("*[local-name()='string']")) } else { @() }
                if ($i -eq 0) {
                    $yanitAlan = if ($sonuc) { (@($sonuc.ChildNodes | Where-Object { $_.NodeType -eq 'Element' } | ForEach-Object { $_.LocalName } | Select-Object -Unique) -join ', ') } else { 'GetInvoice_XML_ListResult yok' }
                    Write-Log "Servis: GetInvoice_XML_List ilk grup: $($grup.Count) UUID istendi, $($xmller.Count) XML döndü (yanıt alanları: $yanitAlan)"
                }
                $k = 0
                foreach ($xn in $xmller) {
                    $txt = $xn.InnerText.Trim()
                    if (-not $txt) { continue }
                    $ad = if ($txt -match '<cbc:UUID[^>]*>\s*([0-9A-Fa-f\-]{36})\s*<') { $Matches[1] } else { 'xml_{0}_{1}' -f $i, $k }
                    $k++
                    [IO.File]::WriteAllText((Join-Path $hedef ($ad + '.xml')), $txt, $UTF8)
                    $sayi++
                }
                $bos += ($grup.Count - $k)
            }
        }
        # e-Arsiv (Servis.EArsiv = true): giden e-Arsiv faturalari ayri metotla, servis_earsiv klasorune
        if (Test-Evet (Get-ServisAyar 'EArsiv' $false)) {
            try {
                $ea = Get-ServisEArsiv $oturum $bas $bugun (Join-Path $kok 'servis_earsiv')
                $sayi += $ea.Sayi; $bos += $ea.Bos
                $earsivYazi = " (e-Arşiv: $($ea.Sayi))"
                if (-not $ea.Toplam) { Write-Log "Servis$($script:hesapEtiket) e-Arşiv: taranan aralıkta hiç e-Arşiv belgesi dönmedi. Bu dönemde e-Arşiv kesildiyse yöntem bu hesapta çalışmıyor olabilir." 'UYARI' }
            } catch {
                # e-Arsiv hatasi e-Fatura cekimini bozmasin; son GeriGun gun her gun yeniden tarandigi icin sonra yakalanir
                $script:hataVar = $true
                $earsivYazi = ' (e-Arşiv: HATA)'
                Write-Log "HATA Servis$($script:hesapEtiket) e-Arşiv: $($_.Exception.Message)" 'HATA'
            }
        }
    } catch {
        if (Test-Path -LiteralPath $calisma) { Remove-Item -LiteralPath $calisma -Recurse -Force -ErrorAction SilentlyContinue }
        throw
    } finally {
        Disconnect-Servis $oturum
    }

    $aralik = '{0} - {1}' -f $bas.ToString('dd.MM.yyyy'), $bugun.ToString('dd.MM.yyyy')
    $yonYazi = if ($yonler[0]) { ', yön: ' + ($yonler -join '+') } else { '' }
    if ($bos) { Write-Log "Servis: $bos faturanın XML içeriği alınamadı, atlandı." 'UYARI' }
    if (-not $sayi -and $bos) {
        Remove-Item -LiteralPath $calisma -Recurse -Force -ErrorAction SilentlyContinue
        throw "Servis: $bos faturanın hiçbirinin içeriği gelmedi; gün başarılı sayılmadı (Servis.HeaderOnly ayarını ve yanıt alanlarını kontrol edin)."
    }
    if (-not $sayi) {
        Remove-Item -LiteralPath $calisma -Recurse -Force -ErrorAction SilentlyContinue
        Write-Log "Servis$($script:hesapEtiket): $aralik tarandı$yonYazi, fatura yok$earsivYazi."
        return $null
    }
    [IO.Compression.ZipFile]::CreateFromDirectory($kok, $zipYolu)
    Remove-Item -LiteralPath $kok -Recurse -Force
    Write-Log "Servis$($script:hesapEtiket): $aralik tarandı$yonYazi, $sayi fatura indirildi$earsivYazi."
    if ($Deneme) { return Get-Item -LiteralPath $zipYolu }      # Deneme: Gelen'e konmaz, sonra silinir
    $gelenYolu = Join-Path $dir.Gelen ([IO.Path]::GetFileName($zipYolu))
    Move-Item -LiteralPath $zipYolu -Destination $gelenYolu
    Remove-Item -LiteralPath $calisma -Recurse -Force -ErrorAction SilentlyContinue
    return Get-Item -LiteralPath $gelenYolu
}

# ---------------------------------------------------------------- saklama suresi temizligi
# Sadece programin kendi tasidigi dosyalari siler: adi "yyyyMMdd_HHmmss_" ile baslayanlar.
# Yas, bu onekteki islenme zamanina gore hesaplanir (dosyanin kopyalanma tarihine gore degil).
function Remove-OldOutputs([string]$Klasor, [int]$Gun, [string]$Ad) {
    if ($Gun -le 0) { return }
    $sinir = (Get-Date).AddDays(-$Gun)
    $silinen = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $Klasor -File)) {
        if (-not ($f.Name -match '^(\d{8}_\d{6})_')) { continue }
        $zaman = [datetime]::MinValue
        if (-not [datetime]::TryParseExact($Matches[1], 'yyyyMMdd_HHmmss', $INV, [Globalization.DateTimeStyles]::None, [ref]$zaman)) { continue }
        if ($zaman -ge $sinir) { continue }
        if ($Deneme) { Write-Log "[DENEME] ${Ad}: $($f.Name) silinecekti ($Gun günden eski)"; continue }
        try { Remove-Item -LiteralPath $f.FullName -Force; $silinen++ }
        catch { Write-Log "${Ad} temizliği: $($f.Name) silinemedi - $($_.Exception.Message)" 'UYARI' }
    }
    if ($silinen) { Write-Log "${Ad} temizliği: $silinen dosya silindi ($Gun günden eski)" }
}

# Yarida kalmis calismalardan kalan gecici klasorler (1 gunden eski)
function Clear-TempLeftovers {
    if ($Deneme) { return }
    foreach ($d in @(Get-ChildItem -LiteralPath $dir.Gecici -Directory)) {
        if ($d.LastWriteTime -lt (Get-Date).AddDays(-1)) { Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# ---------------------------------------------------------------- ana akis
$kilitYolu = Join-Path $dir.Gecici '.calisiyor.kilit'
try { $kilit = [IO.File]::Open($kilitYolu, 'OpenOrCreate', 'ReadWrite', 'None') }
catch { Write-Host 'Başka bir aktarım zaten çalışıyor, çıkılıyor.'; exit 0 }

$hataVar = $false
try {
    try {
        Remove-OldOutputs $dir.Islenen $islenenGun 'Islenen'
        Remove-OldOutputs $dir.Hatali  $hataliGun  'Hatali'
        Clear-TempLeftovers
    } catch { Write-Log "Temizlik sırasında hata (aktarım devam ediyor): $($_.Exception.Message)" 'UYARI' }

    $zipler =@(Get-ChildItem -LiteralPath $dir.Gelen -File | Where-Object { $_.Extension -eq '.zip' } | Sort-Object LastWriteTime)
    $hazir = @($zipler | Where-Object { Test-FileReady $_ })
    if ($zipler.Count -gt $hazir.Count) { Write-Host "$($zipler.Count - $hazir.Count) ZIP henüz kopyalanıyor, sonraki turda alınacak." }

    # Web servisi: gunde bir kez (ya da -ServisSimdi ile hemen). Cekilen ZIP bu turda islenir.
    $servisZiplar = @(); $servisDenendi = $false
    if ($ServisSimdi -and -not $servisAktif) { Write-Host 'Servis kapalı: ayarlar.json içinde "Servis" -> "Aktif": true yapın.' }
    if (Test-ServisZamani) {
        $servisDenendi = $true
        $sd = Read-ServisDurum
        if (-not $Deneme) { $sd.SonDeneme = Get-Date; Save-ServisDurum $sd }
        $hepsiTamam = $true
        foreach ($h in @(Get-ServisHesaplari)) {
            $script:hesapAyar = $h.Ayar; $script:hesapEtiket = $h.Etiket
            try {
                $z = Invoke-ServisCekim $h.Ek
                if ($z) { $servisZiplar += $z }
            } catch {
                $hataVar = $true; $hepsiTamam = $false
                Write-Log "HATA Servis$($h.Etiket): $($_.Exception.Message)" 'HATA'
            }
        }
        $script:hesapAyar = $null; $script:hesapEtiket = ''
        # Tum hesaplar cekildiyse gun basarili; biri bile basarisizsa 1 saat sonra hepsi yeniden denenir (tabloda olanlar UUID ile atlanir)
        if (-not $Deneme -and $hepsiTamam) { $sd.SonBasarili = Get-Date; Save-ServisDurum $sd }
    }
    if ($servisZiplar.Count) { $hazir += $servisZiplar }
    if (-not $hazir.Count) {
        if (-not $servisDenendi) { Write-Host 'İşlenecek ZIP yok.' }
        if ($hataVar) { exit 1 }
        return
    }

    $conn = $null; $schema = $null
    try {
        $conn = New-SqlConnection
        $schema = Get-TargetSchema $conn
        if (-not $schema.ContainsKey('UUID')) { throw "Tabloda UUID kolonu yok; çift kayıt kontrolü için gerekli." }
        $eksik = @($KOLONLAR | Where-Object { -not $schema.ContainsKey($_.Ad) } | ForEach-Object { $_.Ad })
        if ($eksik.Count) { Write-Log ("Tabloda olmayan kolonlar yazılmayacak: " + ($eksik -join ', ')) 'UYARI' }
    } catch {
        Write-Log "SQL bağlantısı / tablo hatası: $($_.Exception.Message)" 'HATA'
        exit 2
    }

    foreach ($z in $hazir) {
        try { Invoke-Zip $z $conn $schema }
        catch {
            $hataVar = $true
            Write-Log "HATA $($z.Name): $($_.Exception.Message)" 'HATA'
            if (-not $Deneme -and (Test-Path -LiteralPath $z.FullName)) {
                $h = Join-Path $dir.Hatali ('{0}_{1}' -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $z.Name)
                Move-Item -LiteralPath $z.FullName -Destination $h
                Set-Content -LiteralPath ($h + '.hata.txt') -Value $_.Exception.Message -Encoding UTF8
            }
        }
    }
    if ($conn) { $conn.Close() }
} finally {
    # Deneme modunda servisten cekilen ZIP Gecici'de kalir; burada silinir
    if ($Deneme -and $servisZip -and $servisZip.Directory.Parent.FullName -eq (Get-Item -LiteralPath $dir.Gecici).FullName) {
        Remove-Item -LiteralPath $servisZip.DirectoryName -Recurse -Force -ErrorAction SilentlyContinue
    }
    $kilit.Close()
    Remove-Item -LiteralPath $kilitYolu -Force -ErrorAction SilentlyContinue
}
if ($hataVar) { exit 1 }
