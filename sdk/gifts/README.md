# On-chain gifts

A Stax gift is a normal ERC-20 `transfer` of a basket token with a note added after the calldata. No contract, no
escrow, no approval and no database.

```
0xa9059cbb                      transfer(address,uint256)
<32 bytes>  recipient
<32 bytes>  amount
"STAXGIFT"  marker, 8 bytes of ASCII
<utf-8>     the note, up to 140 characters
```

ERC-20 tokens ignore bytes after their arguments, so the transfer behaves as usual. Because the note is part of the
sender's own transaction, nobody else can attach a note to someone's gift.

**Reading a gift safely.** `decodeGift` only reads the calldata, and anyone can write calldata. Before you show a gift:

1. The transaction succeeded and went straight to a basket token you know.
2. The token emitted `Transfer(from, to, amount)` with exactly the decoded values.
3. The note is treated as untrusted text. It is public, permanent and written by the sender.

A gift page should never ask the receiver to connect, sign or pay. The tokens are already in their wallet.

See it live: https://stax.finance/gift
