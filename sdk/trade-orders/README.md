# Plain-English trade orders

Reads a leverage order typed in a chat and turns it into fields for a confirm card.

```ts
parseTrade("long AMD 3x with $50, get me out if I'm down $10");
// { kind: "open", symbol: "AMD", side: "long", leverage: 3, margin: 50, stop: { by: "loss", value: 10 } }
```

**No AI model touches the numbers.** Side, size, leverage and stop come from the user's own words through fixed rules.
If any part is unclear, `parseTrade` returns `null` and the app asks instead. A few things it refuses on purpose:

- "close if I'm up 20%" is taking profit, not a stop
- "a $500 long" could mean the size of the position, not what the user puts in
- "long AMD at $480" is a price, not an amount
- two instructions in one line, questions, and anything with "or"

`stopPrice` turns a stop (a price, a % or a dollar loss) into a trigger price. It rounds towards the entry, so rounding
never makes the loss bigger than asked, and it refuses a stop the trade would be liquidated before reaching.

Neither function sends anything. The user checks the card and approves it.
