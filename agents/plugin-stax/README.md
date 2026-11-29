# Stax Agent Kit

Tools that let AI agents trade **Stax**: tokenized stock index baskets on Robinhood Chain (chain 4663).
Each basket is one ERC-20 backed 1:1 by Robinhood stock tokens, priced by Chainlink, minted and redeemed with USDG.

| Package | For |
|---|---|
| [`plugin-stax`](./plugin-stax) | ElizaOS agents (`@staxfinance/plugin-stax`) |
| [`bankr-skill/stax`](./bankr-skill/stax) | Bankr agents |
| Claude / MCP | Already live: see https://stax.finance/developers |

All of them use the public Stax API (`https://stax.finance/api/v1`). Buy and sell calls return **unsigned** transactions: Stax never holds funds or signs anything.

## ElizaOS quick start

```bash
npm i @staxfinance/plugin-stax
```

```ts
import staxPlugin from "@staxfinance/plugin-stax";
export const character = { name: "Trader", plugins: [staxPlugin], settings: { secrets: { STAX_API_KEY: "..." } } };
```

Then ask your agent: *"What stock baskets can I buy?"*, *"Buy $20 of AI Labs for 0x..."*, *"Sell all my Mag 7"*.

Optional: set `STAX_AUTO_EXECUTE=true` and `EVM_PRIVATE_KEY` to let the agent trade from its **own** wallet, capped per buy by `STAX_MAX_USD` (default $100).

## Links

- App: https://stax.finance
- API docs: https://stax.finance/developers
- X: https://x.com/StaxFinance

MIT licensed.
