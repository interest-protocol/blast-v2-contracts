## Blast OTC

Trade a fixed quantity of one coin for SUI or native USDC. A maker escrows the
offered coin. Any buyer can fill an open offer. A restricted offer accepts
only its named transaction sender. All on-chain terms are public.

### Objects and authority

The shared `blast_fun_otc::Policy` holds the active generation and fee for new
offers. A Blast admin signs in through `blast_acl::sign_in` with the shared
ACL and an owned AdminCap granted `blast_domain::FeeAdmin`. Pass that witness
to `blast_fun_otc::set_fee_bps` with the mutable policy. The role can set
0 through 100 basis points. It cannot change existing prices, collect escrow
or redirect fees. The Blast multisig receives fees and controls upgrades.

### Create an offer

1. Anyone can split an owned coin to the exact size to sell. Read the current
   policy and show both parties the asset types, gross price, fee, seller net,
   minimum fill, buyer restriction and deadline. Wait for both confirmations
   when arranging a negotiated trade.
2. Call `blast_fun_otc::new` with offered and payment types, read-only policy,
   offered coin, total gross payment, optional buyer, minimum in offered units,
   expiry in Unix milliseconds, approved fee in basis points and Clock at
   `0x6`. The minimum must cost at least two atomic payment units. The sender
   becomes the maker. The call emits `blast_fun_otc::OfferCreated`.
3. Pass the returned key-only offer to `blast_fun_otc::share` in the same PTB.
   Read the shared object ID from effects. A larger minimum reduces small fills.
   Set it to the full size for one buyer taking everything.

### Buy and settle

1. Check the exact offer ID and types, available balance, buyer, price and
   expiry. Split a payment coin capped at the approved spend.
2. Anyone eligible can call `blast_fun_otc::take` with the mutable offer,
   read-only policy, quantity, mutable payment and Clock. A nonzero remainder
   must meet the minimum. The contract pays the seller and Blast immediately
   and emits `blast_fun_otc::OfferTaken`.
3. Transfer or use the purchased coin. Return or merge any payment coin
   created in this PTB, even when its balance is zero.

### Recover escrow

Only the maker can call `blast_fun_otc::cancel` on the offer by value. It
deletes the object and emits `blast_fun_otc::OfferCanceled`. Transfer, merge
or otherwise consume the refund coin. Cancellation works before and after
expiry and after a generation change.

### Economics and replay

Work in atomic units. Gross payment is the ceiling of fill size times total
price divided by original size. Every fill rounds independently in the
seller's favor. For each offer, cumulative fees equal the floor of cumulative
gross payments times the locked basis points divided by 10,000. The fractional
remainder carries to the next fill. The seller keeps any final fraction.
A 9,000 SUI fill at the initial 50 basis points pays 8,955 SUI to the seller
and 45 SUI to Blast. Network gas is separate.

Read the offer balance for remaining size. Replay events by offer ID in chain
order. Creation records the terms and its transaction sender is the maker.
Subtract each fill quantity from escrow and each fee from gross to calculate
seller proceeds. The fill sender is the buyer. Cancellation records the refund.
Track `blast_fun_otc::FeeChanged` for policy changes.

### Common questions

- **Can I negotiate privately?** Negotiate off chain. Creating an offer makes its terms public.
- **Who can take it?** Omit the buyer for open execution. Specify the paying wallet to restrict it.
- **What can I sell?** The offered type must differ from the payment type. Verify its issuer and transfer restrictions.
- **Which USDC?** Only the exact native Sui USDC type is accepted. A ticker match is insufficient.
- **Can the price move?** The ratio is fixed. A discount must be converted to exact amounts before creation.
- **Why did the fee change abort creation?** The approved and current rates differ. Refresh terms and request approval again.
- **Can I split a purchase?** Each fill must meet the minimum. Buy the full balance if a smaller fill would leave dust.
- **When does the offer expire?** Creation and fills require Clock time strictly below the deadline. Expiry leaves the refund for the maker to claim.
- **What if execution fails?** Check the deadline, remaining balance, payment budget and any issuer restrictions. A failed fill transfers neither side of the swap.
- **Can I always recover the coin?** The maker retains cancellation rights. An issuer pause or deny list can prevent transfers and delay recovery.
