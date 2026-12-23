---
name: {skill}
description: Menjalankan dan mengelola situs pengembangan lokal, server web, database, cache, dan versi bahasa di Mac ini dengan {app}. Gunakan saat folder proyek perlu dilayani di alamat https .local, butuh database, PHP, Node.js, atau versi bahasa lain, saat layanan harus dimulai atau dihentikan, atau saat situs lokal tidak merespons dan log-nya diperlukan.
metadata:
  version: "{version}"
  language: "{language}"
  written-by: "{app} {version}, ditulis ulang setiap kali dibuka"
---

# {app} {version}

{app} melayani folder proyek di Mac ini sebagai situs di `https://<name>.local` dan menjalankan server web, database, cache, dan versi bahasa yang digunakannya.

File ini dalam bahasa Indonesia (`{language}`) dan milik {app} {version}. {app} menulisnya ulang setiap kali dibuka, jadi perubahan di sini akan hilang. Untuk menyimpan versi Anda sendiri, salin folder ini dengan nama lain dan ubah `name` di salinannya.

## Cara menjangkau {app}

- Jika server MCP `{command}` terhubung, gunakan tool-nya: `status`, `start`, `stop`, `logs`, `databases`, `database_create`, `site_add`, `site_new`, `install`.
- Jika tidak, gunakan perintah `{command}`. Jika shell tidak menemukannya, perintah itu ada di `"{bin}/{command}"` (path-nya berisi spasi: pertahankan tanda kutipnya).
- `{command} check`, `{command} list`, dan `{command} help` berfungsi tanpa app. Semua yang lain dijawab oleh app yang sedang berjalan: saat muncul "{app} is not running", minta orang tersebut membuka {app}.
- Yang dibaca orang tentang semua ini adalah panduan, `{guide}`, selama server web berjalan.
- Jawab orang tersebut dalam bahasa yang ia gunakan. Perintah, tool, dan nama yang dicetak `status` tetap apa adanya, dalam bahasa Inggris.

## Aturan

1. Periksa dulu sebelum mengubah apa pun: `status` mencantumkan situs beserta alamat dan foldernya, serta layanan beserta port-nya dan apakah masing-masing berjalan. Sebut situs atau layanan persis seperti yang dicetak `status`, misalnya `mysql-8.4`.
2. Jangan pernah menghapus apa pun dan jangan pernah menutup app atas nama orang tersebut: `site remove`, `remove`, `update`, dan `quit` hanya dijalankan jika orang tersebut meminta persis hal itu dalam percakapan ini.
3. Setiap instalasi meminta persetujuan orang tersebut di jendela {app} setiap kali, dan ia boleh menolak. Jangan meminta dua kali untuk program yang sama; sampaikan apa yang ditolak.
4. Penolakan menyebut sebuah sakelar di Pengaturan {app}, di bawah Terminal & Agen. Beri tahu orang tersebut sakelar mana; jangan mencapai tujuan yang sama dengan cara lain.
5. Jangan menulis ke folder data {app} (konfigurasi server, sertifikat, file database): {app} menulis ulang file-file itu. Situs diubah dengan perintah `site` dan melalui `.env` milik proyek itu sendiri.
6. Tidak ada di sini yang memerlukan `sudo`. Jangan menginstal server web, database, atau bahasa kedua dengan Homebrew atau Docker untuk proyek yang dilayani {app}, kecuali orang tersebut memintanya.
7. Situs hanya merespons di Mac ini. Membagikannya di jaringan dan tautan publik adalah sakelar di jendela, dan hanya orang tersebut yang menyalakannya.

## Yang perlu diketahui

- Situs dimulai bersama layanan yang disebut `.env`-nya melalui port-nya. Situs yang belum dimulai menjawab 503 dengan halaman yang menyatakan situs itu berhenti: mulai situs dengan `{command} start <site>`; server web tidak perlu dimulai ulang.
- Perintah milik situs sendiri (server pengembangan, Queue worker) hanya berjalan selama situs dimulai.
- Setiap situs memakai HTTPS dengan sertifikat {app}. Peringatan sertifikat di browser di Mac ini berarti orang tersebut belum memercayainya: `{command} check` menyebutkannya, dan orang tersebut memercayainya di jendela.
- Versi PHP dipilih per situs: `{command} use php <line>` di folder proyek.
- Email yang dikirim situs ditangkap dan tidak pernah keluar dari Mac ini: `{command} mail` membukanya.
- `{command} site setup <site>` menginstal paket dan membangun apa yang masih diperlukan proyek hasil clone.

## Tugas umum

| Tugas | Langkah |
|---|---|
| Melayani proyek ini | `site add <folder> [name]`, lalu `status` untuk alamatnya, lalu `open <site>` |
| Memulai proyek baru | `site new <framework> <name>` membuatnya di folder proyek dan mencetak alamat serta foldernya; `site new` saja mencetak nama-nama framework |
| Situs tidak merespons | `status`; `start <site>` jika berhenti; `logs <site>`; `logs` layanan yang digunakannya; `check` |
| Proyek butuh database | `db list`; `db create <name> [server]`; lalu tulis nama dan port server dari `status` ke `.env` proyek |
| Bahasa atau server tidak ada | `install <name> [line]`, misalnya `install php 8.4`; orang tersebut akan ditanya |
| Versi PHP lain untuk satu situs | `use php <line>` di foldernya |

## Perintah {app} {version}

```
{commands}
```
