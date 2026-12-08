#!/bin/bash
# run-session.sh — jalankan SATU sesi inference FLOP testnet berbayar yang menghasilkan voucher.
#
# Cara pakai (dari root repo):
#   export FLOP_AGENT="<alamat-SS58-kamu>"
#   export FLOP_KEYSTORE="$HOME/.flop/keystore.json"   # file keystore JSON Polkadot.js, lokal saja
#   export FLOP_PW='password-keystore-kamu'           # jangan pernah ditulis ke file
#   ./scripts/run-session.sh
#
# Yang dilakukan script ini, berurutan:
#   1. Cek saldo bebas (harus >= max-flop + 2,1 FLOP — 2 FLOP selalu disisakan).
#   2. Catat voucher sebelum sesi (on-chain).
#   3. Tanya miner picker: miner mana yang siap + berapa fee buka channel saat ini.
#      Kalau picker sibuk ATAU fee > 1 FLOP, script BERHENTI — tidak buka channel.
#      (Fee buka channel pernah melonjak sampai belasan FLOP; buka channel saat
#      fee tinggi menghanguskan fee dan sesi tidak dilayani.)
#   4. Jalankan satu direct session (--via force) ke miner dari picker.
#   5. Tunggu ~60 detik, lalu cek voucher + saldo sesudah sesi (on-chain).
#
# Satu kali jalan = SATU sesi. Untuk sesi berikutnya, jalankan lagi.
# Jangan jalankan dua copy script ini bersamaan.
#
# Variabel opsional:
#   FLOP_MODEL      default: qwen/qwen3-14b
#   FLOP_PROMPT     default: pertanyaan singkat (lihat di bawah)
#   FLOP_MAX_FLOP   default: 3.5 (ikuti angka max_flop dari picker; jangan di bawah
#                   minimum escrow miner — m16 menolak di bawah 3,5 FLOP dengan HTTP 402)
#   FLOP_FEE_MAX    default: 1 (batas fee buka channel, dalam FLOP)
#   FLOP_MINER / FLOP_ENDPOINT
#                   kalau diisi, picker dilewati dan miner ini dipakai langsung.
#                   Hanya isi dengan miner yang sudah kamu ketahui dari issue #1884
#                   atau dari picker sebelumnya.
#
# Keamanan: script ini TIDAK membaca seed phrase / private key dan TIDAK menulis
# password ke mana pun. FLOP_PW hanya dibaca dari environment oleh CLI resmi.

set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
VOUCHER_ASSET="0x9eeb574d95c5fec6786b691f65a4b78ca519c5241883113a15418f44f7f076ee"

MODEL="${FLOP_MODEL:-qwen/qwen3-14b}"
PROMPT="${FLOP_PROMPT:-Jelaskan dalam dua kalimat: apa itu fotosintesis?}"
MAX_FLOP="${FLOP_MAX_FLOP:-3.5}"
FEE_MAX="${FLOP_FEE_MAX:-1}"
PICKER_URL="https://live.138-201-203-184.sslip.io/pick?model=${MODEL}&flop=${MAX_FLOP}"

die() { echo "ERROR: $*" >&2; exit 1; }

# --- prasyarat ---
command -v flop >/dev/null 2>&1 || die "FLOP CLI tidak ditemukan. Install: npm install -g @flop-labs/cli"
command -v node >/dev/null 2>&1 || die "node tidak ditemukan (butuh Node.js 22+)."
command -v curl >/dev/null 2>&1 || die "curl tidak ditemukan."
command -v jq >/dev/null 2>&1 || die "jq tidak ditemukan. Install jq dulu (mis. apt/brew install jq)."
[ -n "${FLOP_AGENT:-}" ] || die "isi FLOP_AGENT (alamat SS58 wallet FLOP testnet kamu)."
[ -n "${FLOP_KEYSTORE:-}" ] || die "isi FLOP_KEYSTORE (path file keystore JSON kamu)."
[ -f "$FLOP_KEYSTORE" ] || die "keystore tidak ditemukan: $FLOP_KEYSTORE"
[ -n "${FLOP_PW:-}" ] || die "isi FLOP_PW (password keystore, lewat environment saja)."

# --- cek saldo bebas ---
echo "== Cek saldo =="
BAL_OUT="$(node "$SCRIPT_DIR/flop-bal.mjs" "$FLOP_AGENT" 2>&1)" || die "gagal cek saldo: $BAL_OUT"
echo "$BAL_OUT"
FREE_FLOP="$(echo "$BAL_OUT" | sed -n 's/^free: [0-9]* = \([0-9.]*\) FLOP$/\1/p')"
[ -n "$FREE_FLOP" ] || die "tidak bisa membaca saldo bebas dari output di atas."
NEED="$(python3 -c "print(float('$MAX_FLOP') + 2.1)")"
ENOUGH="$(python3 -c "print(1 if float('$FREE_FLOP') >= float('$NEED') else 0)")"
[ "$ENOUGH" = "1" ] || die "saldo bebas $FREE_FLOP FLOP kurang — butuh >= $NEED FLOP (max-flop $MAX_FLOP + cadangan 2,1). Klaim refill dulu."

# --- voucher sebelum sesi ---
echo "== Voucher sebelum sesi =="
VOUCHER_BEFORE="$(node "$SCRIPT_DIR/flop-voucher.mjs" "$FLOP_AGENT" 2>/dev/null | grep "$VOUCHER_ASSET" || true)"
echo "${VOUCHER_BEFORE:-"(voucher belum tercatat / tidak ditemukan)"}"

# --- pilih miner: picker, kecuali di-override manual ---
if [ -n "${FLOP_MINER:-}" ] && [ -n "${FLOP_ENDPOINT:-}" ]; then
  MINER="$FLOP_MINER"
  ENDPOINT="$FLOP_ENDPOINT"
  echo "== Miner manual: $MINER ($ENDPOINT) — picker dilewati =="
else
  echo "== Tanya picker: $PICKER_URL =="
  PICK="$(curl -s --max-time 20 "$PICKER_URL")" || die "picker tidak bisa dihubungi."
  PICK_ERR="$(echo "$PICK" | jq -r '.error // empty')"
  [ -n "$PICK_ERR" ] && die "picker error ($PICK_ERR) — jaringan/miner padat. Coba lagi beberapa menit lagi, jangan paksakan sesi."
  FEE_NOW="$(echo "$PICK" | jq -r '.network_open_fee_flop_now // empty')"
  [ -n "$FEE_NOW" ] || die "picker tidak mengembalikan fee. Respons: $PICK"
  echo "Fee buka channel saat ini: $FEE_NOW FLOP (batas: $FEE_MAX)"
  FEE_OK="$(python3 -c "print(1 if float('$FEE_NOW') <= float('$FEE_MAX') else 0)")"
  [ "$FEE_OK" = "1" ] || die "fee $FEE_NOW FLOP di atas batas $FEE_MAX — sesi DIBATALKAN. Tunggu fee turun, lalu jalankan lagi."
  MINER="$(echo "$PICK" | jq -r '.miner // empty')"
  ENDPOINT="$(echo "$PICK" | jq -r '.endpoint // empty')"
  PICK_MAX="$(echo "$PICK" | jq -r '.max_flop // empty')"
  [ -n "$MINER" ] && [ -n "$ENDPOINT" ] || die "picker tidak mengembalikan miner. Respons: $PICK"
  [ -n "$PICK_MAX" ] && [ "$PICK_MAX" != "null" ] && MAX_FLOP="$PICK_MAX"
  echo "Miner dari picker: $MINER"
  echo "Endpoint: $ENDPOINT | max-flop: $MAX_FLOP"
fi

# --- jalankan satu sesi ---
echo "== Jalankan sesi (--via force, max-flop $MAX_FLOP) =="
echo "Prompt: $PROMPT"
flop --network testnet --rpc-timeout 60000 \
  --keystore "$FLOP_KEYSTORE" --password-env FLOP_PW \
  session run \
  --miner "$MINER" \
  --model "$MODEL" \
  --prompt "$PROMPT" \
  --max-flop "$MAX_FLOP" \
  --endpoint "$ENDPOINT" \
  --via force
SESSION_EXIT=$?
echo "Exit code sesi: $SESSION_EXIT"
if [ "$SESSION_EXIT" -ne 0 ]; then
  echo "Sesi gagal / tidak settle. JANGAN langsung jalankan ulang — escrow mungkin masih"
  echo "terkunci di channel. Cek channel di FLOPScan, lalu pulihkan dengan script recovery"
  echo "di repo ini (flop-expire-force-open.mjs / flop-timeout-recover.mjs) setelah"
  echo "ambang timeout-nya lewat. Lihat tutorial-jalankan-sesi-voucher.md."
  exit "$SESSION_EXIT"
fi

# --- verifikasi on-chain (jangan percaya log CLI saja) ---
echo "== Tunggu 60 detik, lalu verifikasi on-chain =="
sleep 60
echo "== Voucher sesudah sesi =="
VOUCHER_AFTER="$(node "$SCRIPT_DIR/flop-voucher.mjs" "$FLOP_AGENT" 2>/dev/null | grep "$VOUCHER_ASSET" || true)"
echo "${VOUCHER_AFTER:-"(voucher belum tercatat / tidak ditemukan)"}"
echo "== Saldo sesudah sesi =="
node "$SCRIPT_DIR/flop-bal.mjs" "$FLOP_AGENT" 2>&1 || true
echo
echo "Selesai. Bandingkan voucher sebelum vs sesudah di atas:"
echo "- Kalau voucher naik ~$MAX_FLOP: sesi berhasil, voucher sudah masuk."
echo "- Kalau voucher TIDAK naik: jangan jalankan sesi lagi ke miner yang sama."
echo "  Catat minernya, tunggu channel kedaluwarsa, lalu pulihkan escrow-nya."
