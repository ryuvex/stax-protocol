# Stax agent integrations

Tools that let AI agents trade Stax baskets on Robinhood Chain (chain 4663). They all sit on top of the public
Stax API (`https://stax.finance/api/v1`), which returns **unsigned** transactions: the agent's or user's own wallet
signs, and Stax never holds funds.

| Folder | For |
|---|---|
| [`plugin-stax`](./plugin-stax) | ElizaOS agents (`@staxfinance/plugin-stax`) |
| [`bankr-skill/stax`](./bankr-skill/stax) | Bankr agents |

## MCP

Claude and other MCP clients connect to the hosted Stax server (setup at https://stax.finance/developers).

| Tool | What it returns |
|---|---|
| `list_baskets`, `get_basket`, `basket_movers` | Live prices, TVL, holdings and daily moves |
| `buy_basket_link` | A link to buy or sell a basket |
| `list_tickers`, `design_index_fund` | Stocks a new fund can hold, and a launch link for it |
| `leverage_trade_link` | A leverage trade filled in: side, leverage, margin and an optional stop loss |
| `stax_info` | Fees, rewards, staking and how to start |

The server is read-only. Trade tools return a link, and the user checks and signs it on stax.finance, so an agent can
prepare a trade but can never place one.

Standalone repo: https://github.com/ryuvex/stax-agent-kit
