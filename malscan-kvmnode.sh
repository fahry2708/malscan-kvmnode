#!/usr/bin/env bash
# =============================================================================
# malscan-kvmnode — pemeriksa malware, rootkit & ransomware untuk node KVM
#                   (Virtualizor / libvirt / Proxmox-style host, RHEL/Alma/Rocky/Debian)
#
# Default HANYA-BACA: tidak ada berkas yang diubah, dipindah, atau dihapus,
# kecuali hasil laporan di folder keluaran dan (bila diminta) baseline/canary.
#
# Hasil: <dir>/hasil/<waktu>/laporan.tsv  (LEVEL<TAB>KATEGORI<TAB>PESAN)
#        <dir>/hasil/<waktu>/ringkasan.txt
# Kode keluar: 0 bersih, 1 ada SEDANG, 2 ada TINGGI.
# =============================================================================
VERSION="1.3.0"
set -uo pipefail
export LC_ALL=C
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# ---------- bawaan (bisa ditimpa lewat berkas konfigurasi) --------------------
BASE_DIR="${MALSCAN_DIR:-/opt/malscan-kvmnode}"
KONF="/etc/malscan-kvmnode.conf"
# email ringkasan dari node ini (--email); isi di berkas konfigurasi
KIRIM_EMAIL=0
EMAIL_KE=""                # penerima, dipisah spasi
EMAIL_DARI=""
SMTP_HOST="localhost"; SMTP_PORT=25; SMTP_USER=""; SMTP_PASS=""
EMAIL_HANYA_MASALAH=0      # 1 = kirim hanya bila ada TINGGI/SEDANG
JAM=72                       # jendela "baru diubah" (jam)
VM_DIRS="/home/vm-pool /var/lib/libvirt/images /var/virtualizor/kvm /home/backup"
EXTRA_VM_DIRS=""
# proses yang wajar membuka port listen di node KVM
ALLOW_LISTEN_PROC="sshd dhcpd nginx php-fpm rpcbind qemu-kvm qemu-system-x86 chronyd libvirtd virtqemud virtproxyd virtlogd virtlockd dnsmasq systemd-resolve systemd-resolved rpc.statd master mysqld mariadbd named zabbix_agentd zabbix_agent2 snmpd node_exporter pmcd pmproxy cockpit-ws pveproxy pvedaemon spiceproxy corosync ntpd"
# proses yang wajar membuka berkas disk VM
ALLOW_DISK_PROC="qemu-kvm qemu-system-x86 qemu-img qemu-nbd gzip pigz gunzip zstd xz lz4 dd tar rsync cp mv scp sftp-server ssh cat php php-fpm virtualizor libvirtd virtqemud virsh virt-sparsify virt-resize guestmount vzdump pv md5sum sha256sum sha1sum b2sum sha512sum truncate fallocate e2fsck xfs_repair kpartx losetup"
# user non-root yang memang boleh punya shell
ALLOW_SHELL_USERS="root mysql emps"
# IP/prefix yang biasa login SSH (dipisah spasi, awalan string). Kosong = hanya dilaporkan INFO
ALLOW_SSH_FROM=""
MINER_PORTS="1111 1123 10128 10191 20128 3333 3334 3335 3336 3357 4444 5555 5556 5588 5730 6099 6666 7777 7778 8000 8001 8888 8899 9000 9999 10001 10343 12222 13333 14433 14444 15555 17777 18081 19999 20580 23333 25000 30000 33333 43843 45560 45700 55555"
RANSOM_EXT="locked encrypted enc crypt crypted crypz cryp1 lockbit lockbit3 babyk akira royal royal_w blackcat alphv basta blacksuit esxiargs args play hive conti clop cl0p medusa rhysida qilin agenda 8base phobos makop eking devos elbie faust djvu stop ragnar ragnarok revil sodinokibi mallox fargo targetcompany ryuk darkside blackmatter cuba avoslocker vice hellokitty monti trigona nokoyawa cactus lynx kraken mimic snatch ransomhub dragonforce helldown interlock fog hunters termite sarcoma kill killsec nefilim avaddon ransom pay2key wannacry wncry wcry"
# berkas paket yang memang diubah oleh panel (dilaporkan INFO, bukan TINGGI)
INTEGRITAS_DIKENAL="/usr/lib/python3.9/site-packages/websockify/websocketproxy.py /usr/lib/python3.6/site-packages/websockify/websocketproxy.py"
# SUID/SGID bawaan panel yang wajar
SUID_DIKENAL="/usr/local/virtualizor/bin/virtconsole_32 /usr/local/virtualizor/bin/virtconsole_64"
# folder tersembunyi wajar di /tmp
TMP_DIKENAL='\.(X11-unix|ICE-unix|font-unix|XIM-unix|Test-unix|guestfs-[0-9]+|java_pid[0-9]*|com\.google|cache|npm|pki|config|s\.PGSQL)'
SKIP_RPM=0
CEPAT=0
QUIET=0
MODE=pindai
CLAMAV=0

pakai() {
cat <<EOF
malscan-kvmnode $VERSION — pemeriksa malware/rootkit/ransomware untuk node KVM

Pemakaian: malscan-kvmnode [opsi]

  (tanpa opsi)        pindai lengkap, hanya-baca
  --cepat             lewati rpm/dpkg verify & pencarian SUID seluruh disk
  --kesehatan         hanya periksa kesehatan server (disk, RAM, RAID, log kernel, dll)
  --tanpa-rpm         lewati verifikasi paket saja
  --jam N             jendela "baru diubah" dalam jam (bawaan $JAM)
  --clamav            ikut jalankan clamscan pada folder rawan (bila terpasang)
  --baseline          simpan kondisi sekarang sebagai acuan (port, unit, cron,
                      SUID, kunci SSH, modul kernel, user). Pindaian berikutnya
                      melaporkan semua yang BARU sejak baseline.
  --pasang-canary     taruh berkas umpan ransomware di folder VM & /root
  --dir DIR           folder kerja (bawaan $BASE_DIR, atau env MALSCAN_DIR)
  --konfig FILE       berkas konfigurasi (bawaan $KONF)
  --email             kirim ringkasan + laporan.tsv lewat SMTP (EMAIL_KE dll.
                      diisi di berkas konfigurasi); cocok untuk cron di node
  -q, --diam          hanya cetak ringkasan
  -v, --versi         tampilkan versi
  -h, --bantuan       bantuan ini
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --cepat) CEPAT=1; SKIP_RPM=1 ;;
    --kesehatan) MODE=kesehatan ;;
    --tanpa-rpm) SKIP_RPM=1 ;;
    --jam) JAM="${2:?}"; shift ;;
    --clamav) CLAMAV=1 ;;
    --baseline) MODE=baseline ;;
    --pasang-canary) MODE=canary ;;
    --dir) BASE_DIR="${2:?}"; shift ;;
    --konfig) KONF="${2:?}"; shift ;;
    --email) KIRIM_EMAIL=1 ;;
    -q|--diam) QUIET=1 ;;
    -v|--versi) echo "malscan-kvmnode $VERSION"; exit 0 ;;
    -h|--bantuan) pakai; exit 0 ;;
    *) echo "opsi tidak dikenal: $1" >&2; pakai; exit 64 ;;
  esac
  shift
done

[ -r "$KONF" ] && . "$KONF"
[ "$(id -u)" -eq 0 ] || { echo "harus dijalankan sebagai root" >&2; exit 64; }
case "$JAM" in ''|*[!0-9]*) echo "--jam harus angka" >&2; exit 64 ;; esac

# jalan pelan agar VM tidak terganggu
renice -n 19 $$ >/dev/null 2>&1
ionice -c3 -p $$ >/dev/null 2>&1

STATE="/var/lib/malscan-kvmnode"
TS=$(date +%Y%m%d-%H%M%S)
OUT="$BASE_DIR/hasil/$TS"
W="$OUT/data"
mkdir -p "$W" "$STATE" || exit 70
chmod 700 "$BASE_DIR" "$STATE" 2>/dev/null
LAP="$OUT/laporan.tsv"
: > "$LAP"
MENIT=$((JAM*60))
SELF_PID=$$
HOST=$(hostname -f 2>/dev/null || hostname)

if [ -t 1 ]; then M=$'\e[31m'; K=$'\e[33m'; B=$'\e[36m'; H=$'\e[32m'; N=$'\e[0m'; else M= K= B= H= N=; fi

lapor() { # LEVEL KATEGORI PESAN
  local lv="$1" kt="$2" ps="${3//$'\t'/ }"
  ps="${ps//$'\n'/ | }"
  printf '%s\t%s\t%s\n' "$lv" "$kt" "$ps" >> "$LAP"
  [ "$QUIET" = 1 ] && return 0
  case "$lv" in TINGGI) c=$M ;; SEDANG) c=$K ;; *) c=$B ;; esac
  printf '%s[%s]%s %-11s %s\n' "$c" "$lv" "$N" "$kt" "${ps:0:400}"
}
judul() { [ "$QUIET" = 1 ] || printf '\n%s== %s ==%s\n' "$H" "$1" "$N"; }
ada() { command -v "$1" >/dev/null 2>&1; }

# mount jaringan (NFS/CIFS/sshfs) tidak pernah dijelajahi: bila servernya mati, find/stat macet selamanya
NETMNT=$(awk '$3 ~ /^(nfs|nfs4|cifs|smb3|smbfs|fuse\.sshfs|9p|glusterfs|ceph|fuse\.glusterfs)$/ {print $2}' /proc/mounts 2>/dev/null | sort -u)
PRUNE_NET=$(for m in $NETMNT; do printf ' -o -path %s' "$m"; done)
FIND_BATAS=900
cari() { timeout -s KILL "$FIND_BATAS" find "$@"; }
bukan_mount_jaringan() { local d=$1 m; for m in $NETMNT; do case "$d/" in "$m"/*) return 1 ;; esac; done; return 0; }

# pola baris perintah/berkas yang mencurigakan (persistence, downloader, reverse shell)
POLA_JAHAT='(curl|wget|fetch)[^|;]*\|[[:space:]]*(ba|da|z)?sh|base64[[:space:]]+-{1,2}d|\becho[[:space:]]+[A-Za-z0-9+/=]{60,}|/dev/(tcp|udp)/|\bnc(at)?\b.*[[:space:]]-[ec][[:space:]]|socat[^#]*exec|python[23]?[^#]*(pty\.spawn|socket\.socket)|perl[^#]*-e[^#]*socket|php[^#]*-r[^#]*fsockopen|bash[[:space:]]+-i|/tmp/\.|/dev/shm/|/var/tmp/\.|chattr[[:space:]]+\+[ia]|xmrig|kinsing|kdevtmpfsi|stratum\+tcp|--donate-level|gs-netcat|gsocket|\bmkfifo\b.*\bnc\b|LD_PRELOAD='
POLA_MINER='rx/0|herominers|--coin[= ]|\b4[0-9AB][1-9A-HJ-NP-Za-km-z]{93}\b|xmrig|xmr-stak|minerd|cpuminer|kdevtmpfsi|kinsing|kthreaddk|kthreaddi|watchbog|sysupdate|networkservice|dbused|c3pool|nanopool|minexmr|supportxmr|hashvault|moneroocean|stratum\+(tcp|ssl)|--donate-level|cryptonight|randomx|ethminer|t-rex|lolminer|nbminer|phoenixminer|srbminer|gminer|teamredminer|nheqminer|xmrminer|\bxmr\b'

# ---------- daftar berkas milik paket (untuk "bukan dari paket") ------------
PKG=none
if ada rpm; then PKG=rpm; elif ada dpkg-query; then PKG=dpkg; fi
siapkan_milik_paket() {
  case "$PKG" in
    rpm) rpm -qa --qf '[%{FILENAMES}\n]' 2>/dev/null ;;
    dpkg) cat /var/lib/dpkg/info/*.list 2>/dev/null ;;
  esac | while IFS= read -r f; do
    printf '%s\n' "$f"
    # el9/debian baru: /bin -> /usr/bin, /lib64 -> /usr/lib64
    case "$f" in
      /usr/bin/*|/usr/sbin/*|/usr/lib/*|/usr/lib64/*) printf '%s\n' "${f#/usr}" ;;
      /bin/*|/sbin/*|/lib/*|/lib64/*) printf '/usr%s\n' "$f" ;;
    esac
  done | sort -u > "$W/milik-paket.txt"
}
bukan_paket() { # stdin: daftar path -> keluaran: path yang tidak dimiliki paket
  [ "$PKG" = none ] && { cat; return; }
  sort -u | comm -23 - "$W/milik-paket.txt"
}

# =============================================================================
# MODE canary
# =============================================================================
if [ "$MODE" = canary ]; then
  : > "$STATE/canary.sha256"
  for d in /root $VM_DIRS $EXTRA_VM_DIRS; do
    bukan_mount_jaringan "$d" && [ -d "$d" ] || continue
    f="$d/.000-canary-jangan-dihapus.docx"
    { echo "Berkas umpan malscan-kvmnode. Jangan diubah atau dihapus."
      echo "Bila isinya berubah, kemungkinan ada ransomware yang mengenkripsi folder ini."
      head -c 2048 /dev/zero | tr '\0' 'A'; } > "$f"
    chmod 444 "$f"
    sha256sum "$f" >> "$STATE/canary.sha256"
    echo "canary: $f"
  done
  echo "tersimpan: $STATE/canary.sha256"
  exit 0
fi


# =============================================================================
# 0. Kesehatan server
# =============================================================================
cek_kesehatan() {
judul "0. Kesehatan server"
local ncpu load1 l
ncpu=$(nproc 2>/dev/null || echo 1)
read -r load1 _ < /proc/loadavg
l=$(awk -v a="$load1" -v c="$ncpu" 'BEGIN{printf "%.2f", a/c}')
KES_RING="uptime $(uptime -p 2>/dev/null | sed 's/^up //'), load $load1/$ncpu cpu"
if awk -v x="$l" 'BEGIN{exit !(x>2)}'; then lapor SEDANG kesehatan "beban sangat tinggi: load $load1 untuk $ncpu CPU (${l}x)"
elif awk -v x="$l" 'BEGIN{exit !(x>1)}'; then lapor INFO kesehatan "beban tinggi: load $load1 untuk $ncpu CPU (${l}x)"; fi
# memori & swap
local mt ma st sf mp sp
mt=$(awk '/^MemTotal:/{print $2}' /proc/meminfo); ma=$(awk '/^MemAvailable:/{print $2}' /proc/meminfo)
st=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo); sf=$(awk '/^SwapFree:/{print $2}' /proc/meminfo)
mp=$(( (mt-ma)*100/mt )); KES_RING="$KES_RING, RAM terpakai ${mp}% dari $((mt/1048576)) GB"
[ "$mp" -ge 95 ] && lapor TINGGI kesehatan "RAM hampir habis: terpakai ${mp}% (tersedia $((ma/1024)) MB)"
[ "$mp" -ge 90 ] && [ "$mp" -lt 95 ] && lapor SEDANG kesehatan "RAM terpakai ${mp}% (tersedia $((ma/1024)) MB)"
if [ "${st:-0}" -gt 0 ]; then sp=$(( (st-sf)*100/st )); [ "$sp" -ge 50 ] && lapor SEDANG kesehatan "swap terpakai ${sp}% dari $((st/1024)) MB"; fi
# disk & inode
local dmax=0
while read -r fs size used avail pct mnt; do
  p=${pct%\%}; [ "$p" -gt "$dmax" ] && dmax=$p
  if [ "$p" -ge 95 ]; then lapor TINGGI kesehatan "disk $mnt hampir penuh: $pct (sisa $avail, $fs)"
  elif [ "$p" -ge 90 ]; then lapor SEDANG kesehatan "disk $mnt terpakai $pct (sisa $avail)"
  elif [ "$p" -ge 85 ]; then lapor INFO kesehatan "disk $mnt terpakai $pct (sisa $avail)"; fi
done < <(df -hPT -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs -x nfs -x nfs4 -x fuse.sshfs 2>/dev/null | awk 'NR>1{print $1,$3,$4,$5,$6,$7}')
KES_RING="$KES_RING, disk tertinggi ${dmax}%"
df -iP -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs -x vfat -x nfs -x nfs4 -x cifs -x fuse.sshfs 2>/dev/null | awk 'NR>1 && $5+0>=90 {print $6, $5}' | while read -r m p; do
  lapor SEDANG kesehatan "inode $m terpakai $p"
done
# mount jaringan yang menggantung (server tujuan mati)
local m src
for m in $NETMNT; do
  src=$(awk -v m="$m" '$2==m{print $1; exit}' /proc/mounts)
  if timeout -s KILL 8 stat -f "$m" >/dev/null 2>&1; then lapor INFO kesehatan "mount jaringan $m dari $src: menjawab"
  else lapor TINGGI kesehatan "mount jaringan $m dari $src MENGGANTUNG (server tidak menjawab) — proses yang menyentuhnya akan macet; lepas dengan umount -f -l $m dan cek /etc/fstab"; fi
done
# filesystem yang jadi read-only
findmnt -rno TARGET,FSTYPE,OPTIONS 2>/dev/null | awk '$2 ~ /^(ext[234]|xfs|btrfs|zfs)$/ && $3 ~ /(^|,)ro(,|$)/ {print $1}' | while read -r m; do
  lapor TINGGI kesehatan "filesystem $m READ-ONLY (biasanya karena error disk)"
done
# RAID software
if [ -r /proc/mdstat ] && grep -q '^md' /proc/mdstat; then
  grep -A1 '^md' /proc/mdstat | grep -E '\[[U_]*_[U_]*\]' | while read -r l; do lapor TINGGI kesehatan "RAID software degraded: $l"; done
  grep -qE 'resync|recovery|reshape' /proc/mdstat && lapor INFO kesehatan "RAID software sedang resync/recovery"
fi
# RAID hardware (PERC/MegaRAID/HPE) bila perkakasnya ada
local rc
for rc in storcli64 storcli perccli64 perccli; do
  ada $rc || continue
  $rc /call/vall show 2>/dev/null | awk '$1 ~ /^[0-9]+\/[0-9]+$/ && $3 != "Optl" {print}' | while read -r l; do lapor TINGGI kesehatan "virtual disk RAID tidak Optimal ($rc): $l"; done
  $rc /call/eall/sall show 2>/dev/null | awk '$1 ~ /^[0-9]+:[0-9]+$/ && $3 !~ /^(Onln|GHS|DHS|JBOD|UGood)$/ {print}' | while read -r l; do lapor TINGGI kesehatan "disk fisik bermasalah ($rc): $l"; done
  $rc /call/eall/sall show 2>/dev/null | awk '$1 ~ /^[0-9]+:[0-9]+$/ && $3 == "UGood" && $6 ~ /F/ {print}' | while read -r l; do lapor SEDANG kesehatan "disk berstatus Foreign/UGood ($rc): $l"; done
  break
done
ada ssacli && ssacli ctrl all show config 2>/dev/null | grep -iE 'Failed|Degraded|Rebuilding|Predictive' | while read -r l; do lapor TINGGI kesehatan "RAID HPE: $l"; done
# SMART (disk langsung & di belakang MegaRAID)
if ada smartctl; then
  smartctl --scan-open 2>/dev/null | awk '{print $1, $3}' | while read -r dev typ; do
    o=$(smartctl -H -A -d "$typ" "$dev" 2>/dev/null)
    echo "$o" | grep -qE 'self-assessment test result: FAILED|SMART Health Status: [^O]' && lapor TINGGI kesehatan "SMART GAGAL: $dev ($typ)"
    echo "$o" | awk '$9=="FAILING_NOW"{print $2}' | while read -r a; do lapor TINGGI kesehatan "SMART $dev: atribut $a FAILING_NOW"; done
    for a in Reallocated_Sector_Ct Current_Pending_Sector Offline_Uncorrectable; do
      v=$(echo "$o" | awk -v a="$a" '$2==a{print $10}'); [ -n "$v" ] && [ "$v" -gt 0 ] 2>/dev/null && lapor SEDANG kesehatan "SMART $dev: $a=$v"
    done
    v=$(echo "$o" | awk -F: '/grown defect list/{gsub(/ /,"",$2);print $2}'); [ -n "$v" ] && [ "$v" -gt 10 ] 2>/dev/null && lapor SEDANG kesehatan "SMART $dev: grown defect $v"
    v=$(echo "$o" | awk '/Percentage Used:/{print $3}' | tr -d %); [ -n "$v" ] && [ "$v" -ge 90 ] 2>/dev/null && lapor SEDANG kesehatan "SSD NVMe $dev aus ${v}%"
  done
else
  lapor INFO kesehatan "smartctl tidak terpasang (dnf install smartmontools) — kesehatan fisik disk tidak dicek"
fi
# log kernel: error disk/filesystem, memori, OOM, lockup
if ada journalctl; then journalctl -k --since "-${JAM}h" -q --no-pager 2>/dev/null; else dmesg -T 2>/dev/null; fi > "$W/kernel.log"
local pola lv nm n contoh
while IFS='|' read -r lv nm pola; do
  n=$(grep -ciE "$pola" "$W/kernel.log")
  [ "$n" -gt 0 ] || continue
  contoh=$(grep -iE "$pola" "$W/kernel.log" | tail -1 | cut -c1-200)
  lapor "$lv" kesehatan "$nm: $n kali dalam $JAM jam (terakhir: $contoh)"
done <<'POLA'
TINGGI|error I/O disk|I/O error|Buffer I/O error|blk_update_request|critical medium error|Medium Error|Unrecovered read error|end_request: I/O
TINGGI|error filesystem|EXT4-fs error|XFS .*(corruption|Corruption|metadata I/O error|Internal error)|BTRFS (error|critical)|Remounting filesystem read-only
TINGGI|error memori tak terkoreksi (UE)|EDAC .*UE|Uncorrected error|uncorrectable
SEDANG|error memori terkoreksi (CE)|EDAC .*CE|Corrected error
TINGGI|machine check / hardware error|Machine check|mce: \[Hardware Error\]|Hardware Error
SEDANG|kehabisan memori (OOM killer)|Out of memory|oom-kill|invoked oom-killer
SEDANG|CPU macet (lockup/hung task)|soft lockup|hard LOCKUP|blocked for more than|hung_task
SEDANG|reset link/kontroler disk|hard resetting link|SATA link down|task abort|megaraid_sas.*(reset|FW in FAULT)|mpt3sas.*(reset|fault)
INFO|suhu/throttle CPU|temperature above threshold|cpu clock throttled
SEDANG|segfault proses|segfault at
POLA
# service gagal
systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | grep -vE '^run-[ru][0-9a-f]+\.(service|scope)$' | grep . | while read -r u; do lapor SEDANG kesehatan "service gagal: $u"; done
# waktu
if ada timedatectl; then
  [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = "no" ] && lapor SEDANG kesehatan "jam sistem tidak sinkron NTP"
fi
# kernel & reboot
if [ "$PKG" = rpm ]; then
  local kb
  kb=$(rpm -q kernel-core kernel --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' 2>/dev/null | grep -v 'not installed' | sort -V | tail -1)
  [ -n "$kb" ] && [ "$kb" != "$(uname -r)" ] && lapor INFO kesehatan "kernel lebih baru terpasang ($kb), yang jalan $(uname -r) — perlu reboot untuk memakainya"
  ada needs-restarting && { needs-restarting -r >/dev/null 2>&1 || lapor INFO kesehatan "needs-restarting: sistem perlu reboot (pembaruan inti)"; }
elif [ -f /var/run/reboot-required ]; then lapor INFO kesehatan "sistem perlu reboot (reboot-required)"; fi
# proses zombie
n=$(ps -eo stat= | grep -c '^Z'); [ "$n" -gt 20 ] && lapor SEDANG kesehatan "$n proses zombie"
# VM
if ada virsh; then
  virsh list --all --name --state-paused 2>/dev/null | grep . | while read -r v; do lapor SEDANG kesehatan "VM dalam keadaan PAUSED: $v (sering karena disk host penuh/error)"; done
  virsh list --all --name --state-other 2>/dev/null | grep . | while read -r v; do lapor SEDANG kesehatan "VM dalam keadaan tidak normal: $v ($(virsh domstate "$v" 2>/dev/null))"; done
  KES_RING="$KES_RING, VM jalan $(virsh list --name 2>/dev/null | grep -c .)/$(virsh list --all --name 2>/dev/null | grep -c .)"
  systemctl is-active -q libvirtd 2>/dev/null || systemctl is-active -q virtqemud 2>/dev/null || lapor TINGGI kesehatan "libvirtd/virtqemud tidak aktif"
fi
# jaringan
for i in /sys/class/net/*; do
  n=${i##*/}; case "$n" in lo|vnet*|tap*|veth*|virbr*|fw*) continue ;; esac
  [ -d "$i/device" ] || continue
  [ "$(cat "$i/operstate" 2>/dev/null)" = up ] || continue
  e=$(( $(cat "$i/statistics/rx_errors") + $(cat "$i/statistics/tx_errors") ))
  [ "$e" -gt 1000 ] && lapor SEDANG kesehatan "antarmuka $n: $e error rx/tx sejak boot"
  sp=$(cat "$i/speed" 2>/dev/null); [ -n "$sp" ] && [ "$sp" -gt 0 ] 2>/dev/null && [ "$sp" -lt 1000 ] && lapor SEDANG kesehatan "antarmuka $n hanya $sp Mbps (kabel/port bermasalah?)"
done
for b in /proc/net/bonding/*; do
  [ -f "$b" ] || continue
  grep -B1 -E 'MII Status: down' "$b" | grep 'Slave Interface' | while read -r l; do lapor SEDANG kesehatan "bond ${b##*/}: anggota DOWN ($l)"; done
done
if [ -r /proc/sys/net/netfilter/nf_conntrack_count ]; then
  c=$(cat /proc/sys/net/netfilter/nf_conntrack_count); m=$(cat /proc/sys/net/netfilter/nf_conntrack_max)
  [ "$m" -gt 0 ] && [ $((c*100/m)) -ge 85 ] && lapor SEDANG kesehatan "tabel conntrack ${c}/${m} hampir penuh (koneksi baru bisa ditolak)"
fi
# suhu CPU
for h in /sys/class/hwmon/hwmon*; do
  [ "$(cat "$h/name" 2>/dev/null)" = coretemp ] || continue
  for t in "$h"/temp*_input; do
    v=$(( $(cat "$t") / 1000 )); [ "$v" -ge 90 ] && lapor SEDANG kesehatan "suhu CPU ${v}°C ($(cat "${t%_input}_label" 2>/dev/null))"
  done
done 2>/dev/null
# file descriptor
read -r fa _ fm < /proc/sys/fs/file-nr; [ "$fm" -gt 0 ] && [ $((fa*100/fm)) -ge 85 ] && lapor SEDANG kesehatan "file descriptor terpakai $fa dari $fm"
lapor INFO kesehatan "$KES_RING"
}

judul "malscan-kvmnode $VERSION — $HOST — $(date '+%F %T')"
[ "$QUIET" = 1 ] || echo "keluaran: $OUT"
siapkan_milik_paket
KES_RING=""
cek_kesehatan
if [ "$MODE" = kesehatan ]; then SKIP_RPM=1; fi

# ---------- snapshot data (dipakai pemeriksaan & baseline) -------------------
snap_listen() { ss -H -tulnp 2>/dev/null | awk '{
    proc=$0; sub(/.*users:\(\("/,"",proc); sub(/".*/,"",proc); if (proc==$0) proc="?";
    a=$5; n=split(a,x,":"); port=x[n]; print $1, port, proc }' | sort -u; }
snap_units() {
  find /etc/systemd/system /usr/lib/systemd/system /lib/systemd/system /run/systemd/system /etc/systemd/user /usr/lib/systemd/user \
       /root/.config/systemd /home/*/.config/systemd -maxdepth 3 \( -type f -o -type l \) 2>/dev/null \
    | while IFS= read -r u; do readlink -f "$u"; done | bukan_paket; }
snap_cron() {
  for f in /etc/crontab /etc/anacrontab /etc/cron.d/* /etc/cron.hourly/* /etc/cron.daily/* /etc/cron.weekly/* /etc/cron.monthly/* \
           /var/spool/cron/* /var/spool/cron/crontabs/* /var/spool/at/* /var/spool/cron/atjobs/*; do
    [ -f "$f" ] && sha256sum "$f"
  done 2>/dev/null | sort -k2; }
snap_suid() {
  local roots=/
  [ "$CEPAT" = 1 ] && roots="/usr /bin /sbin /tmp /var/tmp /dev/shm /root /etc /opt"
  cari $roots -xdev \( -path /proc -o -path /sys $PRUNE_NET $(for d in $VM_DIRS $EXTRA_VM_DIRS; do printf ' -o -path %s' "$d"; done) \) -prune -o \
       -type f -perm /6000 -print 2>/dev/null | sort; }
snap_keys() {
  getent passwd | awk -F: '{print $1":"$6}' | while IFS=: read -r u h; do
    for f in "$h/.ssh/authorized_keys" "$h/.ssh/authorized_keys2"; do
      [ -f "$f" ] || continue
      ssh-keygen -lf "$f" 2>/dev/null | awk -v u="$u" -v f="$f" '{print u, f, $2, $3}'
      # baris yang gagal dibaca ssh-keygen (opsi aneh) tetap dihitung
    done
  done | sort -u; }
snap_mods() { awk '{print $1}' /proc/modules | sort; }
snap_users() { getent passwd | awk -F: '{print $1":"$3":"$7}' | sort; }

snap_listen > "$W/listen.txt"
snap_units  > "$W/unit-bukan-paket.txt"
snap_cron   > "$W/cron.txt"
snap_keys   > "$W/ssh-keys.txt"
snap_mods   > "$W/modul.txt"
snap_users  > "$W/users.txt"

if [ "$MODE" = baseline ]; then
  judul "Membuat baseline"
  snap_suid > "$W/suid.txt"
  mkdir -p "$STATE/baseline"
  for f in listen unit-bukan-paket cron ssh-keys modul users suid; do cp "$W/$f.txt" "$STATE/baseline/$f.txt"; done
  date '+%F %T' > "$STATE/baseline/WAKTU"
  echo "baseline tersimpan di $STATE/baseline ($(cat "$STATE/baseline/WAKTU"))"
  echo "Pastikan node dalam keadaan BERSIH saat baseline dibuat (jalankan pindaian biasa dulu)."
  exit 0
fi

if [ "$MODE" != kesehatan ]; then
# =============================================================================
# 1. Akun & akses
# =============================================================================
judul "1. Akun & akses"
awk -F: '$3==0 && $1!="root"{print $1}' /etc/passwd | while read -r u; do lapor TINGGI akun "user UID 0 selain root: $u"; done
awk -F: '($2==""){print $1}' /etc/shadow 2>/dev/null | while read -r u; do lapor TINGGI akun "user TANPA password: $u"; done
awk -F: '$7 ~ /(ba|z|k|c|tc|da|fi)?sh$/ {print $1}' /etc/passwd | while read -r u; do
  case " $ALLOW_SHELL_USERS " in *" $u "*) ;; *) lapor SEDANG akun "user non-sistem punya shell login: $u ($(getent passwd "$u" | cut -d: -f3,6,7))" ;; esac
done
for f in /etc/passwd /etc/shadow /etc/group /etc/gshadow /etc/sudoers; do
  [ -n "$(find "$f" -mmin -$MENIT 2>/dev/null)" ] && lapor SEDANG akun "$f diubah dalam $JAM jam terakhir ($(stat -c %y "$f" | cut -d. -f1))"
done
find /etc/sudoers.d -type f -mmin -$MENIT 2>/dev/null | while read -r f; do lapor SEDANG akun "sudoers.d baru/diubah: $f"; done
grep -hsE '^[^#].*NOPASSWD' /etc/sudoers /etc/sudoers.d/* | grep -vE '^[[:space:]]*(root|%wheel)[[:space:]]' | while read -r l; do lapor SEDANG akun "sudo NOPASSWD: $l"; done

# kunci SSH
awk '{print $2, $3}' "$W/ssh-keys.txt" | sort -u | awk '{print $1}' | uniq -c | while read -r n f; do
  lapor INFO ssh "$n kunci di $f (daftar sidik jari: data/ssh-keys.txt)"
done
getent passwd | awk -F: '!seen[$6]++ {print $1":"$6}' | while IFS=: read -r u h; do
  for f in "$h/.ssh/authorized_keys" "$h/.ssh/authorized_keys2"; do
    [ -f "$f" ] || continue
    [ -n "$(find "$f" -mmin -$MENIT 2>/dev/null)" ] && lapor SEDANG ssh "$f diubah dalam $JAM jam terakhir"
    grep -nE '(^|,)command="' "$f" 2>/dev/null | cut -c1-200 | while read -r l; do lapor SEDANG ssh "$f memakai command=: $l"; done
  done
  [ -f "$h/.ssh/authorized_keys2" ] && lapor SEDANG ssh "ada authorized_keys2 (jarang dipakai, sering dipakai penyusup): $h/.ssh/authorized_keys2"
  [ -f "$h/.ssh/rc" ] && lapor SEDANG ssh "ada $h/.ssh/rc (dijalankan setiap login): $(head -c 200 "$h/.ssh/rc")"
done
[ -f /etc/ssh/sshrc ] && lapor SEDANG ssh "ada /etc/ssh/sshrc: $(head -c 200 /etc/ssh/sshrc)"
if ada sshd; then
  sshd -T 2>/dev/null > "$W/sshd-T.txt"
  akf=$(awk '$1=="authorizedkeysfile"{ $1=""; print }' "$W/sshd-T.txt")
  case "$akf" in *".ssh/authorized_keys"*) ;; "") ;; *) lapor SEDANG ssh "AuthorizedKeysFile tidak standar:$akf" ;; esac
  akc=$(awk '$1=="authorizedkeyscommand" && $2!="none"{ $1=""; print }' "$W/sshd-T.txt")
  [ -n "$akc" ] && lapor SEDANG ssh "AuthorizedKeysCommand dipakai:$akc"
  grep -qE '^passwordauthentication yes' "$W/sshd-T.txt" && grep -qE '^permitrootlogin yes' "$W/sshd-T.txt" && \
    lapor INFO ssh "root boleh login dengan password (PermitRootLogin yes + PasswordAuthentication yes)"
fi
# login SSH berhasil dalam jendela
if ada journalctl; then
  journalctl --since "-${JAM}h" -q --no-pager -t sshd -t sshd-session 2>/dev/null | grep -E 'Accepted (publickey|password|keyboard)' \
    | sed -E 's/.*Accepted ([a-z-]+) for ([^ ]+) from ([^ ]+).*/\2 \3 \1/' | sort | uniq -c | sort -rn > "$W/login-ssh.txt"
  journalctl --since "-${JAM}h" -q --no-pager -t sshd -t sshd-session 2>/dev/null | grep -cE 'Failed password|Invalid user' > "$W/login-gagal.txt"
fi
[ -s "$W/login-ssh.txt" ] || last -i -s "-${JAM}hours" 2>/dev/null | awk '$3 ~ /[0-9]+\./{print $1, $3, "?"}' | sort | uniq -c > "$W/login-ssh.txt"
while read -r n u ip cara; do
  [ -z "${ip:-}" ] && continue
  ok=0
  for a in $ALLOW_SSH_FROM; do case "$ip" in "$a"*) ok=1 ;; esac; done
  if [ -n "$ALLOW_SSH_FROM" ] && [ "$ok" = 0 ]; then lapor SEDANG login "login SSH dari IP di luar daftar: $u dari $ip ($cara, ${n}x)"
  else lapor INFO login "login SSH: $u dari $ip ($cara, ${n}x)"; fi
  [ "$cara" = password ] && [ "$u" = root ] && lapor SEDANG login "root login PAKAI PASSWORD dari $ip (${n}x)"
done < "$W/login-ssh.txt"
[ -s "$W/login-gagal.txt" ] && lapor INFO login "percobaan login SSH gagal dalam $JAM jam: $(cat "$W/login-gagal.txt")"

# =============================================================================
# 2. Proses: miner, reverse shell, proses dari folder sementara, rootkit
# =============================================================================
judul "2. Proses"
ps -eo pid=,ppid=,user=,pcpu=,etime=,comm=,args= > "$W/ps.txt" 2>/dev/null
leluhur_sshd() { # apakah PID ini anak sesi sshd (sesi admin, termasuk pindaian ini)
  local p=$1 i=0 c
  while [ "$p" -gt 1 ] && [ $i -lt 20 ]; do
    c=$(cat /proc/$p/comm 2>/dev/null) || return 1
    case "$c" in sshd|sshd-session) return 0 ;; esac
    p=$(awk '/^PPid:/{print $2}' /proc/$p/status 2>/dev/null); [ -z "$p" ] && return 1
    i=$((i+1))
  done
  return 1
}
for d in /proc/[0-9]*; do
  pid=${d#/proc/}
  [ "$pid" = "$SELF_PID" ] && continue
  [ -r "$d/comm" ] || continue
  comm=$(cat "$d/comm" 2>/dev/null) || continue
  exe=$(readlink "$d/exe" 2>/dev/null) || exe=""
  args=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null | cut -c1-300)
  ppid=$(awk '/^PPid:/{print $2}' "$d/status" 2>/dev/null)
  uid=$(awk '/^Uid:/{print $2}' "$d/status" 2>/dev/null)
  [ -z "$exe" ] && [ "$ppid" = 2 -o "$pid" = 2 ] && continue   # kernel thread asli
  [ -z "$exe" ] && continue
  info="pid=$pid uid=$uid comm=$comm exe=$exe args=$args"
  # kernel thread palsu: nama berkurung siku tapi punya berkas program
  case "$args" in "["*"]"*) lapor TINGGI proses "menyamar sebagai kernel thread: $info" ;; esac
  case "$exe" in
    /tmp/*|/var/tmp/*|/dev/shm/*|/run/shm/*|/dev/*|/memfd:*|*/.*/*|/run/user/*)
      lapor TINGGI proses "berjalan dari lokasi rawan: $info" ;;
    *" (deleted)")
      case "$exe" in
        */qemu-kvm*|*/qemu-system*) echo "$pid" >> "$W/qemu-deleted.txt" ;;
        /usr/*|/opt/*|/lib*) lapor INFO proses "program sudah diganti/terhapus (biasanya sisa update, perlu restart layanan): $info" ;;
        *) lapor TINGGI proses "program sudah DIHAPUS dari disk tapi masih jalan: $info" ;;
      esac ;;
  esac
  printf '%s %s' "$comm" "$args" | grep -qiE "$POLA_MINER" && lapor TINGGI miner "proses miner kripto: $info"
  printf '%s' "$args" | grep -qE '/dev/(tcp|udp)/|bash -i|sh -i|pty\.spawn|gs-netcat|gsocket|socat .*exec|nc(at)? .*-e |mkfifo' && \
    ! leluhur_sshd "$pid" && lapor TINGGI shell "kemungkinan reverse shell: $info"
  # shell yang stdin-nya socket jaringan (reverse shell klasik) dan bukan dari sesi sshd
  case "$comm" in sh|bash|dash|zsh|ksh|python*|perl|php)
    f0=$(readlink "$d/fd/0" 2>/dev/null)
    case "$f0" in socket:*)
      ino=${f0#socket:[}; ino=${ino%]}
      if grep -q " $ino " /proc/net/tcp /proc/net/tcp6 2>/dev/null && ! leluhur_sshd "$pid"; then
        lapor TINGGI shell "shell dengan stdin socket TCP (reverse/bind shell): $info"
      fi ;;
    esac ;;
  esac
  # LD_PRELOAD di lingkungan proses
  if tr '\0' '\n' < "$d/environ" 2>/dev/null | grep -qE '^LD_PRELOAD=.+'; then
    lapor TINGGI rootkit "LD_PRELOAD aktif di proses: $info ($(tr '\0' '\n' < "$d/environ" | grep -E '^LD_PRELOAD=' | head -1))"
  fi
done
[ -s "$W/qemu-deleted.txt" ] && lapor INFO proses "$(wc -l < "$W/qemu-deleted.txt") proses qemu memakai binary lama (setelah update qemu; VM perlu stop/start agar pakai versi baru)"

# proses tersembunyi: ada di /proc tapi tidak muncul di ps
ls -1 /proc | grep -E '^[0-9]+$' | sort -n > "$W/pid-proc.txt"
ps -eo pid= | tr -d ' ' | sort -n > "$W/pid-ps.txt"
comm -23 <(sort "$W/pid-proc.txt") <(sort "$W/pid-ps.txt") | while read -r p; do
  [ -d "/proc/$p" ] || continue          # sudah selesai di antara dua pembacaan
  ps -p "$p" >/dev/null 2>&1 && continue
  lapor TINGGI rootkit "PID $p ada di /proc tapi disembunyikan dari ps ($(cat /proc/$p/comm 2>/dev/null) $(readlink /proc/$p/exe 2>/dev/null))"
done

# CPU tinggi di luar qemu (miner yang menyamar)
awk '$4>50 && $6!~/^(qemu|kvm|vhost|ksoftirq|kworker|rcu|migration|gzip|pigz|zstd|xz|dd|tar|rsync|php|mysqld|mariadbd|dnf|yum|rpm|find|sha256sum|md5sum|qemu-img|malscan)/' "$W/ps.txt" \
  | while read -r pid ppid user cpu et comm args; do
      lapor SEDANG proses "CPU tinggi non-VM: pid=$pid user=$user cpu=$cpu% lama=$et $comm $args"
    done

# =============================================================================
# 3. Jaringan
# =============================================================================
judul "3. Jaringan"
while read -r proto port proc; do
  case " $ALLOW_LISTEN_PROC " in *" $proc "*) continue ;; esac
  lapor SEDANG jaringan "port $proto/$port listen oleh proses tidak dikenal: $proc"
done < "$W/listen.txt"
ss -H -tnp state established 2>/dev/null > "$W/koneksi.txt"
for p in $MINER_PORTS; do
  grep -E "[0-9a-f\]]:$p[[:space:]]" "$W/koneksi.txt" | awk '{print $4, $5}' | grep -E ":$p\$" | while read -r l r; do
    lapor TINGGI miner "koneksi keluar ke port pool miner $p: $(grep -F "$r" "$W/koneksi.txt" | head -1 | sed -E 's/.*users:\(\("([^"]+)",pid=([0-9]+).*/\1 pid=\2/')"
  done
done
awk '{print $5, $6}' "$W/koneksi.txt" | sed -E 's/users:\(\("([^"]+)".*/\1/' | while read -r r proc; do
  case "$proc" in sshd|sshd-session|qemu-kvm|qemu-system-x86|nginx|php-fpm|rpcbind|chronyd|libvirtd|"") continue ;; esac
  case "$r" in 127.*|"[::1]"*|10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) continue ;; esac
  echo "$proc $r"
done | sort | uniq -c | sort -rn | head -40 > "$W/keluar.txt"
while read -r n proc r; do lapor INFO jaringan "koneksi keluar: $proc -> $r (${n}x)"; done < "$W/keluar.txt"
for i in /sys/class/net/*; do
  n=${i##*/}
  case "$n" in lo|vnet*|tap*|br*|vmbr*|virbr*|bond*|veth*|fw*) continue ;; esac
  fl=$(cat "$i/flags" 2>/dev/null) || continue
  [ $(( fl & 0x100 )) -ne 0 ] && [ ! -d "$i/brport" ] && lapor SEDANG jaringan "antarmuka $n dalam mode promiscuous (kemungkinan sniffer)"
done
grep -vE '^[[:space:]]*(#|$)|localhost|::1' /etc/hosts 2>/dev/null | grep -iE 'pool|xmr|monero|mirror|repo|update|github|virtualizor|softaculous' | while read -r l; do
  lapor SEDANG jaringan "/etc/hosts membelokkan domain penting: $l"
done

# =============================================================================
# 4. Rootkit & kernel
# =============================================================================
judul "4. Rootkit & kernel"
if [ -s /etc/ld.so.preload ]; then lapor TINGGI rootkit "/etc/ld.so.preload berisi: $(tr '\n' ' ' < /etc/ld.so.preload)"; fi
[ -n "$(find /etc/ld.so.conf.d -type f -mmin -$MENIT 2>/dev/null)" ] && lapor SEDANG rootkit "ld.so.conf.d diubah: $(find /etc/ld.so.conf.d -type f -mmin -$MENIT | tr '\n' ' ')"
# modul tersembunyi: ada di /sys/module (dengan initstate) tapi tidak di /proc/modules
for s in /sys/module/*/initstate; do
  m=${s%/initstate}; m=${m##*/}
  grep -qE "^$m " /proc/modules || lapor TINGGI rootkit "modul kernel tersembunyi dari lsmod: $m"
done
while read -r m; do
  f=$(modinfo -n "$m" 2>/dev/null)
  if [ -z "$f" ] || [ ! -e "$f" ]; then lapor SEDANG rootkit "modul kernel $m dimuat tapi berkasnya tidak ditemukan"; continue; fi
  echo "$(readlink -f "$f")"
done < "$W/modul.txt" | bukan_paket | grep -vE '/(extra|updates|weak-updates)/(zfs|spl|nvidia|drbd|kmod-)' | while read -r f; do
  lapor SEDANG rootkit "modul kernel bukan dari paket: $f"
done
grep -iE '^(diamorphine|reptile|suterusu|adore|knark|kovid|rkduck|nuk3gh0st|khook|vlany|bdvl|azazel|jynx|singularity|kbeast|enyelkm|puszek|lilyofthevalley|sutersu|rootkit|hide|hider|kernelrk|cryptkey)' "$W/modul.txt" | while read -r m; do
  lapor TINGGI rootkit "nama modul rootkit dikenal: $m"
done
t=$(cat /proc/sys/kernel/tainted 2>/dev/null || echo 0)
[ $(( t & 4096 )) -ne 0 ] && lapor INFO kernel "kernel tainted: modul out-of-tree dimuat (tainted=$t)"
[ $(( t & 8192 )) -ne 0 ] && lapor SEDANG kernel "kernel tainted: modul TANPA tanda tangan dimuat (tainted=$t)"
for f in /reptile /lib/udev/reptile /usr/share/.../ /dev/.lib /dev/.rd /dev/.udev/rules.d /usr/lib/.lib /usr/lib/libamplify.so /lib/libsh.so /usr/bin/.sshd /usr/sbin/.sshd \
         /etc/rc.d/init.d/selinux /etc/rc.d/init.d/DbSecuritySpt /usr/bin/bsd-port /usr/bin/pojie /usr/lib/libsystem.so /lib/libkeyutils.so.1.9 \
         /usr/lib64/libkeyutils.so.1.9 /lib64/libkeyutils.so.1.3.2 /usr/lib64/libkeyutils.so.1.10.2 /lib64/libkeyutils.so.1.10.2 /usr/bin/kdevtmpfsi /usr/bin/kinsing /etc/kinsing /tmp/kdevtmpfsi /var/tmp/kinsing \
         /usr/local/lib/libprocesshider.so /usr/local/lib/libsystem.so /etc/ld.so.preload.bak /usr/lib/systemd/system/systemd-network.service \
         /usr/bin/.bash /usr/sbin/.bash /dev/shm/.x /tmp/.ICE-unix/.x /usr/share/.ssh; do
  [ -e "$f" ] && lapor TINGGI rootkit "berkas/folder rootkit/malware dikenal ada: $f"
done
# berkas biasa di /dev (rootkit suka menyimpan di sini)
find /dev -xdev -type f 2>/dev/null | grep -vE '^/dev/(shm|mqueue|hugepages)/' | head -20 | while read -r f; do
  lapor SEDANG rootkit "berkas biasa di /dev: $f ($(stat -c %s "$f") byte)"
done
# PAM modul bukan dari paket
find /lib64/security /usr/lib64/security /lib/security /usr/lib/security /lib/x86_64-linux-gnu/security /usr/lib/x86_64-linux-gnu/security \
     -name '*.so' 2>/dev/null | while read -r f; do readlink -f "$f"; done | bukan_paket | while read -r f; do
  lapor TINGGI rootkit "modul PAM bukan dari paket (pencuri password/backdoor login): $f"
done
grep -hsE 'pam_exec\.so' /etc/pam.d/* | grep -v '^#' | while read -r l; do lapor SEDANG rootkit "pam_exec dipakai di PAM: $l"; done

# berkas yang DISEMBUNYIKAN: nama ada di folder versi disk (dibaca mentah lewat xfs_db/debugfs,
# tanpa lewat kernel/libc) tapi tidak terlihat oleh ls. Rootkit kernel tidak bisa menipu cara ini.
# Contoh nyata: libkeyutils palsu SUID root yang tidak terlihat oleh ls/stat/find.
isi_mentah() { # FOLDER -> daftar nama entri versi disk (kosong bila tidak bisa)
  local d=$1 src fs ino blks b
  src=$(findmnt -n -o SOURCE --target "$d" 2>/dev/null | head -1); fs=$(findmnt -n -o FSTYPE --target "$d" 2>/dev/null | head -1)
  ino=$(stat -c %i "$d" 2>/dev/null) || return 0
  case "$fs" in
    xfs)
      ada xfs_db || return 0
      if xfs_db -r -c "inode $ino" -c ls "$src" >/dev/null 2>&1; then
        xfs_db -r -c "inode $ino" -c ls "$src" 2>/dev/null | awk 'NF>=6 && $1 ~ /^[0-9]+$/ {print $6}'
      else  # xfs_db lama (EL8) belum punya "ls": baca blok data folder satu per satu
        blks=$(xfs_db -r -c "inode $ino" -c bmap "$src" 2>/dev/null | awk '{for(i=1;i<=NF;i++){if($i=="offset")o=$(i+1); if($i=="count")c=$(i+1)} if(o<8388608 && c<4096) for(j=0;j<c;j++) print o+j}')
        if [ -z "$blks" ]; then xfs_db -r -c "inode $ino" -c print "$src" 2>/dev/null
        else for b in $blks; do xfs_db -r -c "inode $ino" -c "dblock $b" -c print "$src" 2>/dev/null; done; fi \
          | sed -nE 's/.*name = "(.*)"$/\1/p'
      fi ;;
    ext2|ext3|ext4)
      ada debugfs || return 0
      debugfs -c -R "ls -p <$ino>" "$src" 2>/dev/null | awk -F/ 'NF>=7 && $2!="0" {print $6}' ;;
  esac
}
if ada xfs_db || ada debugfs; then
  dilihat=" "
  for d in /usr/lib64 /lib64 /usr/lib/x86_64-linux-gnu /lib/x86_64-linux-gnu /usr/lib /usr/bin /usr/sbin /bin /sbin /usr/libexec \
           /usr/local/bin /usr/local/sbin /usr/local/lib /etc /etc/ld.so.conf.d /etc/cron.d /etc/systemd/system /usr/lib/systemd/system \
           /lib/systemd/system /etc/pam.d /root /root/.ssh /var/spool/cron /lib64/security /usr/lib64/security /usr/lib/x86_64-linux-gnu/security; do
    [ -d "$d" ] || continue
    r=$(readlink -f "$d"); case "$dilihat" in *" $r "*) continue ;; esac; dilihat="$dilihat$r "
    bukan_mount_jaringan "$r" || continue
    mentah=$(isi_mentah "$r" | grep -vxE '\.|\.\.' | sort -u)
    [ -z "$mentah" ] && continue
    comm -23 <(printf '%s\n' "$mentah") <(ls -A "$r" 2>/dev/null | sort -u) \
      | grep -vE '^$|\.(tmp|swp|lock|pid|new)$|^\.?#|~$|^tmp\.|^sess_' | while read -r f; do
        # berkas yang baru saja dihapus bisa masih tercatat di disk: pastikan memang tidak bisa dibuka
        [ -e "$r/$f" ] && continue
        lapor TINGGI rootkit "berkas DISEMBUNYIKAN (ada di disk, tidak terlihat oleh ls/stat): $r/$f"
      done
  done
else
  lapor INFO rootkit "xfs_db/debugfs tidak ada: pemeriksaan berkas tersembunyi dilewati"
fi

# =============================================================================
# 5. Persistence: cron, systemd, profile, rc.local, udev, at
# =============================================================================
judul "5. Persistence"
awk '{print $2}' "$W/cron.txt" | while read -r f; do
  grep -nE "$POLA_JAHAT" "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*#' | cut -c1-300 | while read -r l; do
    lapor TINGGI persist "cron mencurigakan $f: $l"
  done
  [ -n "$(find "$f" -mmin -$MENIT 2>/dev/null)" ] && lapor SEDANG persist "cron diubah dalam $JAM jam: $f"
done
awk '{print $2}' "$W/cron.txt" | grep -E '^/var/spool/(cron|at)' | while read -r f; do
  n=$(grep -cvE '^[[:space:]]*(#|$)' "$f" 2>/dev/null)
  lapor INFO persist "crontab user $f: $n baris aktif"
done
while read -r u; do
  [ -f "$u" ] || continue
  grep -nE "$POLA_JAHAT" "$u" 2>/dev/null | cut -c1-300 | while read -r l; do lapor TINGGI persist "unit systemd mencurigakan $u: $l"; done
  ex=$(grep -hE '^(ExecStart|ExecStartPre|ExecStartPost)=' "$u" 2>/dev/null | head -1 | cut -d= -f2- | sed -E 's/^[-@!+:]+//' | awk '{print $1}')
  case "$ex" in /tmp/*|/var/tmp/*|/dev/shm/*|*/.*/*) lapor TINGGI persist "unit $u menjalankan program dari lokasi rawan: $ex" ;; esac
  [ -n "$(find "$u" -mmin -$MENIT 2>/dev/null)" ] && lapor SEDANG persist "unit systemd bukan-paket diubah dalam $JAM jam: $u (Exec: $ex)"
done < "$W/unit-bukan-paket.txt"
lapor INFO persist "$(wc -l < "$W/unit-bukan-paket.txt") unit systemd bukan dari paket (daftar: data/unit-bukan-paket.txt)"
find /etc/systemd/system -name '*.conf' -path '*.d/*' 2>/dev/null | while read -r f; do
  grep -qE '^Exec' "$f" && grep -nE "$POLA_JAHAT" "$f" | while read -r l; do lapor TINGGI persist "drop-in systemd mencurigakan $f: $l"; done
done
for f in /etc/rc.local /etc/rc.d/rc.local; do
  [ -f "$f" ] || continue
  n=$(grep -cvE '^[[:space:]]*(#|$|exit 0|touch /var/lock/subsys/local)' "$f")
  [ "$n" -gt 0 ] && lapor INFO persist "$f berisi $n baris perintah"
  grep -nE "$POLA_JAHAT" "$f" | while read -r l; do lapor TINGGI persist "$f mencurigakan: $l"; done
done
for f in /etc/profile /etc/profile.d/* /etc/bashrc /etc/bash.bashrc /etc/environment /etc/zshrc /root/.bashrc /root/.bash_profile /root/.profile /root/.bash_logout /root/.zshrc /home/*/.bashrc /home/*/.bash_profile /home/*/.profile; do
  [ -f "$f" ] || continue
  grep -nE "$POLA_JAHAT|alias (sudo|ssh|su|passwd)=['\"][^'\"]*(/tmp|/dev/shm|/\.|curl|wget|nc |tee )" "$f" 2>/dev/null | cut -c1-300 | while read -r l; do lapor TINGGI persist "skrip login mencurigakan $f: $l"; done
done
find /etc/profile.d -type f -mmin -$MENIT 2>/dev/null | while read -r f; do lapor SEDANG persist "profile.d baru/diubah: $f"; done
find /etc/udev/rules.d /lib/udev/rules.d /usr/lib/udev/rules.d -type f 2>/dev/null | while read -r f; do readlink -f "$f"; done | bukan_paket | while read -r f; do
  grep -qE 'RUN\+?=' "$f" && lapor SEDANG persist "aturan udev bukan-paket dengan RUN: $f ($(grep -hE 'RUN\+?=' "$f" | head -1 | cut -c1-150))"
done
find /etc/modules-load.d /etc/modprobe.d -type f 2>/dev/null | while read -r f; do readlink -f "$f"; done | bukan_paket | while read -r f; do
  lapor INFO persist "konfigurasi modul kernel bukan-paket: $f"
  grep -nE 'install .*(/tmp|/dev/shm|sh -c|curl|wget)' "$f" | while read -r l; do lapor TINGGI persist "modprobe install mencurigakan $f: $l"; done
done
ada atq && [ -n "$(atq 2>/dev/null)" ] && lapor SEDANG persist "ada job at terjadwal: $(atq | tr '\n' ';')"
for f in /etc/update-motd.d/* /etc/X11/xinit/xinitrc.d/* /etc/xdg/autostart/*; do
  [ -f "$f" ] && grep -nE "$POLA_JAHAT" "$f" | while read -r l; do lapor TINGGI persist "$f: $l"; done
done

# =============================================================================
# 6. Berkas mencurigakan
# =============================================================================
judul "6. Berkas mencurigakan"
for d in /tmp /var/tmp /dev/shm /run/shm /run/user /var/run/user /usr/local/tmp; do
  [ -d "$d" ] || continue
  find "$d" -xdev -type f -size -200M 2>/dev/null | while read -r f; do
    h=$(head -c 4 "$f" 2>/dev/null | od -An -tx1 | tr -d ' \n')
    case "$h" in 7f454c46) lapor TINGGI berkas "program ELF di folder sementara: $f ($(stat -c '%s byte, %y' "$f" | cut -d. -f1))"; continue ;; esac
    [ -x "$f" ] && grep -qE "$POLA_JAHAT" "$f" 2>/dev/null && lapor TINGGI berkas "skrip berbahaya di folder sementara: $f"
  done
  find "$d" -xdev -mindepth 1 -maxdepth 3 -type d \( -name '.*' -o -name '* ' -o -name ' *' \) 2>/dev/null \
    | grep -vE "/$TMP_DIKENAL(/|\$)" | while read -r f; do
    lapor SEDANG berkas "folder tersembunyi di folder sementara: $f"
  done
done
# nama folder aneh di lokasi sistem ("...", ". ", spasi)
cari /etc /root /usr /opt /var /tmp /boot /srv /home -xdev -maxdepth 8 \( -path /var/lib/mysql $PRUNE_NET $(for d in $VM_DIRS $EXTRA_VM_DIRS; do printf ' -o -path %s' "$d"; done) \) -prune -o \
     -type d \( -name '...' -o -name '.. ' -o -name '. ' -o -name ' ' -o -name '.. *' \) -print 2>/dev/null | head -20 | while read -r f; do
  lapor TINGGI berkas "folder bernama menyamar (teknik penyusup): '$f'"
done
# sisa miner (konfigurasi xmrig, berkas rilis) di folder umum
cari /root /home /tmp /var/tmp /dev/shm /opt /usr/local /var/lib/mysql /etc -xdev -maxdepth 3 \( -path "*/vm-pool" $PRUNE_NET -o -path /usr/local/virtualizor -o -path "$BASE_DIR" $(for d in $VM_DIRS $EXTRA_VM_DIRS; do printf ' -o -path %s' "$d"; done) \) -prune -o \
     -type f \( -name 'config.json' -o -name 'config_background.json' -o -name 'SHA256SUMS' -o -iname '*xmrig*' -o -iname '*xmr-stak*' -o -name 'pools.txt' \) -size -2M -print 2>/dev/null \
  | while read -r f; do
      if grep -qE '"(donate-level|pools|randomx|cpu-max-threads-hint|coin)"|xmrig|stratum\+' "$f" 2>/dev/null; then
        lapor TINGGI miner "sisa/berkas konfigurasi miner: $f ($(stat -c '%U %s byte, diubah %z' "$f" | cut -c1-60))"
      fi
    done
# program di folder sistem yang tidak dimiliki paket
for d in /usr/bin /usr/sbin /bin /sbin /usr/libexec /usr/lib/systemd /usr/lib64 /lib64; do
  [ -d "$d" ] && [ ! -L "$d" ] && find "$d" -maxdepth 1 -type f 2>/dev/null
done | while read -r f; do readlink -f "$f"; done | bukan_paket > "$W/bin-bukan-paket.txt"
while read -r f; do
  if [ -n "$(find "$f" -mmin -$MENIT 2>/dev/null)" ]; then lapor TINGGI berkas "program BARU di folder sistem, bukan dari paket: $f ($(stat -c %y "$f" | cut -d. -f1))"
  else echo "$f" >> "$W/bin-bukan-paket-lama.txt"; fi
done < "$W/bin-bukan-paket.txt"
[ -s "$W/bin-bukan-paket-lama.txt" ] && lapor INFO berkas "$(wc -l < "$W/bin-bukan-paket-lama.txt") berkas lama di folder sistem bukan dari paket (cek: data/bin-bukan-paket-lama.txt)"
find /usr/local/bin /usr/local/sbin /opt -maxdepth 2 -type f -mmin -$MENIT 2>/dev/null | grep -v "^$BASE_DIR" | head -30 | while read -r f; do
  lapor SEDANG berkas "program baru di /usr/local atau /opt: $f"
done
# SUID/SGID
snap_suid > "$W/suid.txt"
bukan_paket < "$W/suid.txt" | while read -r f; do
  case " $SUID_DIKENAL " in *" $f "*) continue ;; esac
  case "$f" in /tmp/*|/var/tmp/*|/dev/shm/*|/home/*|/root/*) lapor TINGGI berkas "SUID/SGID di lokasi rawan: $f" ;;
    *) lapor SEDANG berkas "SUID/SGID bukan dari paket: $f ($(stat -c '%U %a %y' "$f" | cut -d. -f1))" ;; esac
done
# atribut immutable (miner/penyusup mengunci cron & kunci SSH)
if ada lsattr; then
  for d in /etc /root /tmp /var/tmp /var/spool/cron /usr/bin /usr/sbin /usr/local/bin /home; do
    [ -d "$d" ] || continue
    if [ "$d" = /home ]; then lsattr -d /home/*/.ssh /home/*/.ssh/* 2>/dev/null
    elif [ "$d" = /etc ] || [ "$d" = /root ]; then lsattr -R "$d" 2>/dev/null | grep -vE '^/.*:$|^$'
    else lsattr "$d" 2>/dev/null; fi
  done | awk '$1 ~ /[ia]/ {print}' | grep -vE '\.000-canary' | head -30 | while read -r a f; do
    lapor SEDANG berkas "berkas dikunci chattr ($a): $f"
  done
fi
for b in chattr lsattr ps ss netstat top lsof find ls; do
  p=$(command -v $b 2>/dev/null) || continue
  p=$(readlink -f "$p")
  [ "$PKG" != none ] && ! grep -qxF "$p" "$W/milik-paket.txt" && lapor TINGGI rootkit "perkakas sistem $p bukan dari paket (kemungkinan diganti trojan)"
done
ada chattr || lapor SEDANG rootkit "perintah chattr hilang (miner sering menghapusnya agar tidak bisa dibuka kuncinya)"
# riwayat & anti-forensik
for h in /root /home/*; do
  f="$h/.bash_history"
  [ -L "$f" ] && lapor SEDANG forensik "$f adalah symlink ke $(readlink "$f") (riwayat disembunyikan)"
  [ -f "$f" ] || continue
  grep -nE "$POLA_JAHAT|history -c|unset HISTFILE|HISTSIZE=0|rm -rf? /var/log|shred .*log|rm -rf? .*\.bash_history" "$f" 2>/dev/null | cut -c1-200 > "$W/riwayat.tmp"
  if [ -s "$W/riwayat.tmp" ]; then
    n=$(wc -l < "$W/riwayat.tmp"); cp "$W/riwayat.tmp" "$W/riwayat-$(echo "$h" | tr / _).txt"
    if grep -qiE "$POLA_MINER" "$W/riwayat.tmp"; then
      lapor TINGGI riwayat "jejak pemasangan MINER di $f ($n baris, contoh: $(grep -iE "$POLA_MINER" "$W/riwayat.tmp" | head -2 | tr '\n' ' '))"
    else
      lapor SEDANG riwayat "$n perintah mencurigakan di $f (contoh: $(head -2 "$W/riwayat.tmp" | tr '\n' ' '))"
    fi
  fi
done
grep -hsE '^[^#]*(unset HISTFILE|HISTFILE=/dev/null|HISTSIZE=0)' /etc/profile /etc/profile.d/* /etc/bashrc /root/.bashrc | while read -r l; do
  lapor SEDANG forensik "riwayat shell dimatikan: $l"
done
for f in /var/log/wtmp /var/log/btmp /var/log/lastlog /var/log/secure /var/log/auth.log /var/log/messages; do
  [ -e "$f" ] || continue
  [ -s "$f" ] && continue
  case "$f" in */btmp) lapor INFO forensik "log kosong: $f (wajar setelah rotasi bila tidak ada login gagal)" ;;
    *) lapor SEDANG forensik "log kosong: $f (mungkin dihapus penyusup, atau baru dirotasi)" ;; esac
done
ada journalctl && { journalctl --list-boots -q --no-pager 2>/dev/null | head -1 | grep -q . || lapor SEDANG forensik "journal systemd kosong/tidak bisa dibaca"; }

# =============================================================================
# 7. Integritas paket (rpm -Va / dpkg --verify)
# =============================================================================
if [ "$SKIP_RPM" = 0 ]; then
  judul "7. Integritas paket"
  case "$PKG" in
    rpm)  rpm -Va --nodeps --noscripts 2>/dev/null > "$W/verifikasi-paket.txt" ;;
    dpkg) dpkg --verify 2>/dev/null > "$W/verifikasi-paket.txt" ;;
  esac
  if [ -s "$W/verifikasi-paket.txt" ]; then
    # karakter ke-3 '5' = isi berubah; kolom 2 'c' = berkas konfigurasi
    awk '$1 ~ /^..5/ && $2 != "c" {print $NF}' "$W/verifikasi-paket.txt" \
      | grep -E '^(/usr)?/(s?bin|lib|lib64|libexec)/|^/usr/lib/systemd/|^/etc/pam\.d/|/security/|/site-packages/|/dist-packages/' \
      | grep -vE '\.(pyc|pyo)$|/__pycache__/|/usr/lib/fontconfig/|/usr/lib/locale/|\.cache$' | while read -r f; do
        case " $INTEGRITAS_DIKENAL " in *" $f "*) lapor INFO integritas "berkas paket diubah oleh panel (dikenal): $f"; continue ;; esac
        lapor TINGGI integritas "isi berkas program berubah dari paket aslinya: $f ($(rpm -qf "$f" 2>/dev/null | head -1))"
      done
    awk '$1 ~ /^..5/ && $2 == "c" {print $NF}' "$W/verifikasi-paket.txt" | grep -E '^/etc/(ssh/sshd_config|pam\.d/|ld\.so|sudoers|security/|profile|bashrc|hosts|resolv\.conf|crontab)' | while read -r f; do
      lapor INFO integritas "berkas konfigurasi penting diubah dari bawaan paket: $f"
    done
    awk '$1=="missing" {print $NF}' "$W/verifikasi-paket.txt" | grep -E '/(s?bin)/' | while read -r f; do
      lapor SEDANG integritas "program milik paket hilang: $f"
    done
  fi
fi

# =============================================================================
# 8. Panel/web (Virtualizor, EMPS, situs di node)
# =============================================================================
judul "8. Webshell di panel/web"
POLA_WEBSHELL='eval[[:space:]]*\([[:space:]]*(base64_decode|gzinflate|gzuncompress|str_rot13|strrev|rawurldecode|hex2bin)|assert[[:space:]]*\([[:space:]]*\$_(POST|GET|REQUEST|COOKIE)|(system|shell_exec|passthru|exec|popen|proc_open|pcntl_exec)[[:space:]]*\([[:space:]]*\$_(POST|GET|REQUEST|COOKIE|SERVER)|preg_replace[[:space:]]*\([^)]*/e["'"'"']|FilesMan|WSOsetcookie|b374k|IndoXploit|\bc99sh|r57shell|AlfaTeam|ALFA_DATA|tinyfilemanager|Tiny File Manager|\$\{"\\x47LOBALS"\}|create_function[[:space:]]*\([^)]*\$_|gzinflate\(base64_decode|\$_(POST|GET|REQUEST)\[[^]]+\][[:space:]]*\([[:space:]]*\$_(POST|GET|REQUEST)|move_uploaded_file[[:space:]]*\([[:space:]]*\$_FILES[^;]*\$_(GET|POST|REQUEST)'
WEB_DIRS=""
for d in /usr/local/virtualizor /usr/local/emps/www /usr/local/emps/html /var/www /usr/share/nginx /home/*/public_html; do bukan_mount_jaringan "$d" && [ -d "$d" ] && WEB_DIRS="$WEB_DIRS $d"; done
if [ -n "$WEB_DIRS" ]; then
  find $WEB_DIRS -xdev -type f \( -iname '*.php' -o -iname '*.phtml' -o -iname '*.phar' -o -iname '*.php[0-9]' -o -iname '*.inc' -o -iname '*.ico' -o -iname '*.suspected' \) -size -3M 2>/dev/null > "$W/php.txt"
  while read -r f; do
    head -c 400 "$f" 2>/dev/null | grep -qE 'ionCube|ICB0|extension_loaded\(.ionCube' && continue    # berkas tersandi resmi
    case "$f" in *.ico) head -c 200 "$f" | grep -q '<?php' && lapor TINGGI webshell "kode PHP di dalam .ico: $f"; continue ;; esac
    m=$(grep -oE "$POLA_WEBSHELL" "$f" 2>/dev/null | head -1)
    [ -n "$m" ] && lapor TINGGI webshell "pola webshell '$m' di $f ($(stat -c %y "$f" | cut -d. -f1))"
  done < "$W/php.txt"
  find $WEB_DIRS -xdev -type f -iname '*.php' -mmin -$MENIT 2>/dev/null | grep -vE '/(cache|tmp|sessions?)/' | head -30 | while read -r f; do
    lapor INFO webshell "PHP diubah dalam $JAM jam (cek apakah dari update resmi): $f"
  done
  lapor INFO webshell "$(wc -l < "$W/php.txt") berkas PHP diperiksa di:$WEB_DIRS"
fi
# proses web yang menjalankan shell
awk '$3 ~ /^(emps|nginx|apache|www-data|nobody)$/ && $6 ~ /^(sh|bash|dash|python[0-9.]*|perl|nc|ncat|socat|curl|wget)$/' "$W/ps.txt" | while read -r pid ppid user cpu et comm args; do
  lapor TINGGI webshell "user web $user menjalankan $comm (pid $pid): $args"
done

# =============================================================================
# 9. Ransomware
# =============================================================================
judul "9. Ransomware"
CARI_DIRS="/root /etc /opt /var/lib/libvirt /var/virtualizor /usr/local/virtualizor /srv /mnt /media /backup"
for d in $VM_DIRS $EXTRA_VM_DIRS /home; do CARI_DIRS="$CARI_DIRS $d"; done
ADA_DIRS=""; for d in $CARI_DIRS; do bukan_mount_jaringan "$d" && [ -d "$d" ] && ADA_DIRS="$ADA_DIRS $d"; done
# 9a. catatan tebusan
cari / $ADA_DIRS -xdev -maxdepth 4 \( -path /proc $PRUNE_NET \) -prune -o -type f \( -iname '*decrypt*' -o -iname '*how_to_*' -o -iname '*how-to-*' -o -iname 'restore*files*' -o -iname '*recover*files*' \
     -o -iname '*_readme.txt' -o -iname 'readme_for_*' -o -iname '*ransom*' -o -iname '!!!*' -o -iname '*.hta' -o -iname '*unlock*files*' \
     -o -iname 'akira_readme*' -o -iname 'readme.blacksuit*' -o -iname '*restore-my-files*' -o -iname '*-readme.txt' -o -iname '*_info.txt' -o -iname 'read_me*.txt' \
     -o -iname '*.args' -o -iname '*encrypted*' \) -size -2M 2>/dev/null | grep -vE '^/(proc|sys|usr/share|usr/lib|usr/lib64|usr/bin|usr/sbin|usr/libexec|bin|sbin|lib|lib64)/|/site-packages/|/node_modules/|/python[0-9.]+/' | sort -u | head -50 | while read -r f; do
  if grep -qiaE 'bitcoin|\bbtc\b|monero|tor browser|\.onion|decrypt(ion)? (tool|key|software)|your (files|data|network) (are|is|has been|have been) (encrypted|locked)|ransom' "$f" 2>/dev/null; then
    lapor TINGGI ransomware "CATATAN TEBUSAN: $f ($(stat -c %y "$f" | cut -d. -f1))"
  else
    lapor INFO ransomware "nama berkas mirip catatan tebusan (isi tidak cocok): $f"
  fi
done
# 9b. ekstensi berkas terenkripsi
POLA_EXT=$(printf '%s\n' $RANSOM_EXT | sed 's/.*/\\.&$/' | paste -sd'|')
cari $ADA_DIRS -xdev \( -path /proc $PRUNE_NET \) -prune -o -type f -size +0 -print 2>/dev/null | grep -iE "$POLA_EXT" | grep -vE '\.(pem|key)\.enc$|/usr/share/|\.git/' > "$W/ext-ransom.txt"
if [ -s "$W/ext-ransom.txt" ]; then
  n=$(wc -l < "$W/ext-ransom.txt")
  if [ "$n" -ge 20 ]; then lapor TINGGI ransomware "$n berkas berekstensi ransomware (contoh: $(head -3 "$W/ext-ransom.txt" | tr '\n' ' '); daftar: data/ext-ransom.txt)"
  else while read -r f; do lapor SEDANG ransomware "berkas berekstensi ransomware: $f"; done < "$W/ext-ransom.txt"; fi
fi
# 9c. header disk VM & berkas backup (ransomware hypervisor mengenkripsi awal berkas)
{
  grep -hoE "<source (file|dev)='[^']+'" /etc/libvirt/qemu/*.xml 2>/dev/null | sed -E "s/<source (file|dev)='//; s/'$//"
  for d in $VM_DIRS $EXTRA_VM_DIRS; do bukan_mount_jaringan "$d" && [ -d "$d" ] && cari "$d" -maxdepth 3 -type f \( -iname '*.qcow2' -o -iname '*.img' -o -iname '*.raw' -o -iname '*.vmdk' -o -iname '*.vdi' -o -iname '*.vhd*' -o -iname '*.gz' -o -iname '*.zst' -o -iname '*.tar' -o -iname '*.iso' -o -iname '*.inf' \) 2>/dev/null; done
} | sort -u > "$W/disk-vm.txt"
python3 - "$W/disk-vm.txt" >> "$LAP.disk" 2>/dev/null <<'PY'
import sys, os, math, stat
def ent(b):
    if not b: return 0.0
    c = [0]*256
    for x in b: c[x] += 1
    n = len(b); return -sum(v/n*math.log2(v/n) for v in c if v)
def kenal(h, name):
    if h[:4] == b'QFI\xfb': return 'qcow2'
    if h[:2] == b'\x1f\x8b': return 'gzip'
    if h[:4] == b'\x28\xb5\x2f\xfd': return 'zstd'
    if h[:6] == b'\xfd7zXZ\x00': return 'xz'
    if h[:4] == b'\x04\x22\x4d\x18': return 'lz4'
    if len(h) > 262 and h[257:262] == b'ustar': return 'tar'
    if h[:6] == b'LUKS\xba\xbe': return 'luks'
    if h[:4] == b'KDMV' or h[:21] == b'# Disk DescriptorFile': return 'vmdk'
    if h[:8] == b'conectix' or h[:8] == b'vhdxfile': return 'vhd'
    if len(h) >= 0x8006 and h[0x8001:0x8006] == b'CD001': return 'iso'
    if len(h) >= 1024 and h[512:520] == b'EFI PART': return 'gpt'
    if len(h) >= 1024 and (h[536:544] == b'LVM2 001' or h[512:520] == b'LABELONE'): return 'lvm'
    if h[:4] == b'XFSB': return 'xfs'
    if len(h) >= 1082 and h[1080:1082] == b'\x53\xef': return 'ext'
    if h[3:11] == b'NTFS    ': return 'ntfs'
    if len(h) >= 4096 and h[4086:4096] in (b'SWAPSPACE2', b'SWAP-SPACE'): return 'swap'
    if len(h) >= 512 and h[510:512] == b'\x55\xaa': return 'mbr'
    if h[:512].count(0) == 512: return 'kosong'
    return None
for p in (l.strip() for l in open(sys.argv[1])):
    if not p or not os.path.exists(p): continue
    try:
        st = os.stat(p)
        with open(p, 'rb') as f: h = f.read(65536)
    except Exception as e:
        print(f"INFO\tdisk\ttidak bisa dibaca: {p} ({e})"); continue
    name = os.path.basename(p).lower()
    if st.st_size == 0 or not stat.S_ISREG(st.st_mode) and not stat.S_ISBLK(st.st_mode): continue
    if name.endswith('.inf'):
        txt = sum(1 for x in h[:4096] if 9 <= x <= 126) / max(1, len(h[:4096]))
        if txt < 0.85: print(f"TINGGI\transomware\tberkas .inf backup Virtualizor bukan teks lagi (terenkripsi?): {p}")
        continue
    k = kenal(h, name)
    e = ent(h[:65536])
    want = None
    for ext, typ in (('.qcow2','qcow2'),('.gz','gzip'),('.zst','zstd'),('.tar','tar'),('.iso','iso'),('.vmdk','vmdk')):
        if name.endswith(ext): want = typ
    if want and k != want and not (want == 'vmdk' and k in ('mbr','gpt','kosong')) and not (want == 'iso' and k in ('mbr','gpt')):
        print(f"TINGGI\transomware\theader {p} bukan {want} (terbaca: {k or 'tidak dikenal'}, entropi {e:.2f}) — kemungkinan terenkripsi/rusak"); continue
    if k is None and e > 7.5:
        print(f"TINGGI\transomware\tdisk {p} berawal data acak (entropi {e:.2f}), tidak ada tanda partisi/filesystem — kemungkinan terenkripsi")
    elif k is None and e >= 1.0:
        print(f"INFO\tdisk\tdisk {p}: format awal tidak dikenali (entropi {e:.2f})")
print(f"INFO\tdisk\theader disk/backup diperiksa")
PY
if [ -s "$LAP.disk" ]; then
  n=$(grep -c . "$W/disk-vm.txt")
  grep -v 'header disk/backup diperiksa' "$LAP.disk" | while IFS=$'\t' read -r lv kt ps; do lapor "$lv" "$kt" "$ps"; done
  lapor INFO disk "$n berkas disk VM/backup diperiksa header-nya"
else
  ada python3 || lapor SEDANG disk "python3 tidak ada, pemeriksaan header disk VM dilewati"
fi
rm -f "$LAP.disk"
# konfigurasi VM & berkas teks penting masih teks biasa?
for f in /etc/libvirt/qemu/*.xml /etc/passwd /etc/group /etc/hosts /etc/fstab /etc/ssh/sshd_config /etc/crontab /etc/os-release; do
  [ -f "$f" ] || continue
  head -c 4096 "$f" | LC_ALL=C grep -qaP '[^\x09\x0a\x0d\x20-\x7e\x80-\xff]{8}' && lapor TINGGI ransomware "berkas teks penting berisi data biner (terenkripsi?): $f"
done
# proses asing yang membuka berkas disk VM
for d in /proc/[0-9]*; do
  pid=${d#/proc/}; [ "$pid" = "$SELF_PID" ] && continue
  comm=$(cat "$d/comm" 2>/dev/null) || continue
  case " $ALLOW_DISK_PROC " in *" $comm "*) continue ;; esac
  for fd in "$d"/fd/*; do
    t=$(readlink "$fd" 2>/dev/null) || continue
    for v in $VM_DIRS $EXTRA_VM_DIRS; do
      case "$t" in *.log|*.xml|*.inf|*.txt|*.pid|*.lock) continue ;; esac
      case "$t" in "$v"/*) lapor TINGGI ransomware "proses asing membuka disk VM: pid=$pid comm=$comm exe=$(readlink $d/exe 2>/dev/null) berkas=$t"; break 2 ;; esac
    done
  done
done
# ledakan perubahan berkas dalam 1 jam (tanda enkripsi massal)
n=$(cari /root /etc /opt /home -xdev \( -path /proc $PRUNE_NET \) -prune -o -type f -mmin -60 -print 2>/dev/null | grep -vE "$(echo $VM_DIRS $EXTRA_VM_DIRS | sed 's/ /|/g')|^$BASE_DIR|/\.cache/" | wc -l)
[ "$n" -gt 1000 ] && lapor SEDANG ransomware "$n berkas berubah dalam 1 jam terakhir di /root /etc /opt /home (cek apakah wajar)"
# canary
if [ -s "$STATE/canary.sha256" ]; then
  sha256sum -c --quiet "$STATE/canary.sha256" > "$W/canary.txt" 2>&1 \
    && lapor INFO ransomware "berkas canary utuh ($(wc -l < "$STATE/canary.sha256") berkas)" \
    || lapor TINGGI ransomware "BERKAS CANARY BERUBAH/HILANG: $(tr '\n' ' ' < "$W/canary.txt")"
fi
# perkakas enkripsi/penghapus yang sedang jalan di luar kebiasaan
awk '$6 ~ /^(openssl|gpg|gpg2|ccrypt|aescrypt|7z|7za|zip|shred|wipe|srm|cryptsetup)$/' "$W/ps.txt" | while read -r pid ppid user cpu et comm args; do
  lapor SEDANG ransomware "perkakas enkripsi/penghapus sedang jalan: pid=$pid $comm $args"
done
# snapshot/backup dihapus massal oleh orang lain: cukup dicatat jumlah snapshot libvirt
ada virsh && lapor INFO disk "VM terdaftar: $(virsh list --all --name 2>/dev/null | grep -c .), berjalan: $(virsh list --name 2>/dev/null | grep -c .)"

# =============================================================================
# 10. ClamAV (opsional)
# =============================================================================
if [ "$CLAMAV" = 1 ]; then
  judul "10. ClamAV"
  if ada clamscan; then
    clamscan -r -i --no-summary --max-filesize=50M --max-scansize=200M /tmp /var/tmp /dev/shm /root /etc /usr/local /opt $WEB_DIRS 2>/dev/null > "$W/clamav.txt"
    grep -E 'FOUND$' "$W/clamav.txt" | while read -r l; do lapor TINGGI clamav "$l"; done
  else
    lapor INFO clamav "clamscan tidak terpasang (dnf install clamav clamav-update; freshclam)"
  fi
fi

# =============================================================================
# 11. Bandingkan dengan baseline
# =============================================================================
if [ -d "$STATE/baseline" ]; then
  judul "11. Perubahan sejak baseline ($(cat "$STATE/baseline/WAKTU" 2>/dev/null))"
  for f in listen unit-bukan-paket cron ssh-keys modul users suid; do
    [ -f "$STATE/baseline/$f.txt" ] && [ -f "$W/$f.txt" ] || continue
    comm -13 <(sort "$STATE/baseline/$f.txt") <(sort "$W/$f.txt") | head -30 | while read -r l; do
      case "$f" in ssh-keys|users|modul) lv=TINGGI ;; *) lv=SEDANG ;; esac
      lapor "$lv" baseline "BARU di $f: $l"
    done
    comm -23 <(sort "$STATE/baseline/$f.txt") <(sort "$W/$f.txt") | head -10 | while read -r l; do
      lapor INFO baseline "hilang dari $f: $l"
    done
  done
else
  lapor INFO baseline "belum ada baseline (jalankan --baseline saat node bersih agar perubahan berikutnya terdeteksi)"
fi

fi  # akhir bagian keamanan

# =============================================================================
# Ringkasan
# =============================================================================
T=$(grep -c '^TINGGI' "$LAP"); S=$(grep -c '^SEDANG' "$LAP"); I=$(grep -c '^INFO' "$LAP")
{
  echo "malscan-kvmnode $VERSION"
  echo "host     : $HOST"
  echo "waktu    : $TS (jendela $JAM jam)"
  echo "kernel   : $(uname -r)"
  echo "hasil    : TINGGI=$T SEDANG=$S INFO=$I"
  echo "kesehatan: $KES_RING"
  KT=$(grep -cE '^(TINGGI|SEDANG)	kesehatan' "$LAP"); echo "masalah kesehatan: $KT  |  temuan keamanan: $(grep -vE '^INFO|	kesehatan	' "$LAP" | grep -c .)"
  echo
  [ "$T" -gt 0 ] && { echo "== TINGGI =="; grep '^TINGGI' "$LAP" | cut -f2- | sed 's/\t/: /'; echo; }
  [ "$S" -gt 0 ] && { echo "== SEDANG =="; grep '^SEDANG' "$LAP" | cut -f2- | sed 's/\t/: /'; echo; }
} > "$OUT/ringkasan.txt"
ln -sfn "$OUT" "$BASE_DIR/hasil/terakhir"
chmod -R go-rwx "$BASE_DIR/hasil" 2>/dev/null
# simpan 30 hasil terakhir saja
ls -1d "$BASE_DIR"/hasil/2* 2>/dev/null | sort | head -n -30 | xargs -r rm -rf
printf '\n%sRINGKASAN%s %s: %sTINGGI=%s%s  %sSEDANG=%s%s  INFO=%s\n' "$H" "$N" "$HOST" "$M" "$T" "$N" "$K" "$S" "$N" "$I"
echo "laporan : $OUT/ringkasan.txt"

# ---------- email ringkasan (--email) ----------
if [ "$KIRIM_EMAIL" = 1 ]; then
  if [ -z "$EMAIL_KE" ] || [ -z "$EMAIL_DARI" ]; then
    echo "email : EMAIL_KE/EMAIL_DARI belum diisi di $KONF" >&2
  elif [ "$EMAIL_HANYA_MASALAH" = 1 ] && [ "$T" -eq 0 ] && [ "$S" -eq 0 ]; then
    echo "email : tidak dikirim (bersih, EMAIL_HANYA_MASALAH=1)"
  elif ! command -v python3 >/dev/null; then
    echo "email : python3 tidak ada" >&2
  else
    if [ "$T" -gt 0 ]; then tanda="[TINGGI]"; elif [ "$S" -gt 0 ]; then tanda="[SEDANG]"; else tanda="[BERSIH]"; fi
    SUBJ="$tanda malscan-kvmnode $HOST: TINGGI=$T SEDANG=$S INFO=$I — $(date +%F)" \
    RING="$OUT/ringkasan.txt" LAPF="$LAP" HASILDIR="$OUT" BASED="$BASE_DIR" NODE="$HOST" \
    EMAIL_KE="$EMAIL_KE" EMAIL_DARI="$EMAIL_DARI" SMTP_HOST="$SMTP_HOST" SMTP_PORT="$SMTP_PORT" \
    SMTP_USER="$SMTP_USER" SMTP_PASS="$SMTP_PASS" python3 - <<'PYEOF' && echo "email : terkirim ke $EMAIL_KE" || echo "email : GAGAL dikirim" >&2
import os, smtplib, ssl
from email.message import EmailMessage
from email.utils import formatdate, make_msgid
e = os.environ
m = EmailMessage()
m["Subject"] = e["SUBJ"]; m["From"] = e["EMAIL_DARI"]; m["To"] = ", ".join(e["EMAIL_KE"].split())
m["Date"] = formatdate(localtime=True); m["Message-ID"] = make_msgid(domain=e["EMAIL_DARI"].split("@")[-1])
body = open(e["RING"], encoding="utf-8", errors="replace").read()
body += ("\n== lokasi di node " + e["NODE"] + " ==\n"
         "folder hasil : " + e["HASILDIR"] + "\n"
         "laporan      : " + e["LAPF"] + "\n"
         "hasil terakhir: " + e["BASED"] + "/hasil/terakhir\n"
         "semua hasil  : " + e["BASED"] + "/hasil/ (30 terakhir)\n")
m.set_content(body)
data = open(e["LAPF"], "rb").read()
if data:
    m.add_attachment(data, maintype="text", subtype="tab-separated-values", filename=e["NODE"] + "-laporan.tsv")
port = int(e.get("SMTP_PORT") or 25); host = e.get("SMTP_HOST") or "localhost"
ctx = ssl.create_default_context()
s = smtplib.SMTP_SSL(host, port, timeout=60, context=ctx) if port == 465 else smtplib.SMTP(host, port, timeout=60)
s.ehlo()
if port != 465 and s.has_extn("starttls"):
    s.starttls(context=ctx); s.ehlo()
if e.get("SMTP_USER"):
    s.login(e["SMTP_USER"], e.get("SMTP_PASS", ""))
s.send_message(m); s.quit()
PYEOF
  fi
fi
[ "$T" -gt 0 ] && exit 2
[ "$S" -gt 0 ] && exit 1
exit 0
