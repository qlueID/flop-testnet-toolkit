import { ApiPromise, WsProvider } from '@polkadot/api';
const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const head = (await api.rpc.chain.getHeader()).number.toNumber();
console.log('HEAD BLOCK:', head);
console.log('--- computeChannel consts ---');
const c = api.consts.computeChannel;
for (const k of Object.keys(c)) { console.log(k, '=', c[k].toString()); }
console.log('--- expire_force_open tx ---');
console.log(JSON.stringify(api.tx.computeChannel.expireForceOpen.meta.toJSON(), null, 1).slice(0, 800));
console.log('--- timeout tx ---');
console.log(JSON.stringify(api.tx.computeChannel.timeout.meta.toJSON(), null, 1).slice(0, 500));
await api.disconnect();
process.exit(0);
