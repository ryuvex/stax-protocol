# Stax Protocol

Tokenized stock index baskets on **Robinhood Chain** (chain id 4663). One ERC-20 holds several stock tokens. Mint it
with USDG, redeem it any time.

**App:** https://stax.finance · **Docs:** https://stax.finance/docs · **API and MCP:** https://stax.finance/developers ·
**X:** https://x.com/StaxFinance

## How it works

There are two kinds of basket.

| | StaxVaultV2 | StaxInKindVault |
|---|---|---|
| Deposit | USDG | The stock tokens themselves, or USDG through the zap |
| Pricing | Chainlink feeds, or a Uniswap V3 TWAP for a few tickers | None needed. Each share is a fixed amount of each stock token |
| Redeem | USDG, or the stock tokens | The stock tokens, or USDG through the zap |
| Stocks | Tickers with their own Uniswap pool | Any allowlisted Robinhood stock token that an aggregator can reach |

`StaxInKindZap` turns USDG into a basket in one transaction: one swap per stock, then the mint. It holds nothing between
transactions and can only call allowlisted targets.

## What's in here

| Path | What |
|---|---|
| [`contracts/`](./contracts) | Vaults, zap, user basket factory, staking, rewards, price adapters |
| [`test/`](./test) | Foundry and Hardhat tests, including fuzz, invariant and mainnet-fork suites |
| [`sdk/`](./sdk) | Small dependency-free modules used by the app: on-chain gifts and plain-English trade orders |
| [`agents/`](./agents) | Integrations for AI agents: ElizaOS plugin, Bankr skill, MCP |
| [`scripts/`](./scripts) | Deployment, ticker onboarding, rewards epochs, monitoring |
| [`docs/DEPLOYMENTS.md`](./docs/DEPLOYMENTS.md) | Every live address and basket |
| [`TRUST_ASSUMPTIONS.md`](./TRUST_ASSUMPTIONS.md) | What the owner can and can't do. Read this before depositing |

## Run the tests

```bash
git submodule update --init --recursive
npm install

forge test --match-path "test/StaxInKind*"   # in-kind vault and zap
npm run test:local                           # StaxVault and StaxVaultV2
npm run test:sdk                             # gifts and trade orders
```

The fork tests also need a Robinhood Chain RPC. See `hardhat.config.ts`.

## Security

Internal review notes are in [`docs/`](./docs). They are our own work, not a third-party audit. If you find a problem,
please message [@StaxFinance](https://x.com/StaxFinance) on X before making it public.

Tokenized stocks and leverage carry risk. Nothing here is financial advice.
