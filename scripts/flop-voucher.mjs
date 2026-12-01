// Find the FLOP testnet "Agent Voucher" balance for one account.
// Queries the Assets pallet: lists asset metadata and the account's balance per asset.
// Usage: node flop-voucher.mjs <agent-ss58>
import { ApiPromise, WsProvider } from '@polkadot/api';
const account = process.argv[2];
const api = await ApiPromise.create({ provider: new WsProvider('wss://testnet.flop.network') });
await api.isReady;
const head = (await api.rpc.chain.getHeader()).number.toNumber();
console.log('HEAD BLOCK:', head);
// Enumerate all asset IDs and check the account's balance for each.
const assetIds = await api.query.assets.asset.keys();
console.log('TOTAL ASSETS:', assetIds.length);
for (const key of assetIds) {
  const id = key.args[0].toString();
  const meta = await api.query.assets.metadata(id);
  const m = meta.toJSON();
  const bal = await api.query.assets.account(id, account);
  const b = bal.toJSON();
  if (b) {
    console.log('ASSET', id, '| name:', m.name, '| symbol:', m.symbol, '| decimals:', m.decimals, '| balance:', b.balance, '| raw:', JSON.stringify(b));
  }
}
await api.disconnect();
process.exit(0);
