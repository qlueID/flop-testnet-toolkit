// Watch one FLOP channel until it is past its timeout threshold, then send
// computeChannel.timeout automatically, signed with the stored keystore.
// Password via FLOP_PW env only (in-memory, never written to disk).
// Usage: FLOP_PW=... node flop-timeout-watch.mjs <channelIdHex>
import fs from 'node:fs';
import { ApiPromise, WsProvider } from '@polkadot/api';
import { Keyring } from '@polkadot/keyring';
import { cryptoWaitReady } from '@polkadot/util-crypto';

const channelId = process.argv[2];
if (!channelId || !channelId.startsWith('0x')) { console.error('usage: flop-timeout-watch.mjs <channelIdHex>'); process.exit(2); }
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

const chOpt = await api.query.computeChannel.channels(channelId);
if (chOpt.isNone) { console.log('CHANNEL NOT FOUND:', channelId); await api.disconnect(); process.exit(1); }
const ch = chOpt.unwrap().toJSON();
const state = Object.keys(ch.state)[0];
const openedAt = ch.openedAt ?? 0;
const maxDuration = ch.maxDuration ?? 1200;
const threshold = openedAt + maxDuration;
console.log('CHANNEL:', channelId);
console.log('STATE:', state, '| openedAt:', openedAt, '| maxDuration:', maxDuration, '| escrow:', ch.escrow ?? ch.locked ?? '?');
console.log('TIMEOUT THRESHOLD BLOCK:', threshold);
if (state !== 'Open') { console.log('NOT in Open state — timeout not applicable. Exiting.'); await api.disconnect(); process.exit(1); }
if (state === 'Open' && (ch.settledTurns && ch.settledTurns.length)) {
  console.log('NOTE: channel has settled turns — timeout will refund only the unspent remainder.');
}

// Wait until head block >= threshold, polling every 30s.
let head = (await api.rpc.chain.getHeader()).number.toNumber();
console.log('HEAD BLOCK NOW:', head, '| blocks to wait:', Math.max(0, threshold - head));
while (head < threshold) {
  await new Promise((r) => setTimeout(r, 30000));
  head = (await api.rpc.chain.getHeader()).number.toNumber();
  console.log('HEAD BLOCK:', head, '| remaining:', Math.max(0, threshold - head));
}
console.log('Threshold reached (block', head, '). Sending computeChannel.timeout...');
const balBefore = await api.query.system.account(pair.address);
console.log('BALANCE BEFORE (free):', (Number(balBefore.data.free.toString()) / 1e18).toFixed(4), 'FLOP');

await new Promise((resolve, reject) => {
  api.tx.computeChannel.timeout(channelId).signAndSend(pair, ({ status, events, dispatchError }) => {
    if (status.isInBlock) console.log('TIMEOUT IN BLOCK:', status.asInBlock.toHex());
    if (dispatchError) { console.log('DISPATCH ERROR:', dispatchError.toString()); reject(new Error('dispatch error')); }
    if (status.isFinalized) {
      console.log('TIMEOUT FINALIZED:', status.asFinalized.toHex());
      for (const { event } of events) {
        if (api.events.system.ExtrinsicFailed.is(event)) console.log('EVENT: ExtrinsicFailed', JSON.stringify(event.data.toJSON()));
        else console.log('EVENT:', event.section + '.' + event.method);
      }
      resolve();
    }
  }).catch((e) => { console.log('SEND ERROR:', e.message); reject(e); });
});

await new Promise((r) => setTimeout(r, 15000));
const balAfter = await api.query.system.account(pair.address);
console.log('BALANCE AFTER (free):', (Number(balAfter.data.free.toString()) / 1e18).toFixed(4), 'FLOP');
console.log('DONE.');
await api.disconnect();
process.exit(0);
