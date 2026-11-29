// @staxfinance/plugin-stax -- ElizaOS plugin for Stax (https://stax.finance).
// Stax: tokenized stock index baskets on Robinhood Chain (chain 4663). Each basket is one ERC-20 holding
// real Robinhood stock tokens, priced by Chainlink, minted and redeemed with USDG.
//
// Actions:  STAX_LIST_BASKETS, STAX_BUY_BASKET, STAX_SELL_BASKET
// Provider: STAX_BASKETS (live basket list for the agent's context)
//
// Safe by default: buy/sell return UNSIGNED transactions for a wallet to sign. Only when the operator sets
// STAX_AUTO_EXECUTE=true and EVM_PRIVATE_KEY does the agent sign from its own wallet, capped by STAX_MAX_USD.
import type { Action, ActionResult, HandlerCallback, IAgentRuntime, Memory, Plugin, Provider, State } from "@elizaos/core";
import type { Hex } from "viem";
import { StaxClient, type Basket, type Prepared } from "./client";

let client: StaxClient | null = null;
function stax(runtime: IAgentRuntime): StaxClient {
  if (client) return client;
  const get = (k: string) => (runtime.getSetting(k) as string | undefined) ?? process.env[k];
  const apiKey = get("STAX_API_KEY");
  if (!apiKey) throw new Error("Set STAX_API_KEY (free at https://stax.finance/developers).");
  const pk = get("EVM_PRIVATE_KEY");
  client = new StaxClient({
    apiKey,
    apiUrl: get("STAX_API_URL") ?? "https://stax.finance/api/v1",
    rpcUrl: get("STAX_RPC_URL") ?? "https://rpc.mainnet.chain.robinhood.com",
    autoExecute: String(get("STAX_AUTO_EXECUTE") ?? "false").toLowerCase() === "true",
    maxUsd: Number(get("STAX_MAX_USD") ?? 100) || 100,
    privateKey: pk ? ((pk.startsWith("0x") ? pk : `0x${pk}`) as Hex) : undefined,
  });
  return client;
}

const usd = (n: number | null) => (n === null ? "n/a" : `$${n.toLocaleString(undefined, { maximumFractionDigits: n < 10 ? 4 : 2 })}`);
const line = (b: Basket) =>
  `${b.name} (${b.id}, ${b.symbol}): price ${usd(b.priceUsd)}, TVL ${usd(b.tvlUsd)}${b.mintPaused ? ", minting paused" : ""}. Holds ${b.holdings.map((h) => `${h.symbol} ${h.weightPct}%`).join(", ")}.`;
const ADDR = /0x[0-9a-fA-F]{40}/;
const AMOUNT = /\$?\s?(\d+(?:\.\d+)?)\s?(?:usd|usdg|dollars|\$)?/i;

function txText(p: Prepared) {
  return p.transactions
    .map((t, i) => `${i + 1}. ${t.description}\n   to: ${t.to}\n   data: ${t.data.slice(0, 18)}... (full calldata in the response data)\n   gas: ${t.gas}, chainId: ${t.chainId}`)
    .join("\n") + (p.next ? `\nNext: ${p.next}` : "");
}

const listBaskets: Action = {
  name: "STAX_LIST_BASKETS",
  similes: ["LIST_STOCK_BASKETS", "STAX_BASKETS", "SHOW_INDEXES", "TOKENIZED_STOCK_BASKETS"],
  description: "List Stax's live tokenized stock index baskets on Robinhood Chain with price, TVL and holdings.",
  validate: async () => true,
  handler: async (runtime: IAgentRuntime, _m: Memory, _s?: State, _o?: any, callback?: HandlerCallback): Promise<ActionResult> => {
    try {
      const live = (await stax(runtime).baskets()).filter((b) => b.status === "live");
      const text = `Stax baskets live on Robinhood Chain:\n${live.map((b) => `- ${line(b)}`).join("\n")}\nBuy any of them in one transaction at https://stax.finance`;
      await callback?.({ text, actions: ["STAX_LIST_BASKETS"] });
      return { success: true, text, data: { baskets: live } };
    } catch (e: any) {
      await callback?.({ text: `Couldn't load Stax baskets: ${e.message}` });
      return { success: false, error: e };
    }
  },
  examples: [
    [{ name: "{{user}}", content: { text: "What stock baskets can I buy on Robinhood Chain?" } },
     { name: "{{agent}}", content: { text: "Here are the live Stax baskets...", actions: ["STAX_LIST_BASKETS"] } }],
  ],
};

const buyBasket: Action = {
  name: "STAX_BUY_BASKET",
  similes: ["BUY_STOCK_BASKET", "BUY_INDEX", "STAX_MINT", "INVEST_IN_BASKET"],
  description: "Buy a Stax stock basket with USDG on Robinhood Chain, e.g. 'buy $20 of AI Labs' or 'buy $50 of Mag 7 for 0x...'.",
  validate: async (_r: IAgentRuntime, m: Memory) => /\bbuy|invest|mint|purchase\b/i.test(m.content?.text ?? ""),
  handler: async (runtime, message, _s, _o, callback): Promise<ActionResult> => {
    const text = message.content?.text ?? "";
    try {
      const c = stax(runtime);
      const basket = await c.findBasket(text);
      if (!basket) {
        const names = (await c.baskets()).filter((b) => b.status === "live").map((b) => b.name).join(", ");
        await callback?.({ text: `Which basket? Live ones: ${names}.` });
        return { success: false, text: "basket not found" };
      }
      const amount = Number(text.replace(ADDR, "").match(AMOUNT)?.[1]);
      if (!(amount > 0)) {
        await callback?.({ text: `How much USDG do you want to put into ${basket.name}?` });
        return { success: false, text: "amount missing" };
      }
      const wallet = text.match(ADDR)?.[0] ?? c.agentAddress();
      if (!wallet) {
        await callback?.({ text: `Send the wallet address that will buy ${basket.name} (it signs the transaction itself).` });
        return { success: false, text: "wallet missing" };
      }
      if (c.canExecute() && wallet.toLowerCase() === c.agentAddress()?.toLowerCase()) {
        const cap = Number(runtime.getSetting("STAX_MAX_USD") ?? 100) || 100;
        if (amount > cap) {
          await callback?.({ text: `That's over this agent's limit of $${cap} per buy.` });
          return { success: false, text: "over cap" };
        }
        const hashes = await c.execute(() => c.prepareBuy(basket.id, wallet, amount));
        const out = `Bought $${amount} of ${basket.name}. Tx: ${hashes.map((h) => `https://robinhoodchain.blockscout.com/tx/${h}`).join(" , ")}`;
        await callback?.({ text: out, actions: ["STAX_BUY_BASKET"] });
        return { success: true, text: out, data: { hashes } };
      }
      const prep = await c.prepareBuy(basket.id, wallet, amount);
      const out = `Ready to buy $${amount} of ${basket.name} for ${wallet}. Sign these on Robinhood Chain:\n${txText(prep)}\nOr do it in the app: ${basket.links.mint}`;
      await callback?.({ text: out, actions: ["STAX_BUY_BASKET"] });
      return { success: true, text: out, data: prep };
    } catch (e: any) {
      await callback?.({ text: `Couldn't prepare the buy: ${e.message}` });
      return { success: false, error: e };
    }
  },
  examples: [
    [{ name: "{{user}}", content: { text: "Buy $20 of AI Labs for 0x1234567890abcdef1234567890abcdef12345678" } },
     { name: "{{agent}}", content: { text: "Ready to buy $20 of AI Labs...", actions: ["STAX_BUY_BASKET"] } }],
  ],
};

const sellBasket: Action = {
  name: "STAX_SELL_BASKET",
  similes: ["SELL_STOCK_BASKET", "REDEEM_BASKET", "STAX_REDEEM", "EXIT_BASKET"],
  description: "Sell (redeem) a Stax basket back to USDG, e.g. 'sell all my Mag 7' or 'sell 1.5 AI Labs for 0x...'.",
  validate: async (_r: IAgentRuntime, m: Memory) => /\bsell|redeem|exit|cash out\b/i.test(m.content?.text ?? ""),
  handler: async (runtime, message, _s, _o, callback): Promise<ActionResult> => {
    const text = message.content?.text ?? "";
    try {
      const c = stax(runtime);
      const basket = await c.findBasket(text);
      if (!basket) { await callback?.({ text: "Which basket do you want to sell?" }); return { success: false, text: "basket not found" }; }
      const wallet = text.match(ADDR)?.[0] ?? c.agentAddress();
      if (!wallet) { await callback?.({ text: "Send the wallet address that holds the basket." }); return { success: false, text: "wallet missing" }; }
      const tokens = /\ball\b/i.test(text) ? "all" : (text.replace(ADDR, "").match(/(\d+(?:\.\d+)?)/)?.[1] ?? "all");
      if (c.canExecute() && wallet.toLowerCase() === c.agentAddress()?.toLowerCase()) {
        const hashes = await c.execute(() => c.prepareSell(basket.id, wallet, tokens));
        const out = `Sold ${tokens} ${basket.symbol}. Tx: ${hashes.map((h) => `https://robinhoodchain.blockscout.com/tx/${h}`).join(" , ")}`;
        await callback?.({ text: out, actions: ["STAX_SELL_BASKET"] });
        return { success: true, text: out, data: { hashes } };
      }
      const prep = await c.prepareSell(basket.id, wallet, tokens);
      const out = `Ready to sell ${tokens} ${basket.symbol} for ${wallet}:\n${txText(prep)}`;
      await callback?.({ text: out, actions: ["STAX_SELL_BASKET"] });
      return { success: true, text: out, data: prep };
    } catch (e: any) {
      await callback?.({ text: `Couldn't prepare the sell: ${e.message}` });
      return { success: false, error: e };
    }
  },
  examples: [
    [{ name: "{{user}}", content: { text: "Sell all my Mag 7 for 0x1234567890abcdef1234567890abcdef12345678" } },
     { name: "{{agent}}", content: { text: "Ready to sell all sMAG7...", actions: ["STAX_SELL_BASKET"] } }],
  ],
};

const basketsProvider: Provider = {
  name: "STAX_BASKETS",
  description: "Live Stax stock baskets on Robinhood Chain (price, TVL, holdings).",
  dynamic: true,
  get: async (runtime: IAgentRuntime) => {
    try {
      const live = (await stax(runtime).baskets()).filter((b) => b.status === "live");
      return { text: `# Stax baskets (Robinhood Chain)\n${live.map(line).join("\n")}`, data: { baskets: live } };
    } catch {
      return { text: "" };
    }
  },
};

export const staxPlugin: Plugin = {
  name: "stax",
  description: "Buy and sell tokenized stock index baskets on Robinhood Chain via Stax (stax.finance).",
  actions: [listBaskets, buyBasket, sellBasket],
  providers: [basketsProvider],
};

export default staxPlugin;
export { StaxClient } from "./client";
