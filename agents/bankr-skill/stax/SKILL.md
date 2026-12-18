---
name: stax
description: Buy and sell tokenized stock index baskets on Robinhood Chain (chain 4663) with Stax. One ERC-20 per basket (Mag 7, AI Labs with 30% Anthropic, Semiconductors, Crypto Stocks and more), backed 1:1 by Robinhood stock tokens and priced by Chainlink. Use when the user wants exposure to a group of stocks in one transaction.
---

# Stax: stock index baskets on Robinhood Chain

Stax baskets are ERC-20 tokens on Robinhood Chain (chain id 4663). Each one holds real Robinhood stock tokens at fixed weights, priced by Chainlink (plus an on-chain TWAP for a few tickers). Baskets are minted and redeemed with USDG (`0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168`, 6 decimals). Fee: 0.25% on mint and redeem.

API base: `https://stax.finance/api/v1`. Send `x-api-key: <STAX_API_KEY>` on every request (free key at https://stax.finance/developers).

## Endpoints

| What | Request |
|---|---|
| List baskets | `GET /baskets` |
| One basket (+ price history) | `GET /baskets/{id}?history=24h\|7d` |
| Prepare a buy | `POST /baskets/{id}/buy` body `{ "wallet": "0x...", "amountUsd": 20 }` |
| Prepare a sell | `POST /baskets/{id}/sell` body `{ "wallet": "0x...", "tokens": "1.5" \| "all" }` |

Buy and sell return **unsigned** transactions in `transactions[]` (`to`, `data`, `gas`, `chainId: 4663`, `value: "0x0"`). Submit each one from the user's wallet via Bankr `/wallet/submit` on chain 4663.

## Buy flow

1. `GET /baskets`, pick the basket by `id` (e.g. `ailabs`, `mag7`, `semiconductors`). Only use baskets with `status: "live"` and `mintPaused: false`.
2. `POST /baskets/{id}/buy` with the user's wallet and USD amount (must hold that much USDG).
3. If the returned step is `approve`, submit it, wait for confirmation, then call buy again to get the fresh `mint` transaction. Submit that.
4. Confirm with the explorer link `https://robinhoodchain.blockscout.com/tx/<hash>`.

## Sell flow

`POST /baskets/{id}/sell` with `tokens` (decimal string) or `"all"`, then submit the returned `redeem` transaction. The user receives USDG.

## Notes

- Never send a transaction whose `chainId` isn't 4663 or whose `from` isn't the user's wallet.
- Prices pause automatically if an oracle is stale (for example some stock tokens over weekends); if a prepare call errors, tell the user and retry later.
- Stock tokens on Robinhood Chain are not available to US persons.
- Example: "Buy $25 of AI Labs" → `POST /baskets/ailabs/buy {"wallet":"<user>","amountUsd":25}`.
