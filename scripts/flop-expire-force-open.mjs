// Recover a pendingAck FLOP channel via computeChannel.expire_force_open
// (permissionless; refunds the full escrow when the miner never acked).
// Waits for the ack deadline, then an extra grace period so a concurrent
// session run can finish signing, then sends expire_force_open (with retries).
// Password via FLOP_PW env only (in-memory, never written to disk).
// Usage: FLOP_PW=... node flop-expire-force-open.mjs <channelIdHex> [graceSeconds]
import fs from 'node:fs';
import { ApiPromise, WsProvider } from '@polkadot/api';
import { Keyring } from '@polkadot/keyring';
import { cryptoWaitReady } from '@polkadot/util-crypto';

const channelId = process.argv[2];
const graceSec = Number(process.argv[3] || 150);
if (!channelId || !channelId.startsWith('0x')) { console.error('usage: flop-expire-force-open.mjs <channelIdHex> [graceSeconds]'); process.exit(2); }
const pw = process.env.FLOP_PW;
if (!pw) { console.error('FLOP_PW env var is required'); process.exit(2); }

await cryptoWaitReady();
const KEYSTORE_PATH = process.env.FLOP_KEYSTORE || (process.env.HOME + '/.flop/keystore.json');
const keystore = JSON.parse(fs.readFileSync(KEYSTORE_PATH, 'utf8'));
const keyring = new Keyring({ type: 'sr25519' });
const pair = keyring.addFromJson(keystore);
pair.unlock(pw);
console.log('PAIR LOCKED AFTER UNLOCK:', pair.isLocked);
console.log('SIGNER:', pair.address);

const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;

const ackWindow = Number(api.consts.computeChannel.ackWindow.toString());
console.log('ACK WINDOW (blocks):', ackWindow);
const chOpt = await api.query.computeChannel.channels(channelId);
if (chOpt.isNone) { console.log('CHANNEL NOT FOUND:', channelId); await api.disconnect(); process.exit(1); }
const ch = chOpt.unwrap().toJSON();
const state = Object.keys(ch.state)[0];
const openedAt = ch.openedAt ?? 0;
const ackDeadline = openedAt + ackWindow;
console.log('CHANNEL:', channelId);
console.log('STATE:', state, '| openedAt:', openedAt, '| ackDeadline:', ackDeadline, '| escrow:', ch.escrow ?? '?');
if (state !== 'pendingAck') { console.log('NOT in pendingAck state — expire_force_open not applicable. Exiting.'); await api.disconnect(); process.exit(1); }

let head = (await api.rpc.chain.getHeader()).number.toNumber();
console.log('HEAD BLOCK:', head, '| past ack deadline:', head >= ackDeadline);
while (head < ackDeadline) {
  await new Promise((r) => setTimeout(r, 30000));
  head = (await api.rpc.chain.getHeader()).number.toNumber();
  console.log('HEAD BLOCK:', head, '| remaining to deadline:', Math.max(0, ackDeadline - head));
}
console.log('Ack deadline passed. Grace period', graceSec, 's (let a concurrent session finish signing)...');
await new Promise((r) => setTimeout(r, graceSec * 1000));

const balBefore = await api.query.system.account(pair.address);
console.log('BALANCE BEFORE (free):', (Number(balBefore.data.free.toString()) / 1e18).toFixed(4), 'FLOP');

let ok = false;
for (let attempt = 1; attempt <= 3 && !ok; attempt++) {
  console.log('Sending computeChannel.expire_force_open, attempt', attempt, '...');
  try {
    await new Promise((resolve, reject) => {
      let done = false;
      const timer = setTimeout(() => { if (!done) { done = true; reject(new Error('finalize timeout')); } }, 90000);
      api.tx.computeChannel.expireForceOpen(channelId).signAndSend(pair, ({ status, events, dispatchError }) => {
        if (status.isInBlock) console.log('EXPIRE IN BLOCK:', status.asInBlock.toHex());
        if (dispatchError) { clearTimeout(timer); if (!done) { done = true; reject(new Error('dispatch: ' + dispatchError.toString())); } }
        if (status.isFinalized) {
          clearTimeout(timer);
          console.log('EXPIRE FINALIZED:', status.asFinalized.toHex());
          for (const { event } of events) {
            if (api.events.system.ExtrinsicFailed.is(event)) console.log('EVENT: ExtrinsicFailed', JSON.stringify(event.data.toJSON()));
            else console.log('EVENT:', event.section + '.' + event.method);
          }
          if (!done) { done = true; resolve(); }
        }
      }).catch((e) => { clearTimeout(timer); if (!done) { done = true; reject(e); } });
    });
    ok = true;
  } catch (e) {
    console.log('Attempt', attempt, 'failed:', e.message);
    if (attempt < 3) { console.log('Retrying in 30s...'); await new Promise((r) => setTimeout(r, 30000)); }
  }
}
if (!ok) { console.log('ALL ATTEMPTS FAILED.'); await api.disconnect(); process.exit(1); }

await new Promise((r) => setTimeout(r, 15000));
const chAfter = await api.query.computeChannel.channels(channelId);
console.log('CHANNEL AFTER:', chAfter.isNone ? 'CLOSED (not found)' : JSON.stringify(chAfter.unwrap().toJSON().state));
const balAfter = await api.query.system.account(pair.address);
console.log('BALANCE AFTER (free):', (Number(balAfter.data.free.toString()) / 1e18).toFixed(4), 'FLOP');
console.log('DONE.');
await api.disconnect();
process.exit(0);
