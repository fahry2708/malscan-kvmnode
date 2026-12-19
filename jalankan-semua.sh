#!/usr/bin/env bash
# =============================================================================
# jalankan-semua.sh — jalankan malscan-kvmnode di banyak node lewat SSH
# lalu kumpulkan ringkasannya di satu tempat.
#
# Pemakaian:
#   ./jalankan-semua.sh [-f nodes.conf] [-j PARALEL] [-o FOLDER] [-- opsi-malscan...]
#
# Format nodes.conf (satu node per baris, # untuk komentar):
#   nama  host  [port]  [user]
#   node1 192.0.2.11 22   root
#   node2 192.0.2.12 2222
#
# Contoh:
#   ./jalankan-semua.sh                       # pindai lengkap semua node
#   ./jalankan-semua.sh -- --cepat            # tanpa verifikasi paket
#   ./jalankan-semua.sh -- --baseline         # buat baseline di semua node
# =============================================================================
set -uo pipefail
DIR=$(cd "$(dirname "$0")" && pwd)
NODES="$DIR/nodes.conf"
PARALEL=4
OUTBASE="$DIR/hasil-node"
SCRIPT="$DIR/malscan-kvmnode.sh"
REMOTE_DIR="/opt/malscan-kvmnode"
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=30 -o StrictHostKeyChecking=accept-new)

while [ $# -gt 0 ]; do
  case "$1" in
    -f) NODES="$2"; shift ;;
    -j) PARALEL="$2"; shift ;;
    -o) OUTBASE="$2"; shift ;;
    --) shift; break ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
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

satu_node() {
  local nama=$1 host=$2 port=${3:-22} user=${4:-root}
  local d="$OUT/$nama" t=( "${SSH_OPTS[@]}" -p "$port" )
  mkdir -p "$d"
  if ! scp -q "${SSH_OPTS[@]}" -P "$port" "$SCRIPT" "$user@$host:/tmp/.malscan-kvmnode.$$" 2>"$d/galat.txt"; then
    echo "$nama GAGAL-SALIN" > "$d/status"; return
  fi
  # shellcheck disable=SC2029
  ssh -n "${t[@]}" "$user@$host" "mkdir -p $REMOTE_DIR && install -m 700 /tmp/.malscan-kvmnode.$$ $REMOTE_DIR/malscan-kvmnode.sh && rm -f /tmp/.malscan-kvmnode.$$ && $REMOTE_DIR/malscan-kvmnode.sh -q ${ARGS[*]:-}" > "$d/keluaran.txt" 2>>"$d/galat.txt"
  local rc=$?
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

printf '\n%-16s %-10s %7s %7s %6s\n' NODE STATUS TINGGI SEDANG INFO | tee "$OUT/RINGKASAN.txt"
for d in "$OUT"/*/; do
  nama=$(basename "$d")
  st=$(awk '{print $2}' "$d/status" 2>/dev/null || echo ?)
  T=$(grep -c '^TINGGI' "$d/laporan.tsv" 2>/dev/null); S=$(grep -c '^SEDANG' "$d/laporan.tsv" 2>/dev/null); I=$(grep -c '^INFO' "$d/laporan.tsv" 2>/dev/null)
  printf '%-16s %-10s %7s %7s %6s\n' "$nama" "$st" "${T:-0}" "${S:-0}" "${I:-0}"
done | sort | tee -a "$OUT/RINGKASAN.txt"
echo
if grep -h '^TINGGI' "$OUT"/*/laporan.tsv >/dev/null 2>&1; then
  echo "== TEMUAN TINGGI ==" | tee -a "$OUT/RINGKASAN.txt"
  for d in "$OUT"/*/; do
    grep '^TINGGI' "$d/laporan.tsv" 2>/dev/null | cut -f2- | sed "s|^|$(basename "$d"): |; s/\t/: /" | tee -a "$OUT/RINGKASAN.txt"
  done
fi
echo "detail per node: $OUT/<node>/laporan.tsv"
grep -qE ' (TINGGI|GAGAL|GALAT)' "$OUT"/*/status 2>/dev/null && exit 2
grep -q ' SEDANG' "$OUT"/*/status 2>/dev/null && exit 1
exit 0
