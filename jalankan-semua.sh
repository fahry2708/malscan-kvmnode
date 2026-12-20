#!/usr/bin/env bash
# =============================================================================
# jalankan-semua.sh — jalankan malscan-kvmnode di banyak node lewat SSH,
# kumpulkan ringkasannya, dan (opsional) kirim lewat email.
#
# Pemakaian:
#   ./jalankan-semua.sh [-f nodes.conf] [-j PARALEL] [-o FOLDER] [-e EMAIL] [-- opsi-malscan...]
#
# Format nodes.conf (satu node per baris, # untuk komentar):
#   nama  host  [port]  [user]
#   node1 192.0.2.11 22   root
#
# Contoh:
#   ./jalankan-semua.sh                        # pindai lengkap semua node
#   ./jalankan-semua.sh -- --cepat             # tanpa verifikasi paket
#   ./jalankan-semua.sh -- --kesehatan         # hanya kesehatan server
#   ./jalankan-semua.sh -- --baseline          # buat baseline di semua node
#   ./jalankan-semua.sh -e admin@example.com   # kirim ringkasan lewat email
#
# Email bisa juga diatur di jalankan-semua.conf (lihat jalankan-semua.conf.example).
# =============================================================================
set -uo pipefail
DIR=$(cd "$(dirname "$0")" && pwd)
NODES="$DIR/nodes.conf"
PARALEL=4
OUTBASE="$DIR/hasil-node"
SCRIPT="$DIR/malscan-kvmnode.sh"
REMOTE_DIR="/opt/malscan-kvmnode"
SIMPAN=60                     # jumlah hasil-node yang disimpan
EMAIL_KE=""
EMAIL_DARI="malscan-kvmnode@$(hostname -f 2>/dev/null || hostname)"
SMTP_HOST="localhost"; SMTP_PORT=25; SMTP_USER=""; SMTP_PASS=""
EMAIL_HANYA_MASALAH=0
[ -r "$DIR/jalankan-semua.conf" ] && . "$DIR/jalankan-semua.conf"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=30 -o StrictHostKeyChecking=accept-new)

while [ $# -gt 0 ]; do
  case "$1" in
    -f) NODES="$2"; shift ;;
    -j) PARALEL="$2"; shift ;;
    -o) OUTBASE="$2"; shift ;;
    -e) EMAIL_KE="$2"; shift ;;
    --) shift; break ;;
    -h|--help) sed -n '2,21p' "$0"; exit 0 ;;
    *) echo "opsi tidak dikenal: $1" >&2; exit 64 ;;
  esac
  shift
done
ARGS=("$@")
[ -r "$NODES" ] || { echo "daftar node tidak ada: $NODES (lihat nodes.conf.example)" >&2; exit 64; }
[ -r "$SCRIPT" ] || { echo "skrip tidak ada: $SCRIPT" >&2; exit 64; }

TS=$(date +%Y%m%d-%H%M%S)
OUT="$OUTBASE/$TS"
mkdir -p "$OUT"
exec 9>"$OUTBASE/.kunci"
flock -n 9 || { echo "jalankan-semua.sh lain masih berjalan" >&2; exit 75; }

satu_node() {
  local nama=$1 host=$2 port=${3:-22} user=${4:-root}
  local d="$OUT/$nama" t=( "${SSH_OPTS[@]}" -p "$port" ) s rc
  mkdir -p "$d"
  if ! scp -q "${SSH_OPTS[@]}" -P "$port" "$SCRIPT" "$user@$host:/tmp/.malscan-kvmnode.$$" 2>"$d/galat.txt"; then
    echo "$nama GAGAL-SALIN" > "$d/status"; return
  fi
  # shellcheck disable=SC2029
  ssh -n "${t[@]}" "$user@$host" "mkdir -p $REMOTE_DIR && install -m 700 /tmp/.malscan-kvmnode.$$ $REMOTE_DIR/malscan-kvmnode.sh && rm -f /tmp/.malscan-kvmnode.$$ && $REMOTE_DIR/malscan-kvmnode.sh -q ${ARGS[*]:-}" > "$d/keluaran.txt" 2>>"$d/galat.txt"
  rc=$?
  ssh -n "${t[@]}" "$user@$host" "cat $REMOTE_DIR/hasil/terakhir/laporan.tsv" > "$d/laporan.tsv" 2>/dev/null
  ssh -n "${t[@]}" "$user@$host" "cat $REMOTE_DIR/hasil/terakhir/ringkasan.txt" > "$d/ringkasan.txt" 2>/dev/null
  case $rc in 0) s=BERSIH ;; 1) s=SEDANG ;; 2) s=TINGGI ;; 255) s=GAGAL-SSH ;; *) s="GALAT-$rc" ;; esac
  echo "$nama $s" > "$d/status"
}

echo "malscan-kvmnode: $(grep -cvE '^[[:space:]]*(#|$)' "$NODES") node, paralel $PARALEL, hasil di $OUT"
n=0
while read -r nama host port user _; do
  case "$nama" in ''|\#*) continue ;; esac
  satu_node "$nama" "$host" "${port:-22}" "${user:-root}" &
  n=$((n+1))
  if [ "$n" -ge "$PARALEL" ]; then wait -n 2>/dev/null || wait; n=$((n-1)); fi
done < "$NODES"
wait

# ---------- ringkasan --------------------------------------------------------
{
  printf 'malscan-kvmnode — %s — %s node\n\n' "$(date '+%F %T')" "$(ls -1d "$OUT"/*/ | wc -l)"
  printf '%-12s %-10s %6s %6s %5s  %s\n' NODE STATUS TINGGI SEDANG INFO KESEHATAN
  for d in "$OUT"/*/; do
    nama=$(basename "$d")
    st=$(awk '{print $2}' "$d/status" 2>/dev/null || echo ?)
    T=$(grep -c '^TINGGI' "$d/laporan.tsv" 2>/dev/null); S=$(grep -c '^SEDANG' "$d/laporan.tsv" 2>/dev/null); I=$(grep -c '^INFO' "$d/laporan.tsv" 2>/dev/null)
    K=$(awk -F'\t' '$2=="kesehatan" && $3 ~ /^uptime/ {print $3}' "$d/laporan.tsv" 2>/dev/null | sed -E 's/^uptime [^,]+, //')
    printf '%-12s %-10s %6s %6s %5s  %s\n' "$nama" "$st" "${T:-0}" "${S:-0}" "${I:-0}" "$K"
  done | sort
  for lv in TINGGI SEDANG; do
    if cat "$OUT"/*/laporan.tsv 2>/dev/null | grep -q "^$lv"; then
      printf '\n== TEMUAN %s ==\n' "$lv"
      for d in "$OUT"/*/; do
        grep "^$lv" "$d/laporan.tsv" 2>/dev/null | cut -f2- | sed "s|^|$(basename "$d"): |; s/\t/: /" | cut -c1-400
      done
    fi
  done
  for d in "$OUT"/*/; do
    st=$(awk '{print $2}' "$d/status" 2>/dev/null)
    case "$st" in GAGAL*|GALAT*) printf '\n%s: %s — %s\n' "$(basename "$d")" "$st" "$(head -c 300 "$d/galat.txt" 2>/dev/null)" ;; esac
  done
  printf '\n== lokasi\n'
  printf 'server pengumpul : %s\n' "$(hostname -f 2>/dev/null || hostname)"
  printf 'folder hasil     : %s\n' "$OUT"
  printf 'detail per node  : %s/<node>/laporan.tsv dan ringkasan.txt\n' "$OUT"
  printf 'hasil terakhir   : %s/terakhir\n' "$OUTBASE"
  printf 'di tiap node     : /opt/malscan-kvmnode/hasil/terakhir/ (data mentah di data/)\n'
  printf 'karantina node   : /opt/malscan-kvmnode/karantina/ (tiap folder punya manifest.tsv)\n'
} > "$OUT/RINGKASAN.txt"
cat "$OUT/RINGKASAN.txt"
ln -sfn "$OUT" "$OUTBASE/terakhir"
ls -1d "$OUTBASE"/2* 2>/dev/null | sort | head -n -"$SIMPAN" | xargs -r rm -rf

# ---------- email ------------------------------------------------------------
if [ -n "$EMAIL_KE" ]; then
  TT=$(cat "$OUT"/*/laporan.tsv 2>/dev/null | grep -c '^TINGGI')
  SS=$(cat "$OUT"/*/laporan.tsv 2>/dev/null | grep -c '^SEDANG')
  GG=$(cat "$OUT"/*/status 2>/dev/null | grep -cE ' (GAGAL|GALAT)')
  if [ "$EMAIL_HANYA_MASALAH" = 1 ] && [ "$TT" = 0 ] && [ "$SS" = 0 ] && [ "$GG" = 0 ]; then
    echo "email: tidak dikirim (semua bersih)"
  else
    if [ "$TT" -gt 0 ] || [ "$GG" -gt 0 ]; then tanda="[TINGGI]"; elif [ "$SS" -gt 0 ]; then tanda="[SEDANG]"; else tanda="[BERSIH]"; fi
    export EMAIL_KE EMAIL_DARI SMTP_HOST SMTP_PORT SMTP_USER SMTP_PASS
    export SUBJ="$tanda malscan-kvmnode: TINGGI=$TT SEDANG=$SS gagal=$GG — $(ls -1d "$OUT"/*/ | wc -l) node — $(date +%F)"
    if python3 "$DIR/kirim-email.py" "$OUT"; then echo "email: terkirim ke $EMAIL_KE"; else echo "email: GAGAL dikirim" >&2; fi
  fi
fi

grep -qE ' (TINGGI|GAGAL|GALAT)' "$OUT"/*/status 2>/dev/null && exit 2
grep -q ' SEDANG' "$OUT"/*/status 2>/dev/null && exit 1
exit 0
