# malscan-kvmnode

Pemeriksa **kesehatan server, malware, rootkit, dan ransomware** untuk node hypervisor **KVM** (Virtualizor, libvirt, dan sejenisnya) dalam satu skrip Bash, plus skrip untuk menjalankannya ke banyak node sekaligus lewat SSH.

**Default hanya-baca**: tidak ada berkas sistem yang diubah, dipindah, atau dihapus. Yang ditulis hanya laporan di `/opt/malscan-kvmnode/hasil/` dan (bila diminta) baseline/canary di `/var/lib/malscan-kvmnode/`.

Dibuat untuk node produksi yang sedang melayani banyak VPS: berjalan dengan prioritas terendah (`nice 19`, `ionice idle`), tidak membaca isi disk VM (hanya 64 KB awal untuk cek header), dan selesai sekitar 1 menit di node biasa.

## Daftar isi

- [Yang diperiksa](#yang-diperiksa)
- [Kebutuhan](#kebutuhan)
- [Pemasangan](#pemasangan)
- [Pemakaian](#pemakaian)
- [Banyak node sekaligus](#banyak-node-sekaligus)
- [Baseline dan canary](#baseline-dan-canary)
- [Jadwal otomatis](#jadwal-otomatis)
- [Membaca hasil](#membaca-hasil)
- [Konfigurasi](#konfigurasi)
- [Batasan](#batasan)

## Yang diperiksa

| # | Bagian | Isi pemeriksaan |
|---|---|---|
| 0 | **Kesehatan server** | beban CPU, RAM & swap, disk & inode penuh, filesystem jadi read-only, RAID software (mdadm) & hardware (storcli/perccli, ssacli), SMART (termasuk disk di belakang MegaRAID/PERC), error di log kernel (I/O disk, filesystem, memori ECC, machine check, OOM, lockup, reset kontroler), service gagal, sinkron NTP, kernel baru yang menunggu reboot, proses zombie, VM paused/tidak normal, libvirt mati, error & kecepatan kartu jaringan, bonding, tabel conntrack, suhu CPU, file descriptor |
| 1 | Akun & akses | user UID 0 selain root, user tanpa password, user non-sistem dengan shell, perubahan `passwd`/`shadow`/`sudoers`, sudo `NOPASSWD`, kunci SSH (`authorized_keys`, `authorized_keys2`, `command=`, `~/.ssh/rc`, `sshrc`), `AuthorizedKeysFile`/`AuthorizedKeysCommand` tidak standar, login SSH berhasil per IP & metode, root login pakai password |
| 2 | Proses | miner kripto (xmrig, kinsing, kdevtmpfsi, stratum, `rx/0`, alamat wallet Monero, …), proses yang menyamar jadi kernel thread (`[kworker]` palsu), program yang jalan dari `/tmp`, `/dev/shm`, `memfd`, folder tersembunyi, program yang sudah dihapus tapi masih jalan, reverse/bind shell (shell dengan stdin socket TCP, `/dev/tcp`, `bash -i`, gsocket, socat, `nc -e`), `LD_PRELOAD` di lingkungan proses, **proses tersembunyi** (ada di `/proc` tapi tidak di `ps`), CPU tinggi di luar proses VM |
| 3 | Jaringan | port listen oleh proses tak dikenal, koneksi keluar ke port pool miner, daftar koneksi keluar per proses, antarmuka promiscuous (sniffer), `/etc/hosts` yang membelokkan domain penting |
| 4 | Rootkit & kernel | `/etc/ld.so.preload`, **modul kernel tersembunyi** (ada di `/sys/module` tapi tidak di `lsmod`), modul bukan dari paket, nama modul rootkit dikenal (Diamorphine, Reptile, Suterusu, …), kernel tainted, berkas rootkit dikenal (termasuk `libkeyutils` palsu), berkas biasa di `/dev`, modul PAM bukan dari paket, `pam_exec`, **berkas yang disembunyikan** (folder sistem dibaca mentah dari disk lewat `xfs_db`/`debugfs` lalu dibandingkan dengan `ls`) |
| 5 | Persistence | cron (sistem, user, `at`), unit & drop-in systemd bukan dari paket, `rc.local`, skrip login (`profile`, `bashrc`), aturan udev dengan `RUN`, `modprobe install`, motd/autostart |
| 6 | Berkas | sisa miner (`config.json` xmrig, `SHA256SUMS` rilis xmrig), jejak pemasangan miner di riwayat shell, program ELF & skrip berbahaya di folder sementara, folder tersembunyi/bernama menyamar (`...`, `. `), program baru di folder sistem yang bukan dari paket, SUID/SGID bukan dari paket, berkas terkunci `chattr +i`, perkakas sistem (`ps`, `ss`, `ls`, …) yang diganti, riwayat shell dimatikan/dihapus, log kosong |
| 7 | Integritas paket | `rpm -Va` / `dpkg --verify`: isi program, pustaka, unit systemd, PAM, dan modul Python yang berubah dari paket aslinya |
| 8 | Panel/web | webshell PHP di Virtualizor/EMPS dan folder web (berkas ionCube resmi dilewati), PHP di `.ico`, user web yang menjalankan shell |
| 9 | **Ransomware** | catatan tebusan (nama + isi), berkas berekstensi ransomware (LockBit, Babyk, Akira, Royal, BlackCat, ESXiArgs, Play, Medusa, …), **header disk VM & backup** (qcow2, img/raw, gz, zst, tar, `.inf` Virtualizor) yang berubah jadi data acak, konfigurasi VM & berkas teks penting yang jadi biner, proses asing yang membuka disk VM, ledakan perubahan berkas, berkas canary, perkakas enkripsi yang sedang jalan |
| 10 | ClamAV | opsional (`--clamav`), bila `clamscan` terpasang |
| 11 | Baseline | semua port, unit, cron, kunci SSH, modul kernel, user, dan SUID yang **baru** sejak baseline |

## Kebutuhan

- Linux dengan `bash`, `coreutils`, `findutils`, `iproute2` (`ss`), `procps`, `util-linux`
- `python3` untuk pemeriksaan header disk VM (tanpa python3 bagian ini dilewati)
- `rpm` (RHEL/AlmaLinux/Rocky) atau `dpkg` (Debian/Ubuntu/Proxmox) untuk cek integritas paket
- Dijalankan sebagai root

Diuji di AlmaLinux 9 dengan Virtualizor KVM.

## Pemasangan

```bash
mkdir -p /opt/malscan-kvmnode
curl -fsSL -o /opt/malscan-kvmnode/malscan-kvmnode.sh \
  https://raw.githubusercontent.com/fahry2708/malscan-kvmnode/main/malscan-kvmnode.sh
chmod 700 /opt/malscan-kvmnode/malscan-kvmnode.sh
```

## Pemakaian

```bash
/opt/malscan-kvmnode/malscan-kvmnode.sh            # pindai lengkap
/opt/malscan-kvmnode/malscan-kvmnode.sh --cepat    # tanpa rpm -Va & SUID seluruh disk
/opt/malscan-kvmnode/malscan-kvmnode.sh --jam 24   # "baru diubah" = 24 jam terakhir
/opt/malscan-kvmnode/malscan-kvmnode.sh -q         # hanya ringkasan
/opt/malscan-kvmnode/malscan-kvmnode.sh --kesehatan # hanya kesehatan server
```

| Opsi | Arti |
|---|---|
| `--cepat` | lewati verifikasi paket & pencarian SUID seluruh disk |
| `--tanpa-rpm` | lewati verifikasi paket saja |
| `--kesehatan` | hanya periksa kesehatan server |
| `--jam N` | jendela "baru diubah" dalam jam (bawaan 72) |
| `--clamav` | ikut jalankan `clamscan` pada folder rawan |
| `--baseline` | simpan kondisi sekarang sebagai acuan |
| `--pasang-canary` | taruh berkas umpan ransomware di folder VM & `/root` |
| `--dir DIR` | folder kerja (bawaan `/opt/malscan-kvmnode`) |
| `--konfig FILE` | berkas konfigurasi (bawaan `/etc/malscan-kvmnode.conf`) |
| `-q` | hanya cetak ringkasan |

Kode keluar: `0` bersih, `1` ada temuan SEDANG, `2` ada temuan TINGGI.

## Banyak node sekaligus

Jalankan dari satu server yang punya kunci SSH ke semua node (misalnya jump host):

```bash
git clone https://github.com/fahry2708/malscan-kvmnode.git /opt/malscan-kvmnode
cd /opt/malscan-kvmnode
cp nodes.conf.example nodes.conf     # isi: nama host port user
./jalankan-semua.sh -j 3             # 3 node paralel
./jalankan-semua.sh -- --cepat       # opsi setelah -- diteruskan ke malscan-kvmnode
./jalankan-semua.sh -- --baseline    # buat baseline di semua node
```

Skrip menyalin `malscan-kvmnode.sh` ke `/opt/malscan-kvmnode/` di tiap node, menjalankannya, lalu mengumpulkan `laporan.tsv` dan `ringkasan.txt` ke `hasil-node/<waktu>/<node>/`. Di akhir dicetak tabel seperti ini:

```
NODE             STATUS      TINGGI  SEDANG   INFO
node01           BERSIH           0       0     15
node02           SEDANG           0       1     16
node03           TINGGI           2       3     18

== TEMUAN TINGGI ==
node03: miner: proses miner kripto: pid=4242 uid=0 comm=kdevtmpfsi exe=/tmp/kdevtmpfsi ...
```

`nodes.conf`, `jalankan-semua.conf`, dan `hasil-node/` tidak ikut masuk git.

### Email harian

Salin contoh konfigurasi lalu isi alamat dan server SMTP:

```bash
cp jalankan-semua.conf.example jalankan-semua.conf
chmod 600 jalankan-semua.conf
```

```bash
EMAIL_KE="admin@example.com noc@example.com"   # boleh lebih dari satu, dipisah spasi
EMAIL_DARI="malscan-kvmnode@example.com"
SMTP_HOST="smtp.example.com"
SMTP_PORT=587                                  # 25, 587 (STARTTLS), atau 465 (SSL)
SMTP_USER="malscan@example.com"                # kosongkan bila relay tanpa login
SMTP_PASS="..."
EMAIL_HANYA_MASALAH=0                          # 1 = kirim hanya bila ada masalah
```

Subjek email diberi tanda `[TINGGI]`, `[SEDANG]`, atau `[BERSIH]`. Isinya tabel semua node (beserta beban, RAM, disk, dan jumlah VM), lalu semua temuan TINGGI dan SEDANG. Laporan lengkap tiap node ikut dilampirkan. Di bagian akhir email tercantum lokasi folder hasil di server pengumpul dan di tiap node, jadi mudah dicari saat perlu dicek.

#### Email langsung dari tiap node (sejak v1.2.0)

Tanpa server pengumpul: pasang skrip di tiap node, isi `EMAIL_KE`, `EMAIL_DARI`, dan `SMTP_*` di `/etc/malscan-kvmnode.conf` (chmod 600), lalu jadwalkan dengan `contrib/cron-node`:

```bash
install -m 700 malscan-kvmnode.sh /opt/malscan-kvmnode/malscan-kvmnode.sh
cp contrib/cron-node /etc/cron.d/malscan-kvmnode
/opt/malscan-kvmnode/malscan-kvmnode.sh -q --email     # uji sekali
```

Tiap node mengirim satu email: subjek `[TINGGI|SEDANG|BERSIH] malscan-kvmnode <node>: TINGGI=… SEDANG=…`, isi ringkasan node itu, lokasi folder hasil di node, dan `laporan.tsv` sebagai lampiran.

#### Lewat server pengumpul

Jadwalkan setiap hari dengan `contrib/cron-jalankan-semua`:

```bash
cp contrib/cron-jalankan-semua /etc/cron.d/malscan-kvmnode
```

## Baseline dan canary

**Baseline** menyimpan daftar port listen, unit systemd & berkas cron bukan dari paket, sidik jari kunci SSH, modul kernel, user, dan berkas SUID. Pindaian berikutnya melaporkan semua yang **baru** (kunci SSH, user, dan modul kernel baru = TINGGI). Buat baseline hanya saat node sudah dipastikan bersih:

```bash
malscan-kvmnode.sh                 # pastikan tidak ada TINGGI
malscan-kvmnode.sh --baseline
```

**Canary** adalah berkas umpan bernama `.000-canary-jangan-dihapus.docx` di folder VM dan `/root`. Ransomware biasanya mengenkripsi semua berkas di folder, jadi canary yang berubah atau hilang langsung jadi temuan TINGGI.

```bash
malscan-kvmnode.sh --pasang-canary
```

## Jadwal otomatis

```bash
cp contrib/malscan-kvmnode.service contrib/malscan-kvmnode.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now malscan-kvmnode.timer
```

Atur `OnCalendar` di berkas timer agar tidak bentrok dengan jadwal backup VM.

## Membaca hasil

```
/opt/malscan-kvmnode/hasil/<waktu>/
├── ringkasan.txt     # jumlah & daftar TINGGI/SEDANG
├── laporan.tsv       # LEVEL<TAB>KATEGORI<TAB>PESAN (semua temuan)
└── data/             # bahan mentah: ps, port, koneksi, unit, cron, SUID, rpm -Va, …
/opt/malscan-kvmnode/hasil/terakhir -> hasil terbaru
```

| Level | Arti | Tindakan |
|---|---|---|
| **TINGGI** | hampir pasti tanda kompromi | isolasi & periksa segera |
| **SEDANG** | tidak lazim, bisa jadi sah | cek manual, tambahkan ke allowlist bila sah |
| **INFO** | catatan untuk konteks | tidak perlu tindakan |

Hanya 30 hasil terakhir yang disimpan di tiap node.

## Konfigurasi

Salin `contrib/malscan-kvmnode.conf.example` ke `/etc/malscan-kvmnode.conf`. Variabel yang bisa ditimpa antara lain:

| Variabel | Fungsi |
|---|---|
| `JAM` | jendela "baru diubah" (jam) |
| `VM_DIRS`, `EXTRA_VM_DIRS` | folder disk VM & backup yang dicek header-nya |
| `ALLOW_SSH_FROM` | awalan IP yang wajar login SSH; login dari IP lain jadi SEDANG |
| `ALLOW_SHELL_USERS` | user yang boleh punya shell login |
| `ALLOW_LISTEN_PROC` | proses yang wajar membuka port |
| `ALLOW_DISK_PROC` | proses yang wajar membuka disk VM |
| `SUID_DIKENAL`, `INTEGRITAS_DIKENAL` | pengecualian SUID & berkas paket yang memang diubah panel |

## Batasan

- Rootkit kernel yang canggih bisa menipu semua alat yang berjalan di sistem yang sama. Bila ada temuan TINGGI di bagian rootkit, periksa ulang dari media live/rescue.
- Pemeriksaan berkas tersembunyi membaca folder langsung dari disk (XFS lewat `xfs_db`, ext2/3/4 lewat `debugfs -c`), sehingga rootkit yang menyembunyikan berkas dari `ls`/`stat`/`find` tetap ketahuan. Filesystem lain (ZFS, Btrfs) dilewati. Temuan seperti ini berarti server sudah disusupi di tingkat root: jangan hanya menghapus berkasnya, pindahkan VM lalu instal ulang node.
- Mount jaringan (NFS, CIFS, sshfs, …) **tidak dijelajahi**. Kalau server tujuannya mati, `find` bisa macet selamanya; mount yang menggantung justru dilaporkan TINGGI di bagian kesehatan. Setiap pencarian berkas juga diberi batas waktu.
- Skrip ini **tidak memindai isi di dalam VM**. Pemeriksaan header disk hanya mendeteksi disk yang dienkripsi dari sisi host (pola ransomware hypervisor seperti ESXiArgs/Babyk/Akira untuk Linux).
- Tanpa baseline, kunci SSH/user/port yang sudah ada sebelum pindaian pertama tidak bisa dibedakan dari yang sah. Buat baseline sesegera mungkin setelah node dipastikan bersih.

## Lisensi

MIT
