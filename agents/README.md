# Stax agent integrations

Tools that let AI agents trade Stax baskets on Robinhood Chain (chain 4663). They all sit on top of the public
Stax API (`https://stax.finance/api/v1`), which returns **unsigned** transactions: the agent's or user's own wallet
signs, and Stax never holds funds.

| Folder | For |
|---|---|
| [`plugin-stax`](./plugin-stax) | ElizaOS agents (`@staxfinance/plugin-stax`) |
| [`bankr-skill/stax`](./bankr-skill/stax) | Bankr agents |

Claude agents connect through the Stax MCP connector (see https://stax.finance/developers).

Standalone repo: https://github.com/ryuvex/stax-agent-kit
