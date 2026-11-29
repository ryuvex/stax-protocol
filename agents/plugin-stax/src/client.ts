// Thin client for the Stax public API (https://stax.finance/developers).
// Buy/sell endpoints return UNSIGNED transactions; Stax never holds funds or signs anything.
import { createPublicClient, createWalletClient, defineChain, http, type Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";

export const robinhoodChain = defineChain({
  id: 4663,
  name: "Robinhood Chain",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: ["https://rpc.mainnet.chain.robinhood.com"] } },
  blockExplorers: { default: { name: "Blockscout", url: "https://robinhoodchain.blockscout.com" } },
});

export type Holding = { symbol: string; name: string; weightPct: number; priceFeed: "chainlink" | "twap" };
export type Basket = {
  id: string; symbol: string; name: string; tagline: string; priceUsd: number | null; tvlUsd: number | null;
  status: "live" | "empty" | "not_onchain" | "unavailable"; mintPaused: boolean | null; holdings: Holding[];
  links: { page: string; mint: string };
};
export type PreparedTx = { step: "approve" | "mint" | "redeem"; chainId: number; from: string; to: Hex; data: Hex; value: string; gas: string; description: string };
export type Prepared = { transactions: PreparedTx[]; next: string | null; expiresAt?: string | null };

export type StaxConfig = { apiKey: string; apiUrl: string; rpcUrl: string; autoExecute: boolean; maxUsd: number; privateKey?: Hex };

export class StaxClient {
  constructor(private cfg: StaxConfig) {}

  private async req<T>(path: string, init?: RequestInit): Promise<T> {
    const r = await fetch(this.cfg.apiUrl.replace(/\/$/, "") + path, {
      ...init,
      headers: { "content-type": "application/json", "x-api-key": this.cfg.apiKey, ...(init?.headers ?? {}) },
      signal: AbortSignal.timeout(20_000),
    });
    const j: any = await r.json().catch(() => ({}));
    if (!r.ok) throw new Error(j?.error ?? `Stax API ${r.status}`);
    return j as T;
  }

  private cache: { at: number; baskets: Basket[] } | null = null;
  async baskets(): Promise<Basket[]> {
    if (this.cache && Date.now() - this.cache.at < 60_000) return this.cache.baskets;
    const j = await this.req<{ baskets: Basket[] }>("/baskets");
    this.cache = { at: Date.now(), baskets: j.baskets ?? [] };
    return this.cache.baskets;
  }
  basket(id: string) { return this.req<Basket>(`/baskets/${encodeURIComponent(id)}?history=7d`); }
  prepareBuy(id: string, wallet: string, amountUsd: number) {
    return this.req<Prepared>(`/baskets/${encodeURIComponent(id)}/buy`, { method: "POST", body: JSON.stringify({ wallet, amountUsd }) });
  }
  prepareSell(id: string, wallet: string, tokens: string) {
    return this.req<Prepared>(`/baskets/${encodeURIComponent(id)}/sell`, { method: "POST", body: JSON.stringify({ wallet, tokens }) });
  }

  /** Match free text like "mag 7", "AI labs", "semis" to a basket. */
  async findBasket(text: string): Promise<Basket | null> {
    const t = ` ${text.toLowerCase().replace(/[^a-z0-9 ]/g, " ").replace(/\s+/g, " ")} `;
    const list = await this.baskets();
    const scored = list
      .map((b) => {
        const names = [b.id, b.name, b.symbol, b.symbol.replace(/^s/i, "")].map((n) => n.toLowerCase().replace(/[^a-z0-9 ]/g, " ").trim());
        const hit = names.filter((n) => n && t.includes(` ${n} `)).sort((a, z) => z.length - a.length)[0];
        return { b, score: hit ? hit.length : 0 };
      })
      .filter((x) => x.score > 0)
      .sort((a, z) => z.score - a.score);
    return scored[0]?.b ?? null;
  }

  canExecute() { return this.cfg.autoExecute && !!this.cfg.privateKey; }
  agentAddress() { return this.cfg.privateKey ? privateKeyToAccount(this.cfg.privateKey).address : null; }

  /**
   * Sign and send prepared transactions from the agent's OWN wallet (only when STAX_AUTO_EXECUTE=true).
   * Only ever sends to the addresses the Stax API returned, from the agent's address, with zero ETH value.
   */
  async execute(prep: () => Promise<Prepared>): Promise<string[]> {
    if (!this.cfg.privateKey) throw new Error("No agent wallet configured.");
    const account = privateKeyToAccount(this.cfg.privateKey);
    const chain = { ...robinhoodChain, rpcUrls: { default: { http: [this.cfg.rpcUrl] } } };
    const wallet = createWalletClient({ account, chain, transport: http(this.cfg.rpcUrl) });
    const pub = createPublicClient({ chain, transport: http(this.cfg.rpcUrl) });
    const hashes: string[] = [];
    for (let round = 0; round < 3; round++) {
      const p = await prep();
      const tx = p.transactions?.[0];
      if (!tx) break;
      if (tx.chainId !== 4663 || tx.from.toLowerCase() !== account.address.toLowerCase() || BigInt(tx.value) !== 0n)
        throw new Error("Refusing an unexpected transaction from the API.");
      const hash = await wallet.sendTransaction({ to: tx.to, data: tx.data, gas: BigInt(tx.gas), value: 0n });
      const rc = await pub.waitForTransactionReceipt({ hash });
      if (rc.status !== "success") throw new Error(`Transaction reverted: ${hash}`);
      hashes.push(hash);
      if (tx.step !== "approve") break; // mint/redeem done
      await new Promise((r) => setTimeout(r, 2500)); // approval confirmed; fetch the fresh buy tx
    }
    return hashes;
  }
}
