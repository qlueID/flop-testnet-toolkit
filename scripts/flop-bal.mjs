// Print the free/reserved/frozen FLOP balance of one SS58 address (testnet).
// Usage: node flop-bal.mjs <agent-ss58>
import { ApiPromise, WsProvider } from '@polkadot/api';
const account = process.argv[2];
if (!account) { console.error('usage: node flop-bal.mjs <agent-ss58>'); process.exit(2); }
const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const a = await api.query.system.account(account);
console.log('free:', a.data.free.toString(), '=', (Number(a.data.free.toString()) / 1e18).toFixed(4), 'FLOP');
console.log('reserved:', a.data.reserved.toString(), '| frozen:', a.data.frozen.toString());
await api.disconnect();
process.exit(0);
