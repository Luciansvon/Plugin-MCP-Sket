# Unduhan otomatis Etalase Bima

## Rilis satu plugin
1. Build RBZ dan beri nama dengan pola yang sama seperti paket plugin sebelumnya, tetapi dengan versi baru.
2. Hitung SHA-256 dari **RBZ yang akan diunggah** (PowerShell: `Get-FileHash ./BOM-Workshop-0.2.2.rbz -Algorithm SHA256`; pakai huruf kecil pada JSON).
3. Buat draft Release di **Luciansvon/Plugin-MCP-Sket** dengan tag unik yang menunjuk commit setelah workflow masuk ke branch default, misalnya `bom-workshop-v0.2.2`. Unggah RBZ dan berkas `etalase-release.json` berikut sebelum menekan **Publish release**.

```json
{
  "schema": 1,
  "plugins": [
    {
      "id": "bom-workshop",
      "version": "0.2.2",
      "asset": "BOM-Workshop-0.2.2.rbz",
      "sha256": "ISI_SHA256_64_DIGIT_HURUF_KECIL"
    }
  ]
}
```

Boleh isi lebih dari satu plugin di array `plugins`. Tag bundle tidak dipakai sebagai versi plugin. Kartu yang tidak tercantum tetap memakai rilisnya sendiri. Jangan mengganti isi RBZ pada versi yang sudah terbit. Jika workflow lain yang memublikasikan rilis memakai `GITHUB_TOKEN`, panggil workflow ini dengan `workflow_dispatch` pada langkah akhir; event dari token tersebut umumnya tidak memicu workflow baru.

## Aktifkan sekali
- Masukkan folder `etalase/` dan `.github/workflows/etalase-downloads.yml` ke branch default repo rilis.
- Buat project **Cloudflare Pages Direct Upload** dengan production branch `main`. Jika wizard meminta upload pertama, unggah folder `etalase/dist`; halaman status belum ada sampai deploy workflow pertama.
- Di Settings → Secrets and variables → Actions, buat variables `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_PAGES_PROJECT`, `ETALASE_PUBLIC_URL` (alamat dasar HTTPS), dan secret `CLOUDFLARE_API_TOKEN` dengan izin **Pages Edit** pada akun Cloudflare tersebut. Jangan simpan token di repo.
- Jalankan **Sinkronkan unduhan Etalase → Run workflow** dengan opsi `bootstrap` untuk deploy pertama saja. Setelah itu, rilis stabil yang dipublikasikan memicu build dan deploy tanpa edit kartu; periksa hasil di Actions. Tanpa nama project Pages, workflow hanya memvalidasi/build dan tidak deploy.
- Jika hanya menambahkan aset setelah rilis sudah terbit, jalankan workflow manual. Rilis tanpa manifest, draft, dan prerelease diabaikan. Sket CNC tetap ditahan. Untuk menarik unduhan lain, ubah status kartu ke `held` dan hapus URL, hapus entri plugin dari manifest terkait bila ada, lalu jalankan workflow. Jangan menurunkan versi diam-diam.

## Uji lokal
```sh
node --test etalase/scripts/sync-releases.test.mjs
node etalase/scripts/build-catalog.mjs --check --test
```

Jalankan sinkronisasi di checkout sementara karena perintah itu menulis katalog hasil build dan status publik:
```sh
node etalase/scripts/sync-releases.mjs
node etalase/scripts/build-catalog.mjs
```
