## v1.3.1
- `GetInvoice` isteği ICE e-Fatura Web Servis Dokümanı'na uyduruldu: `LIMIT`, `START_DATE`, `END_DATE`, `READ_INCLUDED`, `PROCESSED_INCLUDED` için `...Specified=true` bayrakları eklendi (yoksa servis tarih/limit filtresini yok sayabilir), `HEADER_ONLY` = `H`.
- Varsayılan servis adresi `https://integration.iceteknoloji.com.tr/integration.asmx`.

## v1.3.0 (bu pakete dahil)
- Faturaları ICE web servisinden günde bir kez otomatik çekme (`Servis` ayarları, `Servisten_Cek.bat`, `-ServisSimdi`).

> Servis çekimi gerçek servise karşı henüz denenmedi: önce `Servisten_Cek.bat -Deneme` ile kontrol edin. İndirdiğiniz ZIP'te sağ tık → Özellikler → "Engellemeyi kaldır".
