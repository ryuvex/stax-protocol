import test from "node:test";
import assert from "node:assert/strict";
import { parseTrade, stopPrice, type Stop } from "./order.ts";

const pct = (value: number): Stop => ({ by: "pct", value });
const price = (value: number): Stop => ({ by: "price", value });
const loss = (value: number): Stop => ({ by: "loss", value });
const open = (symbol: string, side: string, leverage: number | null, margin: number | null, stop: Stop | null = null) => ({ kind: "open", symbol, side, leverage, margin, stop });

const READS: [string, unknown][] = [
  ["long AMD 3x with $50, get me out if I'm down $10", open("AMD","long",3,50,loss(10))],
  ["Long amd 3x with $50, stop at 5%", open("AMD","long",3,50,pct(5))],
  ["short tesla 2x $20 stop 5%", open("TSLA","short",2,20,pct(5))],
  ["go long nvidia with $100 at 5x, stop loss at 170", open("NVDA","long",5,100,price(170))],
  ["open a 3x long on AMD with $50", open("AMD","long",3,50)],
  ["long AMD 50 usdg 4x sl 480.5", open("AMD","long",4,50,price(480.5))],
  ["long AMD 3x $1,000 with a 4% stop", open("AMD","long",3,1000,pct(4))],
  ["short PLTR 2x with $25, max loss $5", open("PLTR","short",2,25,loss(5))],
  ["long AMD 3x with $50, exit if it drops 4%", open("AMD","long",3,50,pct(4))],
  ["long AMD 3x with $50 and close it if it falls 4%", open("AMD","long",3,50,pct(4))],
  ["long AMD", open("AMD","long",null,null)],
  ["long AMD with $50", open("AMD","long",null,50)],
  ["please short GOOGL 3x with 40 dollars", open("GOOGL","short",3,40)],
  ["long AMD 3x with $50 get me out at 480", open("AMD","long",3,50,price(480))],
  ["short AMD 3x with $50 get me out if it rises 5%", open("AMD","short",3,50,pct(5))],
  ["long gold 2x with $20", open("XAU","long",2,20)],
  ["long AMD with $50 margin 3x stop 5%", open("AMD","long",3,50,pct(5))],
  ["long AMD at 5x with $50", open("AMD","long",5,50)],
  ["close my AMD", {kind:"close",symbol:"AMD"}],
  ["Close the tesla short", {kind:"close",symbol:"TSLA"}],
  ["close AMD.", {kind:"close",symbol:"AMD"}],
  ["set a stop on my AMD at 480", {kind:"stop",symbol:"AMD",stop:price(480)}],
  ["set a stop on AMD at 5%", {kind:"stop",symbol:"AMD",stop:pct(5)}],
  ["put a 5% stop on my nvidia", {kind:"stop",symbol:"NVDA",stop:pct(5)}],
  ["stop loss on AMD at $480", {kind:"stop",symbol:"AMD",stop:price(480)}],
];

// Anything unclear must be refused, never guessed.
const REFUSES = [
  "long $500 AMD position 3x",
  "long AMD position $150 3x",
  "long AMD $480 stop 470",
  "long AMD now $480",
  "long AMD at the $480",
  "long AMD 3x $480 stop 470",
  "long AMD 3x with $50 stop loss 10% margin",
  "long AMD 3x with $50 and a stop loss of 10% of my margin",
  "CLOSE NOW",
  "open a $50 3x long on AMD",
  "open a $500 long on AMD 3x",
  "long AMD 3x with $50, close if I'm up 20%",
  "long AMD 3x with $50 close if it's up 20%",
  "short AMD 3x with $50 get me out if it drops 5%",
  "long AMD 3x with $50, exit if it moves 5%",
  "long AMD 3x with $50 get me out if I'm down 10%",
  "long AMD 3x at $480",
  "long AMD to $600",
  "long AMD 3x with a $500 position",
  "long AMD 3x for $480",
  "long AMD 3x around $480 with $50",
  "long AMD 3x with $50 stop loss 10% of margin",
  "long AMD at 480 usd 3x",
  "close now",
  "close call",
  "short strategy",
  "long term",
  "short and sweet",
  "long AMD 3x with $50 position",
  "should i long AMD",
  "long AMD?",
  "what if i long AMD 3x with $50",
  "long AMD 3x with $50 or NVDA",
  "long AMD and NVDA 3x $50",
  "long AMD 3x 5x $50",
  "long AMD 3x with $50 and $20",
  "long $500 worth of AMD 3x",
  "long AMD 3x with $2k",
  "long AMD 2.5x $50",
  "don't long AMD 3x $50",
  "long AMD 3x with $50 take profit 10%",
  "long AMD 3x with $50, stop at 5%, stop at 480",
  "long AMD 3x with $50 trailing stop 5%",
  "long AMD 3x with 50",
  "long AMD 3x $50 if it hits 480",
  "close it",
  "close everything",
  "close my trades and buy mag 7",
  "buy $50 of mag 7",
  "long term basket idea",
  "long the market",
  "give me a long idea",
  "short explanation of leverage",
  "long story short, build me a basket",
  "long AMD 3x with $50, sell half at 5%",
  "close half my AMD",
  "long AMD 0x $50",
  "set a stop on my AMD",
  "long AMD 3x with $50 with no stop",
  "long AMD 3x with $50 without a stop loss",
  "long AMD 3x with -$50",
  "long AMD 3x $50 stop at -480",
  "roast my bags",
  "long AMD 3x $50 stop $10 loss",
  "long AMD 3x with $50 tomorrow",
  "long AMD 3x with $50, get me out if it hits $480",
];

for (const [text, want] of READS) test(`reads: ${text}`, () => assert.deepEqual(parseTrade(text), want));
for (const text of REFUSES) test(`refuses: ${text}`, () => assert.equal(parseTrade(text), null));

test("only listed symbols when a list is given", () => {
  const listed = new Set(["AMD", "NVDA"]);
  assert.equal(parseTrade("long NOW 3x with $5", listed), null);
  assert.ok(parseTrade("long amd", listed));
});

const at = (o: Partial<Parameters<typeof stopPrice>[0]> & { stop: Stop }) => stopPrice({ side: "long", entry: 100, mark: 100, size: 1.5, liq: 70, decimals: 2, ...o });
test("rounding never makes the loss bigger than asked", () => {
  for (const side of ["long", "short"] as const) {
    const r = at({ side, liq: side === "long" ? 70 : 130, stop: loss(10) });
    assert.ok("loss" in r && r.loss <= 10 && r.loss > 9.9);
  }
});
test("a stop on the wrong side is refused", () => {
  assert.ok("error" in at({ stop: price(101) }));
  assert.ok("error" in at({ side: "short", liq: 130, stop: price(99) }));
});
test("a stop past the liquidation price is refused", () => assert.ok("error" in at({ stop: price(60) })));
test("a price already past the stop is refused", () => assert.ok("error" in at({ stop: pct(5), mark: 94 })));
