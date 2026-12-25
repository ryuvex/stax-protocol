// Leverage trades typed in plain words: "long AMD 3x with $50, get me out if I'm down $10".
//
// Everything that touches money here is read from the user's own words by fixed rules, never by an AI
// model. If any part is unclear we return null and the agents answer instead. Nothing in this file sends
// anything: it only fills in a card the user has to check and approve.

/** Where to get out: a price, a % move against the entry, or a dollar loss. */
export type Stop = { by: "price"; value: number } | { by: "pct"; value: number } | { by: "loss"; value: number };
export type TradeIntent =
  | { kind: "open"; symbol: string; side: "long" | "short"; leverage: number | null; margin: number | null; stop: Stop | null }
  | { kind: "stop"; symbol: string; stop: Stop }
  | { kind: "close"; symbol: string };

// Company names people actually type -> Lighter symbol. Anything else must be typed as a ticker.
const NAMES: Record<string, string> = {
  nvidia: "NVDA", apple: "AAPL", tesla: "TSLA", microsoft: "MSFT", google: "GOOGL", alphabet: "GOOGL", amazon: "AMZN", meta: "META", facebook: "META",
  netflix: "NFLX", palantir: "PLTR", coinbase: "COIN", microstrategy: "MSTR", gamestop: "GME", micron: "MU", intel: "INTC", circle: "CRCL",
  sandisk: "SNDK", oracle: "ORCL", dell: "DELL", spacex: "SPCX", anthropic: "ANTHROPIC", openai: "OPENAI", robinhood: "HOOD", gold: "XAU", silver: "XAG", reddit: "RDDT", broadcom: "AVGO",
};
const NUM = "(\\d+(?:\\.\\d+)?)";
const STOP_WORDS = "(?:stop[- ]?loss|stop|sl)";
const DIR = "(drops|falls|goes down|is down|down|rises|goes up|is up|up)";
// Each entry pulls one stop out of the sentence. `by` says what the number means. A rule with a direction
// ("if it drops 5%") only counts as a stop when that direction LOSES money on the trade; see parseTrade.
const STOP_RULES: { re: RegExp; by: Stop["by"]; dir?: boolean }[] = [
  { re: new RegExp(`(?:with |and |set )?(?:a |an |my )?${NUM}\\s?% ${STOP_WORDS}\\b`), by: "pct" },
  { re: new RegExp(`(?:with |and |set )?(?:a |an |my )?${STOP_WORDS}(?: at| of| is)?\\s+-?${NUM}\\s?%`), by: "pct" },
  { re: new RegExp(`(?:and |then )?(?:get me out|close it|close|exit|stop me out|stop|cut it|sell) (?:if|when|once) (?:it |it's |its |price |the price )?${DIR}(?: by)?\\s+${NUM}\\s?%`), by: "pct", dir: true },
  { re: new RegExp(`(?:and |then )?(?:get me out|close it|close|exit|stop me out|stop|cut it) (?:if|when|once) (?:i'm |im |i am |i )?(?:down|lose|losing|loss is)(?: by)?\\s+\\$\\s?${NUM}(?!\\s?%)`), by: "loss" },
  { re: new RegExp(`(?:with |and )?(?:a |my )?(?:max(?:imum)? loss|max risk|risk(?:ing)?|lose at most|lose max|don't lose more than|dont lose more than)(?: of| is| only)?\\s+\\$\\s?${NUM}(?!\\s?%)`), by: "loss" },
  { re: new RegExp(`(?:with |and |set )?(?:a |an |my )?${STOP_WORDS}(?: at| to| is| price)?(?: at)?\\s+\\$?\\s?${NUM}(?!\\s?%)`), by: "price" },
  { re: new RegExp(`(?:and |then )?(?:get me out|close it|exit|stop me out|cut it) at\\s+\\$?\\s?${NUM}(?!\\s?%)`), by: "price" },
];
const FILLER = /\b(please|pls|can|could|you|go|going|open|opening|enter|take|start|put|a|an|the|me|my|on|with|using|at|for|of|in|to|and|then|margin|leverage|lev|leveraged|position|trade|usdg|usd|dollars?|bucks|stock|shares?|set|now|right|just|long|short|it|by)\b/g;
const toSymbol = (w: string) => NAMES[w] ?? (/^[a-z][a-z0-9]{0,4}$/.test(w) ? w.toUpperCase() : null);

/** Takes the stop out of the sentence. "bad" means there was more than one, or one we couldn't read. */
function takeStop(t: string): { rest: string; stop: Stop | null; dir: "down" | "up" | null } | "bad" {
  let rest = t;
  let stop: Stop | null = null;
  let dir: "down" | "up" | null = null;
  for (const r of STOP_RULES) {
    const m = rest.match(r.re);
    if (!m) continue;
    if (stop) return "bad";
    const value = Number(r.dir ? m[2] : m[1]);
    if (r.dir) dir = /up|rises/.test(m[1]) ? "up" : "down";
    if (!(value > 0)) return "bad";
    stop = { by: r.by, value };
    rest = rest.replace(r.re, " , ");
  }
  // Any leftover talk of a stop or a loss means we missed something the user asked for. Never drop it silently.
  if (/\b(stop|stops|stoploss|sl|loss|lose|losing|risk|risking|out|exit|unless|until|when|if|once|take profit|tp|profit|target|trailing|half|between)\b|%/.test(rest)) return "bad";
  return { rest, stop, dir };
}

/**
 * known: every symbol listed on Lighter, once loaded. Then "short and sweet" or "close now" can never become a
 * trade card. Until it's loaded, a bare name only counts if it was typed like a ticker (AMD) or is a known company.
 */
export function parseTrade(text: string, known?: ReadonlySet<string> | null): TradeIntent | null {
  const it = readTrade(text);
  if (!it) return null;
  if (known?.size) return known.has(it.symbol) ? it : null;
  const typed = new RegExp(`\\b${it.symbol}\\b`).test(text) || Object.entries(NAMES).some(([n, s]) => s === it.symbol && new RegExp(`\\b${n}\\b`, "i").test(text));
  return typed || (it.kind === "open" && it.leverage !== null && it.margin !== null) ? it : null;
}

function readTrade(text: string): TradeIntent | null {
  const raw = text.toLowerCase().replace(/[’‘]/g, "'").replace(/(\d),(\d{3})\b/g, "$1$2").replace(/\s+/g, " ").trim();
  if (raw.length > 160 || raw.endsWith("?")) return null;
  if (/\b(should|would|what|why|how|which|who|idea|ideas|explain|think|best|worth it|safe|don't (?:long|short|open|buy)|dont (?:long|short|open|buy)|not|never|or|instead|vs|versus|both|all|everything|hedge|basket|limit|tomorrow|later|every|day|week|hour|minutes?)\b/.test(raw.replace(/don't lose more than|dont lose more than/g, ""))) return null;
  if (/\d\s?(k|m|bn|million|thousand)\b/.test(raw)) return null; // "$2k": never guess

  // "close my AMD", "close the TSLA short"
  const c = raw.match(/^(?:please |can you |could you )?close (?:out )?(?:my |the )?([a-z0-9]+)(?: (?:long|short|trade|position|leverage trade|perp))*[.!]?$/);
  if (c) {
    const s = toSymbol(c[1]);
    return s && !/^(it|trade|position|this|that|them|long|short|chat|out|my|the|now|call|up|down|all)$/.test(c[1]) ? { kind: "close", symbol: s } : null;
  }

  const isOpen = /^(?:please |pls |can you |could you |let's |lets )*(?:go |open |enter |take |start |put )?(?:me )?(?:on )?(?:a |an )?(?:\$\s?\d+(?:\.\d+)? )?(?:\d+(?:\.\d+)?\s?x )?(?:leveraged )?(?:\$\s?\d+(?:\.\d+)? )?(?:long|short)\b/.test(raw);
  const isStop = !isOpen && /^(?:please |can you |could you )*(?:set |put |add |place )?(?:a |an |my )?(?:\d+(?:\.\d+)?\s?% )?(?:stop[- ]?loss|stop|sl)\b/.test(raw);
  if (!isOpen && !isStop) return null;

  const taken = takeStop(` ${raw.replace(/[!;]/g, " ").replace(/\.(?=\s|$)/g, " ")} `.replace(/\s+/g, " "));
  let rest: string, stop: Stop | null, dir: "down" | "up" | null;
  if (taken === "bad") {
    if (!isStop) return null;
    // "set a stop on my AMD at 480": the symbol sits between the word and the number
    const m = raw.match(new RegExp(`^(?:please |can you |could you )*(?:set |put |add |place )?(?:a |an |my )?${STOP_WORDS} (?:on|for) (?:my |the )?([a-z0-9]+)(?: (?:long|short|trade|position))?(?: at| of)?\\s+(-?)(\\$?)\\s?${NUM}\\s?(%?)[.!]?$`));
    const s = m && toSymbol(m[1]);
    if (!m || !s || (m[3] && m[5]) || !(Number(m[4]) > 0) || (m[2] && !m[5])) return null;
    return { kind: "stop", symbol: s, stop: { by: m[5] ? "pct" : "price", value: Number(m[4]) } };
  }
  ({ rest, stop, dir } = taken);
  if (/\b(of|on) (my |the )?margin\b/.test(rest) || /%\s+(my |the )?margin\b/.test(raw)) return null; // "10% of margin" is a different sum

  if (isStop) {
    const words = rest.replace(FILLER, " ").replace(/[,$]/g, " ").trim().split(/\s+/).filter(Boolean);
    const s = words.length === 1 ? toSymbol(words[0]) : null;
    return s && stop && !dir && !/\d/.test(words[0]) ? { kind: "stop", symbol: s, stop } : null;
  }

  // "$500 worth", "size 2": the user means the whole position, not the margin. Let the agents ask.
  if (/\b(worth|size|sized|notional|exposure|control|total|buying power|shares?)\b/.test(rest)) return null;
  const sides = rest.match(/\b(long|short)\b/g) ?? [];
  if (sides.length !== 1) return null;
  // "get me out if it's up 20%" on a long is taking profit, not a stop. Never turn it into one.
  if (dir && dir !== (sides[0] === "long" ? "down" : "up")) return null;
  // The money has to read as what they put in. "at $480" is a price, "a $500 long" or "$500 position" is a size.
  if (/\b(at|to|for|around|near|under|over|above|below|from|now|hits?|reaches)\s+(the |about |around )?\$?\s?\d+(\.\d+)?(?!\s?x\b)(?!\d|\.\d)/.test(rest)) return null;
  if (/(\$\s?\d+(\.\d+)?|\d\s?(usdg|usd|dollars?|bucks))\s+(\d+x\s+)?(position|trade|long|short|leveraged)\b/.test(rest)) return null;
  const levs = [...rest.matchAll(/(?:^|\s)(\d+(?:\.\d+)?)\s?x(?=[\s,]|$)/g)];
  if (levs.length > 1) return null;
  const leverage = levs.length ? Number(levs[0][1]) : null;
  if (leverage !== null && (!Number.isInteger(leverage) || leverage < 1)) return null;
  rest = rest.replace(/(^|\s)\d+(?:\.\d+)?\s?x(?=[\s,]|$)/g, " ");
  const amts = [...rest.matchAll(/\$\s?(\d+(?:\.\d+)?)|(?:^|\s)(\d+(?:\.\d+)?)\s?(?:usdg|usd|dollars?|bucks)\b/g)];
  if (amts.length > 1) return null;
  if (amts.length) {
    // The amount must be introduced as money going in ("with $50") or sit right next to the leverage ("3x $50").
    const intro = /\b(with|using|put in|putting in)\s+(just |only |my |about )?(\$\s?\d|\d+(\.\d+)?\s?(usdg|usd|dollars?|bucks))/.test(rest);
    const beside = /\b\d+\s?x\s*,?\s*(\$\s?\d|\d+(\.\d+)?\s?(usdg|usd|dollars?|bucks))|(\$\s?\d+(\.\d+)?|\d\s?(usdg|usd|dollars?|bucks))\s*,?\s*(at )?\d+\s?x\b/.test(taken.rest);
    if ((!intro && !beside) || /\bposition\b/.test(rest)) return null;
    // "AMD 3x $480 stop 470": that $480 is probably a price
    const a = Number(amts[0][1] ?? amts[0][2]);
    if (!intro && stop?.by === "price" && a > stop.value / 2 && a < stop.value * 2) return null;
  }
  const margin = amts.length ? Number(amts[0][1] ?? amts[0][2]) : null;
  if (margin !== null && !(margin > 0 && margin <= 1_000_000)) return null;
  rest = rest.replace(/\$\s?\d+(?:\.\d+)?|(^|\s)\d+(?:\.\d+)?\s?(?:usdg|usd|dollars?|bucks)\b/g, " ");
  // What's left must be exactly one name. A leftover number or a second word means we didn't understand.
  const words = rest.replace(FILLER, " ").replace(/,/g, " ").trim().split(/\s+/).filter(Boolean);
  if (words.length !== 1 || /^\d/.test(words[0]) || /^\$/.test(words[0])) return null;
  const symbol = toSymbol(words[0]);
  return symbol ? { kind: "open", symbol, side: sides[0] as "long" | "short", leverage, margin, stop } : null;
}

/* ------------------------------------------------------------------ stop maths */

/**
 * The trigger price for a stop, or the reason it can't work.
 * liq is the liquidation price (0 = unknown): a stop beyond it would never be reached.
 */
export function stopPrice(o: { stop: Stop; side: "long" | "short"; entry: number; mark: number; size: number; liq: number; decimals: number }): { price: number; loss: number } | { error: string } {
  const { stop, side, entry, mark, size, liq, decimals } = o;
  if (!(entry > 0) || !(mark > 0) || !(size > 0)) return { error: "No live price right now. Try again in a moment." };
  const dir = side === "long" ? -1 : 1;
  const rawP = stop.by === "price" ? stop.value : stop.by === "pct" ? entry * (1 + (dir * stop.value) / 100) : entry + (dir * stop.value) / size;
  // Round towards the entry, so rounding never makes the loss bigger than asked.
  const f = 10 ** decimals;
  const price = (side === "long" ? Math.ceil(rawP * f - 1e-6) : Math.floor(rawP * f + 1e-6)) / f;
  const fmt = (n: number) => `$${n.toLocaleString("en-US", { maximumFractionDigits: decimals })}`;
  if (!Number.isFinite(price) || price <= 0) return { error: "That stop is further away than the price can go. Pick a closer one." };
  if (side === "long" ? price >= mark : price <= mark)
    return { error: stop.by === "price" ? `On a ${side}, the stop has to be ${side === "long" ? "below" : "above"} the price now (${fmt(mark)}).` : `The price (${fmt(mark)}) is already past that stop.` };
  if (Math.abs(price - mark) / mark < 0.002) return { error: "That stop is too close. It would trigger straight away." };
  if (liq > 0 && (side === "long" ? price <= liq : price >= liq))
    return { error: `You'd be liquidated at about ${fmt(liq)} before that stop. Use less leverage or a closer stop.` };
  return { price, loss: Math.max(0, (side === "long" ? entry - price : price - entry) * size) };
}

export const describeStop = (s: Stop) => (s.by === "price" ? `$${s.value.toLocaleString("en-US")}` : s.by === "pct" ? `${s.value}% against you` : `$${s.value.toLocaleString("en-US")} loss`);
/** "5%", "480", "$10 loss" from a link. Null when missing or malformed. */
export function readStop(v: string | null): Stop | null {
  const m = (v ?? "").trim().match(/^(\d+(?:\.\d+)?)(%?)$/);
  if (!m || !(Number(m[1]) > 0)) return null;
  return { by: m[2] ? "pct" : "price", value: Number(m[1]) };
}
