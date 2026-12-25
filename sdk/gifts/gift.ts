// Gift calldata: an ERC-20 transfer with a marker and a note after the arguments. See README.md.
export const GIFT_MARKER = "STAXGIFT";
export const NOTE_MAX = 140;
const SELECTOR = "a9059cbb"; // transfer(address,uint256)

const toHex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const fromHex = (h: string) => Uint8Array.from(h.match(/../g) ?? [], (x) => parseInt(x, 16));

// Invisible and direction-changing characters are dropped, so a note can't disguise what it says.
const HIDDEN = /[\u0000-\u001F\u007F-\u009F\u00AD\u061C\u115F\u1160\u200B\u200C\u200E\u200F\u2028-\u202E\u2060-\u206F\u3164\uFEFF\uFFF9-\uFFFB]/g;
export const cleanNote = (s: string): string =>
  Array.from(s.normalize("NFKC").replace(/\s+/g, " ").replace(HIDDEN, "").trim()).slice(0, NOTE_MAX).join("");

export function encodeGift(to: string, amount: bigint, note: string): `0x${string}` {
  if (!/^0x[0-9a-fA-F]{40}$/.test(to)) throw new Error("to must be a 20-byte address");
  if (amount <= 0n || amount >= 1n << 256n) throw new Error("amount out of range");
  const tail = toHex(new TextEncoder().encode(GIFT_MARKER + cleanNote(note)));
  return `0x${SELECTOR}${to.slice(2).toLowerCase().padStart(64, "0")}${amount.toString(16).padStart(64, "0")}${tail}`;
}

/** Null for anything that isn't a gift, including an ordinary transfer. */
export function decodeGift(input: string): { to: `0x${string}`; amount: bigint; note: string } | null {
  if (!/^0x([0-9a-fA-F]{2})+$/.test(input)) return null;
  const h = input.slice(2).toLowerCase();
  if (!h.startsWith(SELECTOR) || h.length < 136 + GIFT_MARKER.length * 2 || h.length > 136 + 2 * (GIFT_MARKER.length + NOTE_MAX * 16)) return null;
  if (!/^0{24}/.test(h.slice(8, 72))) return null;
  const tail = new TextDecoder().decode(fromHex(h.slice(136)));
  if (!tail.startsWith(GIFT_MARKER)) return null;
  return { to: `0x${h.slice(32, 72)}`, amount: BigInt(`0x${h.slice(72, 136)}`), note: cleanNote(tail.slice(GIFT_MARKER.length)) };
}
