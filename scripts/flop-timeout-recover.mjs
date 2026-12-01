// Auto-recover a stuck FLOP channel via computeChannel.timeout, signed with the
// stored keystore (password via FLOP_PW env only, never written to disk).
// Usage: FLOP_PW=... node flop-timeout-recover.mjs <channelIdHex>
// Exits 0 on success (timeout landed), 1 if the channel is not timeout-eligible.
import fs from 'node:fs';
import { ApiPromise, WsProvider } from '@polkadot/api';
import { Keyring } from '@polkadot/keyring';
import { cryptoWaitReady } from '@polkadot/util-crypto';

const channelId = process.argv[2];
if (!channelId || !channelId.startsWith('0x')) { console.error('usage: flop-timeout-recover.mjs <channelIdHex>'); process.exit(2); }
const pw = process.env.FLOP_PW;
if (!pw) { console.error('FLOP_PW env var is required'); process.exit(2); }

await cryptoWaitReady();
const KEYSTORE_PATH = process.env.FLOP_KEYSTORE || (process.env.HOME + '/.flop/keystore.json');
const keystore = JSON.parse(fs.readFileSync(KEYSTORE_PATH, 'utf8'));
const keyring = new Keyring({ type: 'sr25519' });
const pair = keyring.addFromJson(keystore);
pair.unlock(pw);
console.log('SIGNER:', pair.address);

const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const head = await api.rpc.chain.getHeader();
const block = head.number.toNumber();
console.log('HEAD BLOCK:', block);

const chOpt = await api.query.computeChannel.channels(channelId);
if (chOpt.isNone) { console.log('CHANNEL NOT FOUND:', channelId); await api.disconnect(); process.exit(1); }
const ch = chOpt.unwrap().toJSON();
const state = Object.keys(ch.state)[0];
console.log('CHANNEL STATE:', state, '| openedAt:', ch.openedAt, '| maxDuration:', ch.maxDuration, '| miner:', ch.miner);
const threshold = (ch.openedAt ?? 0) + (ch.maxDuration ?? 1200);
console.log('TIMEOUT THRESHOLD BLOCK:', threshold, '| past threshold:', block >= threshold);
if (state !== 'Open') { console.log('NOT in Open state — timeout not applicable.'); await api.disconnect(); process.exit(1); }
if (block < threshold) { console.log('NOT past timeout threshold yet — wait until block', threshold); await api.disconnect(); process.exit(1); }

console.log('Sending computeChannel.timeout...');
const unsub = await api.tx.computeChannel.timeout(channelId).signAndSend(pair, ({ status, events, dispatchError }) => {
  if (status.isInBlock) console.log('IN BLOCK:', status.asInBlock.toHex());
  if (status.isFinalized) {
    console.log('FINALIZED:', status.asFinalized.toHex());
    for (const { event } of events) {
      if (api.events.computeChannel && api.events.computeChannel.TimedOutRefunded && api.events.computeChannel.TimedOutRefunded.is(event)) {
        console.log('EVENT: TimedOutRefunded — escrow refunded');
      }
      if (api.events.system.ExtrinsicFailed.is(event)) console.log('EVENT: ExtrinsicFailed', event.data.toJSON());
    }
    unsub();
  }
  if (dispatchError) { console.log('DISPATCH ERROR:', dispatchError.toString()); }
});
// wait for finalization
await new Promise((r) => setTimeout(r, 90000));
const bal = await api.query.system.account(pair.address);
console.log('BALANCE AFTER (free):', bal.data.free.toString(), 'raw =', (Number(bal.data.free.toString()) / 1e18).toFixed(4), 'FLOP');
await api.disconnect();
process.exit(0);
