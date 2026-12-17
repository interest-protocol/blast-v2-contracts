# Blast partners

`blast_partners` holds Blast's partner codes, shared by every Blast product. A
company holds one `PartnerCap` for all its deals; each deal is a `Partner` with
its own share of Blast's fee and its own recipient. A product pays a partner its
share when it settles Blast's fee, by calling `pay` (a coin) or `credit_partner`
(a `PayoutCredit`, for an asset whose issuer may deny the recipient). Both emit
`PartnerPaid`; the product records the settlement in its own event.

Blast registers a partner with its share and recipient in force, and nominates
the cap that will manage it. The holder Blast named confirms by presenting the
cap with `confirm_cap`; until then no cap manages the partner. Later changes of
share or cap wait a fixed seven days, which the module never changes: a share
from its proposal, a cap from its confirmation. Anyone may apply one once ready,
and Blast's partner administrator may cancel it. Payments read the applied share
and need no Clock, so a share change reprices every unsettled fee. The cap
holder's recipient changes apply at once.

The package is upgradeable, not immutable: the shared UpgradeCap manager holds
its compatible cap with a fixed 48-hour wait per request. It has no shared
version and no pause, so every published version of a function stays callable.
See [how payments can be halted](../../../docs/partner-codes.md#halting-payments)
and the [deployment record](../../../deployments/README.md).

Read [ADR 0095](../../../docs/decisions/0095-partner-codes.md) and the
[guide](../../../docs/partner-codes.md) before changing this package.
`scripts/verify.sh` runs the package gate.
