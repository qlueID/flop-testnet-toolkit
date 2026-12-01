// Query FLOP testnet ComputeChannel storage for channels of one agent.
// Usage: node flop-channel-query.mjs <agent-ss58>
import { ApiPromise, WsProvider } from '@polkadot/api';

const AGENT = process.argv[2];
const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const header = await api.rpc.chain.getHeader();
console.log('HEAD BLOCK:', header.number.toNumber());

const q = api.query.computeChannel;
console.log('computeChannel storage keys:', Object.keys(q));
let entries = [];
try {
  entries = await q.channels.entries();
} catch (e) {
  console.log('channels.entries() failed:', e.message);
  process.exit(1);
}
console.log('TOTAL CHANNELS ON CHAIN:', entries.length);
let found = 0;
for (const [key, opt] of entries) {
  const ch = opt.unwrapOr(null);
  if (!ch) continue;
  const j = ch.toJSON();
  const agent = j.agent || j.agentId || '';
  const id = key.args[0].toHex ? key.args[0].toHex() : String(key.args[0]);
  if (agent === AGENT) {
    found++;
    console.log('--- MATCH ---');
    console.log('channelId:', id);
    console.log(JSON.stringify(j, null, 2));
  }
}
console.log('MATCHES FOR AGENT:', found);
await api.disconnect();
process.exit(0);
