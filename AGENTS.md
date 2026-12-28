# GokturkConnect çalışma kuralları

- Arayüz SwiftUI/AppKit, iletişim katmanı sabitlenmiş NectarLink Rust çekirdeğidir.
  Resmî Android uygulamasıyla ve mevcut protokolle uyumluluğu koru.
- Her büyük değişiklikte (yeni özellik, önemli düzeltme, uyumluluk veya dağıtım
  değişikliği) aynı commit içinde `version.txt` başına yeni bir sürüm ekle.
  Önceki sürümleri ve yayımlanmış notları koru. Birlikte yayımlanacak değişiklikleri
  tek bir sürüm altında topla. Sadece belge veya biçim değişiklikleri sürüm gerektirmez.
- Başlık `## 0.3.0 (3)` biçimindedir. SemVer numarasını değişikliğe göre artır:
  uyumsuz değişiklikte major, özellikte minor, düzeltmede patch. Parantezdeki
  tam sayı her sürümde bir artar. Altına Türkçe, kullanıcı odaklı Markdown
  maddeleriyle değişiklikleri, bilinen kısıtları ve gerekiyorsa kurulum adımlarını yaz.
  Doğrulanmamış cihaz davranışını çalışıyor diye belirtme. README ve sürüm
  notlarında doğrudan özelliği anlat. Kimin geliştirdiğini veya test ettiğini
  yazma; teknik test sonuçlarını `PROGRESS.md` içinde tut.
- Sürümün kaynağı `version.txt` dosyasıdır. `python3 scripts/version.py`
  ile doğrula. `bash scripts/test.sh` ve `ARCHS='arm64 x86_64' bash scripts/package.sh`
  çalıştır, sonuçları `PROGRESS.md` dosyasına kaydet. Donanım testlerini ayrıca belirt.
- `main` dalına gönderilen yeni sürüm, kontroller başarılı olunca GitHub Actions
  tarafından `vX.Y.Z` etiketiyle yayımlanır. Elle etiket oluşturma, var olan
  sürümün dosyalarını değiştirme. Kimlik bilgilerini ve kişisel verileri depoya ekleme.
