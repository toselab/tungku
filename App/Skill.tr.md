---
name: {skill}
description: Bu Mac’teki yerel geliştirme sitelerini, web sunucusunu, veritabanlarını, önbellekleri ve dil sürümlerini {app} ile çalıştırır ve yönetir. Bir proje klasörü https .local adresinde sunulacaksa, bir veritabanı, PHP, Node.js ya da başka bir dil sürümü gerekiyorsa, bir servis başlatılacak ya da durdurulacaksa veya yerel bir site yanıt vermiyor ve günlüğüne bakmak gerekiyorsa kullanın.
metadata:
  version: "{version}"
  language: "{language}"
  written-by: "{app} {version}, her açılışta yeniden yazılır"
---

# {app} {version}

{app}, bu Mac’teki proje klasörlerini `https://<name>.local` adresinde site olarak sunar ve bunların kullandığı web sunucusunu, veritabanlarını, önbellekleri ve dil sürümlerini çalıştırır.

Bu dosya Türkçedir (`{language}`) ve {app} {version} sürümüne aittir. {app} bu dosyayı her açılışta yeniden yazar, bu yüzden burada yapılan bir değişiklik kaybolur. Kendi sürümünüzü saklamak için bu klasörü başka bir adla kopyalayın ve kopyadaki `name` değerini değiştirin.

## {app} uygulamasına nasıl ulaşılır

- `{command}` MCP sunucusu bağlıysa onun araçlarını kullanın: `status`, `start`, `stop`, `logs`, `databases`, `database_create`, `site_add`, `site_new`, `install`.
- Bağlı değilse `{command}` komutunu kullanın. Kabuk komutu bulamazsa yolu `"{bin}/{command}"` olur (yolda boşluk var: tırnakları koruyun).
- `{command} check`, `{command} list` ve `{command} help` uygulama açık olmadan çalışır. Geri kalan her şeyi çalışan uygulama yanıtlar: "{app} is not running" yanıtı gelirse kişiden {app} uygulamasını açmasını isteyin.
- Kişinin bütün bunlar hakkında okuduğu kaynak, web sunucusu çalışırken `{guide}` adresindeki kılavuzdur.
- Kişiye onun yazdığı dilde yanıt verin. Komutlar, araçlar ve `status` komutunun yazdırdığı adlar olduğu gibi, İngilizce kalır.

## Kurallar

1. Bir şeyi değiştirmeden önce bakın: `status` siteleri adresleri ve klasörleriyle, servisleri de portları ve çalışıp çalışmadıklarıyla listeler. Bir siteyi ya da servisi `status` komutunun yazdırdığı gibi adlandırın, örneğin `mysql-8.4`.
2. Kişi adına asla hiçbir şeyi kaldırmayın ve uygulamadan asla çıkmayın: `site remove`, `remove`, `update` ve `quit` yalnızca kişi bu konuşmada tam olarak bunu istediyse çalıştırılır.
3. Her yüklemede {app} penceresinde kişiye her seferinde sorulur ve kişi hayır diyebilir. Aynı program için iki kez sormayın; neyin reddedildiğini söyleyin.
4. Bir ret, {app} uygulamasının Ayarlar bölümünde Terminal ve Ajanlar altındaki bir anahtarı gösterir. Kişiye hangi anahtar olduğunu söyleyin; aynı sonuca başka bir yoldan ulaşmayın.
5. {app} uygulamasının veri klasörüne (sunucu yapılandırması, sertifikalar, veritabanı dosyaları) yazmayın: {app} bu dosyaları yeniden yazar. Bir site `site` komutlarıyla ve projenin kendi `.env` dosyası üzerinden değiştirilir.
6. Buradaki hiçbir şey `sudo` gerektirmez. Kişi istemedikçe, {app} uygulamasının sunduğu bir proje için Homebrew ya da Docker ile ikinci bir web sunucusu, veritabanı veya dil yüklemeyin.
7. Bir site yalnızca bu Mac’te yanıt verir. Ağda paylaşma ve herkese açık bağlantı penceredeki anahtarlardır ve onları yalnızca kişi açar.

## Bilinmesi gerekenler

- Bir site, `.env` dosyasının portlarıyla andığı servislerle birlikte başlatılır. Başlatılmamış bir site, durdurulduğunu söyleyen bir sayfayla 503 yanıtı verir: siteyi `{command} start <site>` ile başlatın; web sunucusunun yeniden başlatılması gerekmez.
- Bir sitenin kendi komutları (bir geliştirme sunucusu, bir kuyruk işçisi) yalnızca site başlatılmışken çalışır.
- Her site, {app} uygulamasının sertifikasıyla HTTPS üzerinden sunulur. Bu Mac’teki bir tarayıcıda çıkan sertifika uyarısı, kişinin sertifikaya henüz güvenmediği anlamına gelir: `{command} check` bunu bildirir ve kişi sertifikaya pencereden güvenir.
- PHP sürümü site başına seçilir: proje klasöründe `{command} use php <line>`.
- Bir sitenin gönderdiği e-postalar yakalanır ve asla bu Mac’ten çıkmaz: `{command} mail` onları açar.
- `{command} site setup <site>`, paketleri yükler ve klonlanmış bir projenin hâlâ ihtiyaç duyduğu şeyleri derler.

## Sık yapılan işler

| İş | Adımlar |
|---|---|
| Bu projeyi sun | `site add <folder> [name]`, ardından adresi için `status`, ardından `open <site>` |
| Yeni bir proje başlat | `site new <framework> <name>` onu projeler klasöründe oluşturur, adresini ve klasörünü yazdırır; `site new` tek başına framework’lerin adlarını yazdırır |
| Site yanıt vermiyor | `status`; durdurulmuşsa `start <site>`; `logs <site>`; kullandığı servisin `logs` çıktısı; `check` |
| Projenin bir veritabanına ihtiyacı var | `db list`; `db create <name> [server]`; ardından adı ve `status` çıktısındaki sunucu portunu projenin `.env` dosyasına yazın |
| Bir dil ya da sunucu eksik | `install <name> [line]`, örneğin `install php 8.4`; kişiye sorulur |
| Bir site için başka bir PHP sürümü | klasöründe `use php <line>` |

## {app} {version} komutları

```
{commands}
```
