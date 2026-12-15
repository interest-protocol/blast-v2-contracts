# Blast OTC

Settle fixed-price sales in approved quote coins. SUI and native USDC start
enabled. Blast listing admins can add or remove types. Removing a quote
pauses fills while makers retain cancellation rights.

Negotiate off chain and escrow only the amount the seller approved.
Restrict execution to a wallet for a negotiated trade. The settlement and escrow are public.

The seller pays 0.5% at launch. Each offer locks the rate its maker approved.
A 9,000 SUI purchase pays the seller 8,955 SUI and the shared Blast treasury 45 SUI.
The treasury currently routes fees to the Blast multisig.
Creation and cancellation have no protocol fee. Network gas applies.

See the [integration guide](../../../docs/llms/otc.md) for transaction steps,
partial fills, rounding, expiry and recovery. The [generated reference](../../../llms/otc.txt)
reports publication status. Use only a verified mainnet binding and the shared
policy and Blast treasury from deployment records.
