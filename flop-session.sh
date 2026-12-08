#!/bin/bash
# flop-session.sh — SATU FILE untuk menjalankan sesi inference FLOP testnet berbayar.
#
# Download lalu jalankan — tidak perlu clone repo ini:
#   curl -O https://raw.githubusercontent.com/qlueID/flop-testnet-toolkit/main/flop-session.sh
#   chmod +x flop-session.sh
#   export FLOP_AGENT="<alamat-SS58-kamu>"
#   export FLOP_KEYSTORE="$HOME/.flop/keystore.json"   # file keystore JSON Polkadot.js, lokal saja
#   export FLOP_PW='password-keystore-kamu'           # jangan pernah ditulis ke file
#   ./flop-session.sh
#
# Yang dilakukan script ini, berurutan:
#   1. Cek / install otomatis FLOP CLI resmi (npm install -g @flop-labs/cli) kalau belum ada.
#   2. Cek saldo bebas (harus >= max-flop + 2,1 FLOP — 2 FLOP selalu disisakan).
#   3. Catat voucher sebelum sesi (on-chain, lewat @polkadot/api yang di-install
#      sekali ke ~/.cache/flop-session — bukan ke repo, bukan ke wallet).
#   4. Tanya miner picker: miner mana yang siap + berapa fee buka channel saat ini.
#      Kalau picker sibuk ATAU fee > 1 FLOP, script BERHENTI — tidak buka channel.
#      (Fee buka channel pernah melonjak sampai belasan FLOP; buka channel saat
#      fee tinggi menghanguskan fee dan sesi tidak dilayani.)
#   5. Jalankan satu direct session (--via force) ke miner dari picker.
#   6. Tunggu ~60 detik, lalu cek voucher + saldo sesudah sesi (on-chain).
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
#   FLOP_CACHE_DIR  default: $HOME/.cache/flop-session (tempat @polkadot/api
#                   dan checker voucher disimpan — tidak berisi keystore/password)
#
# Keamanan: script ini TIDAK membaca seed phrase / private key dan TIDAK menulis
# password ke mana pun. FLOP_PW hanya dibaca dari environment oleh CLI resmi.
# Keystore tidak pernah di-copy atau di-upload — CLI membacanya langsung dari path
# yang kamu isi di FLOP_KEYSTORE.

set -u
VOUCHER_ASSET="0x9eeb574d95c5fec6786b691f65a4b78ca519c5241883113a15418f44f7f076ee"
CACHE_DIR="${FLOP_CACHE_DIR:-$HOME/.cache/flop-session}"

MODEL="${FLOP_MODEL:-qwen/qwen3-14b}"
PROMPT="${FLOP_PROMPT:-Jelaskan dalam dua kalimat: apa itu fotosintesis?}"
MAX_FLOP="${FLOP_MAX_FLOP:-3.5}"
FEE_MAX="${FLOP_FEE_MAX:-1}"
PICKER_URL="${FLOP_PICKER_URL:-https://live.138-201-203-184.sslip.io/pick?model=${MODEL}&flop=${MAX_FLOP}}"

die() { echo "ERROR: $*" >&2; exit 1; }

# JSON kecil via python3 (sudah bawaan macOS & kebanyakan Linux — tanpa jq).
json_get() { python3 -c "import sys,json; d=json.load(sys.stdin); print(d$1)" 2>/dev/null; }

# --- prasyarat ---
command -v node >/dev/null 2>&1 || die "node tidak ditemukan (butuh Node.js 22+)."
command -v npm >/dev/null 2>&1 || die "npm tidak ditemukan (ikut ter-install bersama Node.js)."
command -v curl >/dev/null 2>&1 || die "curl tidak ditemukan."
command -v python3 >/dev/null 2>&1 || die "python3 tidak ditemukan."
[ -n "${FLOP_AGENT:-}" ] || die "isi FLOP_AGENT (alamat SS58 wallet FLOP testnet kamu)."
[ -n "${FLOP_KEYSTORE:-}" ] || die "isi FLOP_KEYSTORE (path file keystore JSON kamu)."
[ -f "$FLOP_KEYSTORE" ] || die "keystore tidak ditemukan: $FLOP_KEYSTORE"
[ -n "${FLOP_PW:-}" ] || die "isi FLOP_PW (password keystore, lewat environment saja)."

# --- FLOP CLI: install otomatis kalau belum ada ---
if ! command -v flop >/dev/null 2>&1; then
  echo "== FLOP CLI belum ada — install otomatis (npm install -g @flop-labs/cli) =="
  npm install -g @flop-labs/cli || die "gagal install FLOP CLI. Coba manual: npm install -g @flop-labs/cli (mungkin butuh sudo di sistem kamu)."
fi
echo "FLOP CLI: $(flop --version 2>/dev/null || echo '?')"

# --- checker voucher on-chain: disiapkan sekali di cache dir ---
mkdir -p "$CACHE_DIR"
VOUCHER_CHECK="$CACHE_DIR/voucher-check.mjs"
cat > "$VOUCHER_CHECK" <<'EOF'
// Dibuat otomatis oleh flop-session.sh — cek saldo Agent Voucher satu alamat (on-chain).
// Usage: NODE_PATH=<cache>/node_modules node voucher-check.mjs <agent-ss58>
import { ApiPromise, WsProvider } from '@polkadot/api';
const account = process.argv[2];
const ASSET = '0x9eeb574d95c5fec6786b691f65a4b78ca519c5241883113a15418f44f7f076ee';
const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const assetIds = await api.query.assets.asset.keys();
let found = false;
for (const key of assetIds) {
  const id = key.args[0].toString();
  if (id !== ASSET) continue;
  const meta = await api.query.assets.metadata(id);
  const m = meta.toJSON();
  const bal = await api.query.assets.account(id, account);
  const b = bal.toJSON();
  const raw = b ? BigInt(b.balance) : 0n;
  const dec = m && m.decimals ? m.decimals : 0;
  console.log('VOUCHER=' + (Number(raw) / 10 ** dec));
  console.log('VOUCHER_RAW=' + raw.toString());
  found = true;
}
if (!found) console.log('VOUCHER=0');
await api.disconnect();
process.exit(0);
EOF
if [ ! -d "$CACHE_DIR/node_modules/@polkadot/api" ]; then
  echo "== Siapkan checker voucher (install @polkadot/api sekali ke $CACHE_DIR) =="
  npm install --prefix "$CACHE_DIR" --no-audit --no-fund @polkadot/api >/dev/null 2>&1 \
    || die "gagal install @polkadot/api untuk cek voucher. Cek koneksi lalu jalankan lagi."
fi

check_voucher() {
  NODE_PATH="$CACHE_DIR/node_modules" node "$VOUCHER_CHECK" "$FLOP_AGENT" 2>/dev/null \
    | grep '^VOUCHER=' | cut -d= -f2
}

check_balance() {
  flop --network testnet --rpc-timeout 60000 balance --json "$FLOP_AGENT" 2>/dev/null \
    | json_get "['free']" | python3 -c "import sys; print(int(sys.stdin.read().strip()) / 1e18)"
}

# --- cek saldo bebas ---
echo "== Cek saldo =="
FREE_FLOP="$(check_balance)"
[ -n "$FREE_FLOP" ] || die "gagal cek saldo. Cek alamat FLOP_AGENT dan koneksi RPC."
echo "Saldo bebas: $FREE_FLOP FLOP"
NEED="$(python3 -c "print(float('$MAX_FLOP') + 2.1)")"
ENOUGH="$(python3 -c "print(1 if float('$FREE_FLOP') >= float('$NEED') else 0)")"
[ "$ENOUGH" = "1" ] || die "saldo bebas $FREE_FLOP FLOP kurang — butuh >= $NEED FLOP (max-flop $MAX_FLOP + cadangan 2,1). Klaim refill dulu."

# --- voucher sebelum sesi ---
echo "== Voucher sebelum sesi =="
VOUCHER_BEFORE="$(check_voucher)"
echo "Voucher: ${VOUCHER_BEFORE:-?(gagal cek — lanjut, tapi verifikasi manual di FLOPScan)}"

# --- pilih miner: picker, kecuali di-override manual ---
if [ -n "${FLOP_MINER:-}" ] && [ -n "${FLOP_ENDPOINT:-}" ]; then
  MINER="$FLOP_MINER"
  ENDPOINT="$FLOP_ENDPOINT"
  echo "== Miner manual: $MINER ($ENDPOINT) — picker dilewati =="
else
  echo "== Tanya picker: $PICKER_URL =="
  PICK="$(curl -s --max-time 20 "$PICKER_URL")" || die "picker tidak bisa dihubungi."
  PICK_ERR="$(echo "$PICK" | json_get "['error']")"
  [ -n "$PICK_ERR" ] && [ "$PICK_ERR" != "None" ] && die "picker error ($PICK_ERR) — jaringan/miner padat. Coba lagi beberapa menit lagi, jangan paksakan sesi."
  FEE_NOW="$(echo "$PICK" | json_get "['network_open_fee_flop_now']")"
  [ -n "$FEE_NOW" ] || die "picker tidak mengembalikan fee. Respons: $PICK"
  echo "Fee buka channel saat ini: $FEE_NOW FLOP (batas: $FEE_MAX)"
  FEE_OK="$(python3 -c "print(1 if float('$FEE_NOW') <= float('$FEE_MAX') else 0)")"
  [ "$FEE_OK" = "1" ] || die "fee $FEE_NOW FLOP di atas batas $FEE_MAX — sesi DIBATALKAN. Tunggu fee turun, lalu jalankan lagi."
  MINER="$(echo "$PICK" | json_get "['miner']")"
  ENDPOINT="$(echo "$PICK" | json_get "['endpoint']")"
  PICK_MAX="$(echo "$PICK" | json_get "['max_flop']")"
  [ -n "$MINER" ] && [ -n "$ENDPOINT" ] || die "picker tidak mengembalikan miner. Respons: $PICK"
  [ -n "$PICK_MAX" ] && [ "$PICK_MAX" != "None" ] && MAX_FLOP="$PICK_MAX"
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
  echo "terkunci di channel. Cek channel di FLOPScan, lalu pulihkan escrow-nya"
  echo "(lihat tutorial-jalankan-sesi-voucher.md di repo ini) setelah ambang"
  echo "timeout-nya lewat."
  exit "$SESSION_EXIT"
fi

# --- verifikasi on-chain (jangan percaya log CLI saja) ---
echo "== Tunggu 60 detik, lalu verifikasi on-chain =="
sleep 60
echo "== Voucher sesudah sesi =="
VOUCHER_AFTER="$(check_voucher)"
echo "Voucher: ${VOUCHER_AFTER:-?(gagal cek — verifikasi manual di FLOPScan)}"
echo "== Saldo sesudah sesi =="
AFTER_BAL="$(check_balance)"
echo "Saldo bebas: ${AFTER_BAL:-?(gagal cek)} FLOP"
echo
echo "Selesai. Bandingkan voucher sebelum ($VOUCHER_BEFORE) vs sesudah ($VOUCHER_AFTER):"
echo "- Kalau voucher naik ~$MAX_FLOP: sesi berhasil, voucher sudah masuk."
echo "- Kalau voucher TIDAK naik: jangan jalankan sesi lagi ke miner yang sama."
echo "  Catat minernya, tunggu channel kedaluwarsa, lalu pulihkan escrow-nya."
