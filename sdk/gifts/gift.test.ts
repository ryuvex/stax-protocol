import test from "node:test";
import assert from "node:assert/strict";
import { cleanNote, decodeGift, encodeGift, NOTE_MAX } from "./gift.ts";

const TO = "0x8ba1f109551bd432803012645ac136ddd64dba72";

test("round trip keeps recipient, amount and note", () => {
  const g = decodeGift(encodeGift(TO, 10n ** 18n, "Merry Christmas mate 🎄 日本"));
  assert.deepEqual(g, { to: TO, amount: 10n ** 18n, note: "Merry Christmas mate 🎄 日本" });
});
test("the first 68 bytes are a plain ERC-20 transfer", () => {
  assert.equal(encodeGift(TO, 1n, "hi").slice(0, 138), `0xa9059cbb${"0".repeat(24)}${TO.slice(2)}${"1".padStart(64, "0")}`);
});
test("an ordinary transfer is not a gift", () => assert.equal(decodeGift(encodeGift(TO, 1n, "hi").slice(0, 138)), null));
test("another function with the marker is not a gift", () => assert.equal(decodeGift(`0x095ea7b3${encodeGift(TO, 1n, "hi").slice(10)}`), null));
test("junk is not a gift", () => { for (const x of ["", "0x", "0x12", "hello", "0xzz"]) assert.equal(decodeGift(x), null); });
test("notes are cut to the limit by character, not byte", () => assert.equal(Array.from(cleanNote("🎄".repeat(300))).length, NOTE_MAX));
test("hidden and right-to-left characters are removed", () => assert.equal(cleanNote("a\u200Bb\u202Ec\u2066d"), "abcd"));
test("bad input throws", () => {
  assert.throws(() => encodeGift("0x12", 1n, ""));
  assert.throws(() => encodeGift(TO, 0n, ""));
});
