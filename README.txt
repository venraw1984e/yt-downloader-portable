================================================================
YT DOWNLOADER PORTABLE (macOS & Windows)
================================================================

Folder ini berisi aplikasi portable untuk mengunduh video MP4
atau audio MP3 dari YouTube dan Instagram hanya dengan menempel link.

ISI FOLDER
----------
1. YT Downloader.app      -> Aplikasi GUI native untuk macOS
                             (Universal: Apple Silicon & Intel)
2. YT Downloader.bat      -> Peluncur GUI untuk Windows 10/11
3. yt_downloader_win.ps1  -> Skrip antarmuka Windows (WinForms)
4. bin/                   -> Folder binary portable (otomatis terisi
                             bila alat belum terpasang di komputer)
5. src/                   -> Kode sumber aplikasi macOS & skrip build

PENYIAPAN ALAT OTOMATIS
-----------------------
- Saat aplikasi dibuka di komputer baru:
  * Jika yt-dlp dan ffmpeg SUDAH ADA (misalnya dari Homebrew di
    macOS, atau dari winget / C:\yt-dlp di Windows, atau di folder
    bin/), aplikasi TIDAK akan mengunduh apa pun dan langsung siap.
  * Jika salah satu atau keduanya BELUM ADA, aplikasi otomatis
    mengunduh hanya komponen yang belum ada ke folder "bin/" (atau
    AppData/Application Support jika folder aplikasi read-only):
      - macOS  : yt-dlp_macos (GitHub resmi yt-dlp) & build statis
                 ffmpeg/ffprobe (ffmpeg.martin-riedl.de) tanpa perlu
                 memasang Homebrew.
      - Windows: yt-dlp.exe (GitHub resmi yt-dlp) & ffmpeg-release-
                 essentials (gyan.dev) tanpa perlu winget.

CARA PAKAI DI macOS
-------------------
1. Klik dua kali "YT Downloader.app".
   (Jika macOS memblokir karena belum notarized, klik kanan -> Open)
2. Jika baru pertama kali di Mac kosong, tunggu proses pengunduhan
   alat otomatis selesai sampai status berubah menjadi hijau.
3. Tempel link YouTube atau Instagram (Reel/postingan) pada kolom
   "Link YouTube / Instagram:".
4. Pilih format:
   - Video MP4 (H.264 — Kompatibel Mac & Windows, maks 1080p)
   - Video Kualitas Terbaik (bisa 4K .webm/.mkv)
   - Audio Saja (MP3)
5. Klik "Download" (atau tekan Enter). Hasil tersimpan di Downloads.

CARA PAKAI DI WINDOWS
---------------------
1. Klik dua kali "YT Downloader.bat".
   (Jika muncul SmartScreen, klik "More info" -> "Run anyway")
2. Jika yt-dlp.exe / ffmpeg.exe belum ada di Windows, aplikasi akan
   mengunduhnya otomatis sekali saja.
3. Tempel link YouTube atau Instagram, pilih format, lalu klik "Download".

CATATAN PENTING
---------------
- Instagram: hanya Reel/postingan PUBLIK yang bisa diunduh. Akun
  privat atau konten yang meminta login akan gagal. File disimpan
  dengan nama "Instagram - <akun> - <id>.mp4".
- Jika Instagram membatasi unduhan, perbarui yt-dlp (hapus yt-dlp di
  folder bin/ lalu buka aplikasi lagi agar terunduh versi terbaru).
- Secara bawaan opsi playlist dimatikan (--no-playlist) agar link
  yang memuat "&list=" tidak mengunduh seluruh playlist sekaligus.
- Jika unduhan dibatalkan, klik Download lagi dengan link yang sama
  untuk melanjutkan file .part yang tertunda.
- Gunakan hanya untuk konten yang boleh kamu unduh (milik sendiri,
  berlisensi bebas, atau seizin pemiliknya).
================================================================
