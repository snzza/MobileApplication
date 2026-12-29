# Task Week 12 — Flutter Chat (Materi 10)

Tugas Pertemuan 12 Pemrograman Mobile (KB1185). Aplikasi ini lanjutan
dari Task Week 11 (aplikasi terhubung ke Notification API), yang
sebelumnya dikembangkan dari backend Task Week 10. Di pertemuan ini
aplikasinya ditambah fitur chat ala WhatsApp.

Repo sebelumnya: https://github.com/snzza/TaskWeek11-MobileApplication

Login tetap memakai Firebase Auth seperti Week 11, data disimpan di
MySQL lewat backend `notification_api` (Flask). Dashboard, kotak masuk
notifikasi, dan profil dari Week 11 tetap dipakai, sekarang ditambah
daftar chat, ruang chat, dan grup.

## Identitas Mahasiswa

- Nama: Rico Adi Pratama
- NIM: 1124160054
- Program Studi: Teknik Informatika
- Kelas: Software Engineering 2

## Fitur

- Dashboard: sapaan, kartu Chat, statistik, aktivitas terbaru, aksi cepat
- Daftar chat, pencarian, pilih kontak, ruang chat
- Centang ✓ / ✓✓ / ✓✓ biru, status Online / terakhir dilihat, tombol telepon
- Notifikasi FCM saat ada pesan baru
- Kotak masuk notifikasi dan profil (dari Week 11)

## Latihan

| Latihan | Isi | File utama |
| --- | --- | --- |
| A | Sisa karakter tampil jika tinggal < 100 | `lib/widgets/chat_widgets.dart` (`buildSisaKarakter`) |
| B | Hapus pesan (pengirim saja, maksimal 1 jam) | `lib/screens/chat_room_screen.dart` |
| C | "sedang mengetik..." | `lib/screens/chat_room_screen.dart` |
| D | Grup: buat grup, nama pengirim, daftar anggota | `lib/screens/new_group_screen.dart` |
| E | Kirim gambar dari galeri/kamera (multipart, maks. 5 MB) | `lib/api/api_service.dart` (`sendImage`), `ChatImage` |
| F | WebSocket: event seketika, polling jadi cadangan | `lib/realtime_service.dart` |

Backend latihan ada di `routes/chat_api.py`, `realtime.py`, dan `schema_latihan_chat.sql`.

## Cara menjalankan

1. Backend (folder `notification_api`):
   1. Nyalakan MySQL, lalu jalankan `schema.sql`, `seed.sql` (opsional), `schema_chat.sql`,
      dan `schema_latihan_chat.sql` secara berurutan.
   2. Salin `.env.example` menjadi `.env`, isi `ADMIN_API_KEY`, dan siapkan `service-account.json`.
   3. `pip install -r requirements.txt`, lalu `python app.py`.
2. Aplikasi:
   ```bash
   flutter pub get
   flutter run
   ```
   Untuk HP fisik di WiFi yang sama:
   `flutter run --dart-define=API_BASE_URL=http://IP-LAPTOP:5000/api`

`google-services.json` diletakkan di `android/app/` (package `com.example.flutter_notes`).

## Pengujian

```bash
flutter analyze
flutter test
```

Screenshot ada di folder `screenshot/`. Lawan chat di screenshot adalah user contoh dari
`seed.sql`; balasan dan status mengetiknya dikirim lewat API saat pengujian.
