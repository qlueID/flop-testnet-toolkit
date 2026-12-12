#!/bin/bash
# FLOP faucet refill retry loop — aturan refill terbaru.
#
# ATURAN REFILL:
#   Refill = 2x spend inference yang settle sejak grant terakhir.
#   Minimum refill 10 FLOP, minimum spend settle 0,425 FLOP,
#   cap 1.000 FLOP per akun per rolling 24 jam, dan refill yang
#   memenuhi syarat tanpa cooldown alamat (tidak perlu tunggu 24 jam).
#   Contoh: settle 9,5 FLOP -> refill 19 FLOP.
#   Aturan live: https://faucet.flop.network/limits
#
# CARA PAKAI (di Terminal):
#   export FLOP_PW='password-keystore-kamu'
#   FLOP_AGENT=<alamat-SS58-kamu> FLOP_KEYSTORE=~/.flop/keystore.json \
#     ./scripts/flop-faucet-retry-loop.sh
#
# Satu perintah gabungan:
#   export FLOP_PW='GANTI_PASSWORD_DI_SINI' && FLOP_AGENT=<alamat-SS58-kamu> \
#     FLOP_KEYSTORE=~/.flop/keystore.json ./scripts/flop-faucet-retry-loop.sh
#
# Nonce awal dari FLOP_NONCE, atau dihitung otomatis epoch ms + 10000.
# Nonce naik 1 tiap percobaan gagal (sesuai instruksi faucet).
# Satu loop saja dalam satu waktu supaya nonce selalu naik.
# Interval default 60 detik (FLOP_RETRY_INTERVAL), maks default 1000
# percobaan (FLOP_RETRY_MAX). Auto-stop: berhenti sendiri (exit 0)
# kalau saldo naik >= 9 FLOP dari saldo awal (refill minimum 10 FLOP).
# Password HANYA dibaca dari env FLOP_PW — tidak ditulis di file ini.
set -u
ADDR=${FLOP_AGENT:?set FLOP_AGENT to your agent SS58 address}
KEYSTORE=${FLOP_KEYSTORE:-$HOME/.flop/keystore.json}
MAX_ATTEMPTS=${FLOP_RETRY_MAX:-1000}
INTERVAL=${FLOP_RETRY_INTERVAL:-60}
NONCE=${FLOP_NONCE:-$(( $(date +%s) * 1000 + 10000 ))}

if [ ! -f "$KEYSTORE" ]; then
  echo "KEYSTORE TIDAK DITEMUKAN: $KEYSTORE"
  echo "Export dulu dari Polkadot.js, simpan file .json-nya, lalu set FLOP_KEYSTORE ke path file itu."
  exit 1
fi
if [ -z "${FLOP_PW:-}" ]; then
  echo "FLOP_PW belum di-export. Jalankan dulu:"
  echo "  export FLOP_PW='password-keystore-kamu'"
  exit 1
fi

# Baca saldo bebas (FLOP) lewat flop balance --json + node (tanpa python3,
# karena /usr/bin/python3 di Mac hanya stub bila Command Line Tools belum ada).
read_balance() {
  flop --network testnet --rpc-timeout 60000 balance --json "$ADDR" 2>/dev/null \
    | node -e "let s=''; process.stdin.on('data', d => s += d).on('end', () => { try { console.log(JSON.parse(s).free / 1e18); } catch (e) { process.exit(1); } });" 2>/dev/null
}

START_BAL="$(read_balance)"
echo "Saldo awal: ${START_BAL:-tidak terbaca} FLOP"
if [ -n "$START_BAL" ]; then
  STOP_AT="$(awk -v b="$START_BAL" 'BEGIN{print b+9}')"
  echo "Auto-stop aktif: loop berhenti sendiri kalau saldo >= $STOP_AT FLOP (awal $START_BAL + 9; refill minimum 10, atau 2x spend settle)."
else
  echo "PERINGATAN: saldo awal tidak terbaca — auto-stop nonaktif, berhenti manual dengan Ctrl+C."
fi
echo "Mulai nonce: $NONCE (naik 1 tiap percobaan gagal), interval ${INTERVAL} detik, maks $MAX_ATTEMPTS percobaan"

for i in $(seq 1 $MAX_ATTEMPTS); do
  echo "=== PERCOBAAN $i/$MAX_ATTEMPTS ($(date '+%H:%M:%S')) nonce=$NONCE ==="
  OUT=$(flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" 2>&1)
  echo "$OUT" | grep -v "RPC-CORE\|subscribeRuntimeVersion\|API/INIT"
  if ! echo "$OUT" | grep -qi "failed\|error"; then
    echo ">>> KEMUNGKINAN BERHASIL — cek saldo:"
    flop --network testnet balance "$ADDR" 2>/dev/null | tail -3
  fi
  if [ -n "$START_BAL" ]; then
    NOW_BAL="$(read_balance)"
    if [ -n "$NOW_BAL" ] && awk -v n="$NOW_BAL" -v s="$STOP_AT" 'BEGIN{exit !(n>=s)}'; then
      DELTA="$(awk -v n="$NOW_BAL" -v b="$START_BAL" 'BEGIN{printf "%.4f", n-b}')"
      echo ">>> REFILL MASUK (+$DELTA FLOP). Saldo $START_BAL -> $NOW_BAL FLOP. Loop berhenti."
      exit 0
    fi
  fi
  NONCE=$((NONCE + 1))
  if [ "$i" -lt "$MAX_ATTEMPTS" ]; then
    echo "Belum. Tunggu ${INTERVAL} detik (nonce berikutnya $NONCE)..."
    sleep $INTERVAL
  fi
done
echo "GAGAL: refill belum masuk setelah $MAX_ATTEMPTS percobaan."
exit 1
