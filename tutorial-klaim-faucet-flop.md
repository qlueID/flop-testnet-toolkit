# Tutorial: Cara Klaim Faucet FLOP Testnet 10 FLOP

Hasilku: refill 10 FLOP masuk setelah **95x percobaan** dari laptop — berhasil di percobaan ke-88, jam 11:07 WITA. Saldo naik dari 2,4114 jadi 12,4114 FLOP.

## Kenapa susah dapatnya?

Faucet FLOP membatasi klaim per IP. Kalau klaim dari IP yang dipakai banyak orang (VPS / server bersama), yang didapat cuma:

- **429** — IP kena cooldown 24 jam ("IP funded recently")
- **503** — antrean klaim penuh ("claim queue is full")

Kuncinya: **klaim dari IP sendiri** — laptop + wifi rumah/kafe. Jangan pakai VPN.

## Yang dibutuhkan

1. Wallet FLOP Testnet — buat di ekstensi Polkadot.js. Simpan file keystore JSON-nya. Seed phrase **jangan pernah dibagikan ke siapa pun**.
2. FLOP CLI — install dengan Node.js:
   ```
   npm install -g @flop-labs/cli
   ```
3. Script loop retry otomatis (di bawah).

## Langkah-langkah

**1. Simpan script loop ini** sebagai `flop-faucet-loop-laptop.sh` (ganti `<...>` dengan datamu):

```bash
#!/bin/bash
ADDR="<alamat-SS58-kamu>"
KEYSTORE="$HOME/Downloads/<file-keystore-kamu>.json"
MAX_ATTEMPTS=${FLOP_RETRY_MAX:-1000}
INTERVAL=${FLOP_RETRY_INTERVAL:-60}
NONCE=${FLOP_NONCE:-1796042530000}

for i in $(seq 1 $MAX_ATTEMPTS); do
  echo "=== PERCOBAAN $i/$MAX_ATTEMPTS ($(date '+%H:%M:%S')) nonce=$NONCE ==="
  OUT=$(flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" 2>&1)
  echo "$OUT" | grep -v "RPC-CORE\|subscribeRuntimeVersion\|API/INIT"
  if ! echo "$OUT" | grep -qi "failed\|error"; then
    echo ">>> KEMUNGKINAN BERHASIL — cek saldo:"
    flop --network testnet balance "$ADDR" 2>/dev/null | tail -3
    echo ">>> Kalau saldo naik ~10 FLOP, tekan Ctrl+C untuk berhenti."
  fi
  NONCE=$((NONCE + 1))
  if [ "$i" -lt "$MAX_ATTEMPTS" ]; then
    echo "Belum. Tunggu ${INTERVAL} detik (nonce berikutnya $NONCE)..."
    sleep $INTERVAL
  fi
done
```

**2. Buat script bisa dijalankan:**

```
chmod +x flop-faucet-loop-laptop.sh
```

**3. Export password keystore** (di tiap Terminal baru, password tidak ditulis di file):

```
export FLOP_PW='password-keystore-kamu'
```

**4. Hitung nonce awal** (harus lebih besar dari nonce percobaan sebelumnya; di Mac, `date +%s%3N` tidak jalan, jadi pakai ini):

```
NONCE=$(( $(date +%s) * 1000 + 10000 ))
```

**5. Jalankan loop** (1 percobaan per menit, maks 1000 percobaan):

```
FLOP_NONCE=$NONCE FLOP_RETRY_INTERVAL=60 FLOP_RETRY_MAX=1000 ./flop-faucet-loop-laptop.sh
```

**6. Biarkan Terminal terbuka dan laptop tetap nyala** — colok charger, dan kalau mau jalankan juga `caffeinate -i` supaya laptop tidak tidur. Jangan tutup Terminal.

**7. Tunggu sampai muncul `KEMUNGKINAN BERHASIL`.** Itu tandanya satu percobaan tidak gagal — langsung cek saldo:

```
flop --network testnet balance <alamat-SS58-kamu>
```

## Tanda berhasil

- Output percobaan: `status 200`, `amount 10`, `transfer included`
- Saldo naik ~10 FLOP
- Kalau saldo sudah naik, tekan **Ctrl+C** untuk berhenti. Satu loop saja yang jalan dalam satu waktu (nonce harus selalu naik).

## Setelah dapat refill: jangan cuma disimpan

FLOP testnet **cuma jadi voucher kalau dibelanjakan ke inference** dari miner independen (sesi 3,5 FLOP per sesi). Disimpan saja = 0 voucher, 0 reward. Faucet-nya sendiri bilang begitu di output klaim.

## Klaim berikutnya

Batas faucet: **10 FLOP per 24 jam** (rolling). Klaim berikutnya baru bisa ~24 jam setelah hibah masuk. Contoh: hibah masuk jam 11:07, klaim lagi besok jam 11:07.

## Catatan penting

- Ini testnet — FLOP-nya tidak ada nilai uang. Voucher dicatat untuk airdrop (campaign berakhir 28 Feb 2027).
- Siap-siap gagal berkali-kali: 503 dan 429 itu normal, bukan berarti caranya salah. Tiap percobaan gagal, nonce naik 1 (sesuai instruksi faucet).
- Satu loop dalam satu waktu. Jangan jalankan loop dari dua tempat sekaligus.
- Jangan pernah bagikan seed phrase / private key / password keystore ke siapa pun, termasuk ke bot atau orang yang mengaku support.

---

## Versi thread X

**1/** Akhirnya dapat juga refill Faucet FLOP Testnet: 10 FLOP, setelah 95x percobaan dari laptop. Ini tutorial lengkapnya, step by step 🧵

**2/** Kenapa susah dapatnya? Faucet FLOP membatasi klaim per IP. Klaim dari IP shared/VPS = 429 (cooldown 24 jam) atau 503 (antrean penuh). Kuncinya: klaim dari IP sendiri — laptop + wifi rumah.

**3/** Siapkan dulu: ① Wallet FLOP Testnet (buat di Polkadot.js, simpan file keystore JSON-nya, seed phrase jangan dibagikan) ② FLOP CLI: npm install -g @flop-labs/cli

**4/** Lalu jalankan loop retry otomatis — 1x per menit, nonce naik 1 tiap percobaan gagal (sesuai instruksi faucet). Export dulu password keystore-nya, hitung nonce awal, lalu jalankan script loop-nya.

**5/** Biarkan Terminal terbuka, laptop tetap nyala (colok charger, bisa pakai caffeinate -i). Tunggu sampai muncul "KEMUNGKINAN BERHASIL".

**6/** Tanda berhasil: status 200, amount 10, transfer included. Cek saldo: flop --network testnet balance <alamat>. Kalau naik ~10 FLOP, tekan Ctrl+C.

**7/** Setelah dapat, JANGAN cuma disimpan. FLOP testnet cuma jadi voucher kalau dibelanjakan ke inference miner (sesi 3,5 FLOP). Disimpan doang = 0 voucher.

**8/** Klaim berikutnya baru bisa 24 jam setelah hibah masuk. Punyaku masuk 11:07, jadi besok 11:07 baru bisa klaim lagi. Ini testnet ya — FLOP-nya tidak ada nilai uang. Semoga berhasil!
