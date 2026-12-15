# Blast OTC

Settle fixed-price sales for SUI or native USDC. Negotiate off chain and
escrow only the amount the seller approved. Restrict execution to a wallet
for a negotiated trade. The settlement and escrow are public.

The seller pays 0.5% at launch. Each offer locks the rate its maker approved.
A 9,000 SUI purchase pays the seller 8,955 SUI and the Blast multisig 45 SUI.
Creation and cancellation have no protocol fee. Network gas applies.

See the [integration guide](../../../docs/llms/otc.md) for transaction steps,
partial fills, rounding, expiry and recovery. The [generated reference](../../../llms/otc.txt)
reports publication status. Use only a verified mainnet binding and its shared
policy from the deployment record.
