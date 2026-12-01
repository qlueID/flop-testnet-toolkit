// Print one FLOP channel's state by ID (fast single storage read).
// Usage: node flop-channel-one.mjs <channelIdHex>
import { ApiPromise, WsProvider } from '@polkadot/api';
const channelId = process.argv[2];
const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const head = (await api.rpc.chain.getHeader()).number.toNumber();
console.log('HEAD BLOCK:', head);
const opt = await api.query.computeChannel.channels(channelId);
if (opt.isNone) { console.log('CHANNEL:', channelId, '-> NOT FOUND (closed/removed)'); }
else {
  const ch = opt.unwrap().toJSON();
  console.log('CHANNEL:', channelId);
  console.log('STATE:', JSON.stringify(ch.state), '| openedAt:', ch.openedAt, '| maxDuration:', ch.maxDuration, '| miner:', ch.miner, '| agent:', ch.agent);
  console.log('escrow:', ch.escrow, '| settledTurns:', JSON.stringify(ch.settledTurns), '| lockedComputeConsumed:', ch.lockedComputeConsumed);
}
await api.disconnect();
process.exit(0);
