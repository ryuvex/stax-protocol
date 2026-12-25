# Stax deployments (Robinhood Chain mainnet)

Chain: **Robinhood Chain**, chain id **4663** · Explorer: https://robinhoodchain.blockscout.com
Last checked on-chain: 2026-12-25.

## Core contracts

| Contract | Address |
|---|---|
| StaxVaultV2 (current vault) | `0xAda84161033C0Cc54EF21CEeF913A8fEC4239b33` |
| StaxVault V1 (original vault, still redeemable) | `0x13045D3Dab253fDB15181C16f135D612fa8546E6` |
| UnifiedTwapRegistry (current) | `0xdb21d05de573c537faf5e1db083a90f290eb75b0` |
| UnifiedTwapRegistry (first, used by AMC/NFLX) | `0x13f3ddfdcc264c858b8915cff070704fed97203b` |
| StaxInKindVault (any-stock baskets) | `0xa629a8cf6206cd01d3fbcb4d41ed5e4074b6475f` |
| StaxInKindZap (USDG in and out of in-kind baskets) | `0x8f271a341c3512261cb02b4985286675058502f0` |
| StaxV3RouteValidator | `0xee85b813740730f29fa20d8b7e5ded33a08c6dd5` |
| User basket factory (community baskets) | `0x1de6a6bD0C62097A7559A29a76e41985558f9918` |
| StaxStaking | `0x8e31193dB01cEE4be56487394955d46b234d3eCF` |
| StaxRewardsDistributor | `0x70C872fb43BfC0Ad910c3D024e417b2F0F64dD61` |

## Tokens

| Token | Address |
|---|---|
| STAX | `0x9CC546a4091f184898C4155C1B9F6290075eF8Fb` |
| USDG (mint/redeem asset, 6 decimals) | `0x5fc5360D0400a0Fd4f2af552ADD042D716F1d168` |

STAX trades on Uniswap V4 (STAX/ETH, pool id `0x59c4d64edc16d5621d0b38fb690370577679310967f6b3af0e733f4636c7b236`).
Buy-and-burn swaps through a STAX/USDG Uniswap V4 pool (fee 0.25%, tick spacing 25, no hook) set once on both vaults.

## Official baskets

### StaxInKindVault

No price feeds: each share is a fixed amount of each stock token, set when the basket was created. Percentages are the
split at launch and drift with prices.

| ID | Basket | Share token | Holdings at launch |
|---|---|---|---|
| 2 | Defense & Space (sDEFENSE) | `0xe2dc392f3553fcb27fd26d95b47a2c57e5247faf` | SPCX 35, LMT 25, BA 20, PLTR 20 |
| 1 | Internet Natives (sNATIVE) | `0x28cf374908352564694e548a438aa8c98a51bb64` | RDDT 25, RBLX 25, HIMS 25, NET 25 |

### Vault baskets

Weights in percent. **CL** = priced by Chainlink, **TWAP** = priced by an on-chain Uniswap V3 TWAP through the registry.

### StaxVaultV2

| ID | Basket | Share token | Holdings |
|---|---|---|---|
| 12 | Hard Tech (sHARD) | `0x408413ea9903d670df1727b1b91cc816fa3c6c12` | INTC 35, DELL 25, USAR 25, SNDK 15 |
| 11 | Food & Drink (sFOOD) | `0x417bf86d15e4ea41982f1e5deaf0cce2078668a0` | KO 25, MNST 25, DPZ 25, SBUX 25 |
| 9 | AI Labs (sAILABS) | `0xa8ad7063b14133ee44f6d8e9af869bc315772e6f` | ANT 30 (TWAP), NVDA 20, MSFT 15, GOOGL 15, AMZN 10, META 10 (CL) |
| 8 | Crypto Stocks (sCRYPTO) | `0x5e9079a80289c425957b872e356116deb14213a1` | COIN 34, MSTR 33, CRCL 33 (CL) |
| 7 | AI Infrastructure (sAIINFRA) | `0x76dd3e29467220f767bf3dd54c43e6e5ecb2e5d8` | NVDA 60, ORCL 15, NBIS 12.5, CRWV 12.5 (CL) |
| 6 | Healthcare (sHEALTH) | `0x5458cdeea6453413061276b242e49e92af584df7` | LLY 70, PFE 30 (TWAP) |
| 5 | Semiconductors (sSEMI) | `0xf10878c1c3729751624626adf23deda74428d00d` | MU 60, AMD 30, ASML 10 (CL) |
| 4 | Index Blend (sINDEX) | `0xd84d573bbf327dafe6aa437cb73160ce43db3d9d` | SPY 60, QQQ 40 (CL) |
| 3 | Retail Favorites (sRETAIL) | `0x3d34b99031c214ae907353afdc0efbca850dfe12` | GME 20, PLTR 20, CRCL 20 (CL), AMC 20, NFLX 20 (TWAP) |

ID 10 (Pre-IPO, sPREIPO) exists on-chain but isn't listed in the app. IDs 1 and 2 on V2 were single-ticker validation baskets (AMC, NFLX) and are mint-paused.

### StaxVault V1

| ID | Basket | Share token | Holdings (all CL) |
|---|---|---|---|
| 1 | Commodities (sCOMM) | `0xfc53e28fe5b177cefb34fbf64e9318d342d9835b` | USO 50, SLV 50 |
| 2 | Retail Favorites V1 | `0x65526c526a237c4483e67b4b7d6a57f51f63da4d` | GME 33.34, PLTR 33.33, CRCL 33.33 |
| 3 | Mag 7 (sMAG7) | `0x942d9b04a46714acdb294add3099762e816f1432` | AAPL, MSFT, GOOGL, AMZN, NVDA, META 14.3 each, TSLA 14.2 |
| 4 | Mag 7 Cap-Weighted (sMAG7CAP) | `0x7969e4c6beaa7e2676980d59bcdeef50003ab347` | NVDA 22.96, AAPL 19.65, GOOGL 18.2, MSFT 15.63, AMZN 12.43, META 6.19, TSLA 4.94 |

## Pricing notes

- Chainlink tickers use Robinhood stock-token feeds with a staleness limit and the `oraclePaused` check.
- TWAP tickers use a Uniswap V3 USDG pool through `UnifiedTwapRegistry`, which rejects a quote when the pool's
  latest observation is too old, in-range liquidity is too thin, or spot deviates too far from the TWAP.
  Minting and redeeming for that basket pause automatically until the pool is healthy again.
- Per-ticker swap slippage on V2 is 2% (200 bps).
- Retail Favorites (V2 #3) is currently paused by design: the AMC and NFLX pools have not traded for several weeks,
  so their TWAP observations are stale.

## Fees

0.25% on mint and redeem: 50% buy-and-burn STAX, 30% rewards to basket holders, 20% treasury.
