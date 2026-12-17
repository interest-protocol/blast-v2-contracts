## Blast OTC

Trade at a fixed price in an approved quote coin. A maker escrows the
offered coin. Any buyer can fill an open offer. A restricted offer accepts
only its named transaction sender. All on-chain terms are public.

### Objects and authority

The shared `blast_fun_otc::Policy` holds the generation, fee for new offers
and allowed quote types. SUI and native USDC start enabled. Decode
`allowed_quotes` as a `VecSet<TypeName>` with original package IDs. The set
holds up to 64 names of at most 512 bytes each.

Blast admins call `blast_acl::sign_in` with the shared ACL and their owned
`blast_acl::AdminCap`. Each action borrows the corresponding role witness.

- `blast_domain::ListingAdmin` calls `blast_fun_otc::set_quote_allowed` with the
  quote type, mutable policy and desired eligibility. Removing a quote blocks
  creation and fills immediately. Restoring it lets unexpired offers resume.
- `blast_domain::FeeAdmin` calls `blast_fun_otc::set_fee_bps` with the mutable
  policy and a rate from 0 through 100 basis points. Open offers keep their rate.
- Every fill reads the shared `blast_treasury::Treasury`. Its destination
  applies across Blast products. The Blast multisig controls OTC upgrades.
  A `blast_domain::TreasuryAdmin` can call `blast_treasury::schedule_destination`
  with the mutable treasury, new address, next delay and Clock. A
  `blast_domain::CancelAdmin` can call `blast_treasury::cancel_destination`
  on the mutable treasury. Once the current delay elapses, anyone can call
  `blast_treasury::apply_destination` with that treasury and Clock. Only then
  do fees on new and outstanding offers go to the new address.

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
   expiry. Recheck quote eligibility. Split a payment coin capped at the approved spend.
2. Anyone eligible can call `blast_fun_otc::take` with the mutable offer,
   read-only policy, read-only Blast treasury, quantity, mutable payment and
   Clock. A nonzero remainder must meet the minimum. The contract pays the seller and Blast immediately
   and emits `blast_fun_otc::OfferTaken`.
3. Transfer or use the purchased coin. Return or merge any payment coin
   created in this PTB, even when its balance is zero.

### Recover escrow

Only the maker can call `blast_fun_otc::cancel` on the offer by value. It
deletes the object and emits `blast_fun_otc::OfferCanceled`. Transfer, merge
or otherwise consume the refund coin. Cancellation works before and after
expiry, after quote removal and after a generation change.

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
Track `blast_fun_otc::FeeChanged` and `blast_fun_otc::QuoteAllowed` for policy
changes. Check transaction effects for the fee recipient.

### Common questions

- **Can I negotiate privately?** Negotiate off chain. Creating an offer makes its terms public.
- **Who can take it?** Omit the buyer for open execution. Specify the paying wallet to restrict it.
- **What can I sell?** The offered type must differ from the payment type. Verify its issuer and transfer restrictions.
- **Which USDC?** Native Sui USDC starts enabled. Check the exact type in the current policy. A ticker match is insufficient.
- **Can the price move?** The ratio is fixed. A discount must be converted to exact amounts before creation.
- **Why did the fee change abort creation?** The approved and current rates differ. Refresh terms and request approval again.
- **Can I split a purchase?** Each fill must meet the minimum. Buy the full balance if a smaller fill would leave dust.
- **When does the offer expire?** Creation and fills require Clock time strictly below the deadline. Expiry leaves the refund for the maker to claim.
- **What if execution fails?** Check quote eligibility, the deadline, remaining balance, payment budget and any issuer restrictions. A failed fill transfers neither side of the swap.
- **Can I always recover the coin?** The maker retains cancellation rights. An issuer pause or deny list can prevent transfers and delay recovery.
