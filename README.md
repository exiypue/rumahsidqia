# Sistem informasi rumah kos

Situs statis dengan Supabase sebagai database, login, dan penyimpanan foto.

| Peran | Akses |
|---|---|
| Umum | Foto, lokasi, tipe kamar, harga, kamar kosong dan terisi |
| Penghuni | Tanpa akun. Cek tagihan dan kirim bukti bayar dengan nama, kamar, dan kode 3 angka |
| Penjaga | Status kamar dan daftar kamar yang perlu dibersihkan |
| Admin kos | Kamar, penghuni, pembayaran, dan keuangan khusus kosnya |
| Pemilik | Semua, termasuk verifikasi pembayaran dan keuangan |

- `situs/`: folder yang ditayangkan di Cloudflare Pages, tanpa proses build
- `database.sql`: dijalankan sekali di SQL Editor Supabase
- `admin-kos.sql`: dijalankan setelahnya, untuk admin, rekening, dan kontak per kos
- `PANDUAN.html`: langkah pemasangan

`situs/config.js` hanya boleh berisi Project URL dan Publishable key. Jangan masukkan Secret key.
Selama masih kosong, situs berjalan dalam mode contoh.
