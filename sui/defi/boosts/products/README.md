# Blast Boost products

`blast_boosts_products` is the Blast-owned home of every Series1 Boost
product tag. It holds no state and no authority. Its one module declares the
package one-time witness and one empty struct with no abilities per product named
`<TICKER>_<SIDE>_<LEVERAGE>`, so a holder's coin reads as
`…::blast_boost::BlastBoost<…::blast_boosts_products::NVDA_BULL_2X>` on
every explorer and wallet. `BULL` tracks the perp long, `BEAR` the inverse.

A bull and a bear 2X tag are declared for every Aftermath perpetual market
live on 2026-09-18. A declared tag is not a live product: issuing its currency
requires the Series1 issuer role in the adapter that custodies it. The chain does
not tie a tag to a market, side or leverage: the issuer chooses all three. The
[publication steps](../../../../deployments/README.md#boosts-publication) make
Blast publish them for each tag before it issues the currency.

The package is immutable from its first transaction. Whoever could upgrade it
could add public code under the name that every Boost coin shows, and an
additive-only policy does not prevent that. Publish it only with
`bash scripts/publish_immutable.sh --preview`, then `--execute`, from a clean
checkout; never with `sui client publish`. Check the tag list first: a tag for a
new market or leverage needs a new products package, which existing Boosts do
not depend on. The deployer then holds one `Publisher`, which can do nothing for
these types; burn it with `0x2::package::burn_publisher`. Record the
publication with its `sourceDigest` as the
[deployment rules](../../../../deployments/README.md#boosts-publication) require.

`bash scripts/verify.sh` runs the local gates. See
[ADR 0085](../../../../docs/decisions/0085-explorer-visible-type-naming.md) for
the naming rule and the adapter README for issuance.
