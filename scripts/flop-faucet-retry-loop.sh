#!/bin/bash
# Retry the FLOP faucet refill claim every 5 minutes until it lands or max attempts reached.
# Uses the SAME nonce (from FLOP_FAUCET_NONCE) every time — never sign a new claim.
# Reads FLOP_PW from the environment only; the password is NOT in this file.
# Usage: FLOP_PW=... ./flop-faucet-retry-loop.sh
# Exits 0 when the 10 FLOP refill lands, 1 after max attempts without success.
set -u
NONCE=${FLOP_FAUCET_NONCE:?set FLOP_FAUCET_NONCE to your faucet claim nonce}
ADDR=${FLOP_AGENT:?set FLOP_AGENT to your agent SS58 address}
KEYSTORE=${FLOP_KEYSTORE:-$HOME/.flop/keystore.json}
MAX_ATTEMPTS=24
INTERVAL=300

get_balance() {
  node "$(dirname "$0")/flop-bal.mjs" "$ADDR" 2>/dev/null | grep "^free:" | awk '{print $4}' | head -1
}

START_BAL=$(get_balance)
if [ -z "$START_BAL" ]; then START_BAL="6.2701"; echo "(balance read failed, assuming $START_BAL)"; fi
echo "START BALANCE: $START_BAL FLOP"
TARGET=$(python3 -c "print(float('$START_BAL') + 9.5)")
echo "SUCCESS TARGET: balance >= $TARGET FLOP"

for i in $(seq 1 $MAX_ATTEMPTS); do
  echo "=== FAUCET ATTEMPT $i/$MAX_ATTEMPTS ($(date '+%H:%M:%S')) ==="
  flop --network testnet --keystore "$KEYSTORE" --password-env FLOP_PW faucet request "$ADDR" --nonce "$NONCE" 2>&1 | grep -v "RPC-CORE\|subscribeRuntimeVersion" | grep -v "API/INIT"
  sleep 5
  BAL=$(get_balance)
  echo "BALANCE NOW: ${BAL:-unknown} FLOP (target >= $TARGET)"
  if [ -n "$BAL" ]; then
    OK=$(python3 -c "print(1 if float('$BAL') >= float('$TARGET') else 0)")
    if [ "$OK" = "1" ]; then
      echo "SUCCESS: 10 FLOP refill landed. Balance $BAL FLOP."
      exit 0
    fi
  fi
  if [ "$i" -lt "$MAX_ATTEMPTS" ]; then
    echo "Not yet. Waiting ${INTERVAL}s (5 min) before next attempt..."
    sleep $INTERVAL
  fi
done
echo "FAILED: refill did not land after $MAX_ATTEMPTS attempts."
exit 1
