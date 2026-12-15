# 0143 Community funding for cross-chain markets

- Status proposed
- Date 2026-12-15

## Context

A graduated coin can open a second market while the original LP remains in
custody. Different destinations need different quote tokens, budgets,
operators and Sui funding assets. A worker needs capital before it can buy
and bridge inventory.

## Decision

Use one independently deployed package. Publish from a secured admin
multisig. The key-only AdminCap changes future routes by Wormhole domain.
Keep upgrade authority unusable before accepting funds. Route administration
must remain available without package upgrades. Require the AdminCap again to
admit each coin at opening. Check its precision, supply, metadata, canonical
vault and peer support first. Route configuration alone cannot authorize an
incompatible coin. An opening retains its terms even at zero contributions.

Each original coin can expand once per domain. An opening binds the migrated
source vault, a single Sui payment type, quote token, liquidity budget,
service fee and three distinct recipients. Each amount uses the chosen
payment coin's smallest unit. Domain and destination token together identify
a settled market. Use universal 32-byte addresses across chain families.

At full funding a campaign-specific single-use worker capability pays the
liquidity budget to the worker. A separate single-use
verifier capability certifies the destination and releases the fee. The
worker must perform the swaps, NTT transfer and liquidity placement separately.
Neither role can redirect the other payment or change terms. The contract
has no refund, clawback or discretionary withdrawal.

## Alternatives and consequences

Reimbursement after launch requires a provider to front all costs. Paying the
worker first removes that requirement and exposes the entire liquidity budget
to worker compromise. There is no trading allocation. The operator must
advance deployment costs until settlement. The verifier can lie or withhold the fee. Separate addresses
cannot establish operational independence. A failed campaign, lost capability,
blocked asset or inaccessible signer can strand donations or the fee forever.

## Release evidence

Keep funding disabled pending independent custody review. Verify admin and
operator independence, immutable package custody, original coin and payment
type, issuer controls including deny and pause powers, decimals, recipients,
destination peer identities and quote token. Only configure routes after
testing real NTT delivery and return with a metadata edit, queue recovery,
worker reconciliation, and permanent position custody. Require independent
position evidence before fee payment. Apply ADR 0144 for Robinhood. Adding a
domain here does not supply a bridge adapter or authorize a deployment.
