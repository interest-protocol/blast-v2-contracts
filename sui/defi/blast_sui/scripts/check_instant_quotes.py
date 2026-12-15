"""Compare the Move quote with an exact four-owner ledger in a temporary package."""

from fractions import Fraction
from math import ceil, floor
from pathlib import Path
from random import Random
from shutil import copy2, copytree
from subprocess import run
from tempfile import TemporaryDirectory

PACKAGE = Path(__file__).resolve().parents[1]
SUI = 10**9


def vectors():
    # The first account is locked seed. The other three can deposit repeatedly.
    rng = Random(299)
    balances = [10 * SUI, 8 * SUI, 0, 0]
    assets = sum(balances)
    edges = [(8 * SUI + 1, 30), (SUI, 1), (SUI + 1, 100)]
    for i in range(240):
        if i < len(edges):
            deposit, bps = edges[i]
        else:
            deposit, bps = rng.randint(SUI, 500 * SUI), rng.randint(1, 100)
        # Model only rewards already posted at the instant of the quote.
        assets += rng.randint(0, SUI // 10) if i % 3 else 0
        supply = sum(balances)
        exact_fee = Fraction(deposit * bps, 10_000)
        fee = ceil(exact_fee)
        price = Fraction(assets + fee, supply)
        entitlement = Fraction(deposit - fee) / price
        issued = floor(entitlement)
        closing_price = Fraction(assets + deposit, supply + issued)
        assert 0 <= fee - exact_fee < 1 and 0 <= entitlement - issued < 1
        assert all(n * closing_price >= n * price for n in balances)
        assert issued * closing_price <= deposit - fee
        yield deposit, assets, supply, bps, fee, issued
        balances[i % 3 + 1] += issued
        assets += deposit
        assert sum(n * closing_price for n in balances) == assets


def move_tests():
    yield '#[test_only]\nmodule blast_sui::instant_vectors;'
    for i, (deposit, assets, supply, bps, fee, issued) in enumerate(vectors()):
        if i % 20 == 0:
            yield f'#[test]\nfun instant_vector_{i}() {{'
        yield f'    let (f, m) = blast_sui::math::instant_mint_quote({deposit}, {assets}, {supply}, {bps});'
        yield f'    assert!(f == {fee} && m == {issued}, {i});'
        if i % 20 == 19:
            yield '}'


def main():
    with TemporaryDirectory() as directory:
        root = Path(directory)
        vault = root / 'defi/blast_sui'
        for target in (vault, root / 'governance/admin'):
            source = PACKAGE.parents[1] / target.relative_to(root)
            copytree(source / 'sources', target / 'sources')
            for name in ('Move.toml', 'Move.lock'):
                copy2(source / name, target / name)
        (vault / 'tests').mkdir()
        (vault / 'tests/instant_vectors.move').write_text('\n'.join(move_tests()) + '\n')
        run(['sui', 'move', 'test', '--path', str(vault), '--build-env', 'mainnet', 'instant_vector'], check=True)


if __name__ == '__main__':
    main()
