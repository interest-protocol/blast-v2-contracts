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
    edges = [(8 * SUI + 1, 5), (SUI, 1), (SUI + 1, 100)]
    for i in range(240):
        if i < len(edges):
            deposit, bps = edges[i]
        else:
            deposit, bps = rng.randint(SUI, 500 * SUI), rng.randint(1, 100)
        # Rewards already posted at the instant of the quote.
        assets += rng.randint(0, SUI // 10) if i % 3 else 0
        # The next posting, up to 1% of assets: funSUI backing can make it a large share.
        posting = rng.randint(0, assets // 100) if i % 4 else 0
        supply = sum(balances)
        exact_fee = Fraction(deposit * bps, 10_000)
        fee = ceil(exact_fee)
        net = deposit - fee
        exact_charge = Fraction(net * posting, assets + net + posting)
        charge = ceil(exact_charge)
        price = Fraction(assets + fee + charge, supply)
        entitlement = Fraction(net - charge) / price
        issued = floor(entitlement)
        closing_price = Fraction(assets + deposit, supply + issued)
        assert 0 <= fee - exact_fee < 1 and 0 <= charge - exact_charge < 1
        assert 0 <= entitlement - issued < 1
        assert all(n * closing_price >= n * price for n in balances)
        assert issued * closing_price <= net - charge

        # A posting up to the estimate leaves earlier shares at least what waiting gives them,
        # and the new shares never redeem for more than the deposit.
        for posted in (0, posting // 2, posting):
            posted_price = Fraction(assets + deposit + posted, supply + issued)
            assert supply * posted_price >= assets + posted
            assert issued * posted_price <= deposit
        yield deposit, assets, supply, bps, posting, fee, charge, issued
        balances[i % 3 + 1] += issued
        assets += deposit
        assert sum(n * closing_price for n in balances) == assets


def check_residual_exposure():
    """Pin the documented loss of earlier shares when the posting beats its estimate."""
    assets, posting = 10_000 * SUI, 20 * SUI

    def earlier_gain(deposit, posted, charged_posting):
        fee = ceil(Fraction(deposit * 5, 10_000))
        net = deposit - fee
        charge = ceil(Fraction(net * charged_posting, assets + net + charged_posting))
        issued = floor(Fraction((net - charge) * assets, assets + fee + charge))
        return Fraction((assets + deposit + posted) * assets, assets + issued) - assets - posted

    deposit = assets // 10
    # The flat fee alone, then the charge at the estimate and at 1.25 and 1.5 times it.
    assert round(earlier_gain(deposit, posting, 0) / SUI, 3) == Fraction('-1.317')
    assert round(earlier_gain(deposit, posting, posting) / SUI, 3) == Fraction('0.500')
    assert earlier_gain(deposit, posting * 5 // 4, posting) >= 0
    assert round(earlier_gain(deposit, posting * 3 // 2, posting) / SUI, 3) == Fraction('-0.407')

    # Split in ten, later fees partly return to the depositor's own earlier shares. That saves
    # it a little, but it still redeems less than it paid in.
    book, supply = assets, assets
    for _ in range(10):
        part = deposit // 10
        fee = ceil(Fraction(part * 5, 10_000))
        net = part - fee
        charge = ceil(Fraction(net * posting, book + net + posting))
        supply += floor(Fraction((net - charge) * supply, book + fee + charge))
        book += part
    split = Fraction((book + posting) * (supply - assets), supply)
    whole = assets + deposit + posting - (assets + posting + earlier_gain(deposit, posting, posting))
    assert whole < split < deposit
    print(f'Redeemable right after the posting: whole {float(whole / SUI):.6f} SUI, '
          f'split in ten {float(split / SUI):.6f} SUI, deposit {deposit // SUI} SUI')


def move_tests():
    yield '#[test_only]\nmodule blast_sui::instant_vectors;'
    for i, (deposit, assets, supply, bps, posting, fee, charge, issued) in enumerate(vectors()):
        if i % 20 == 0:
            yield f'#[test]\nfun instant_vector_{i}() {{'
        yield f'    let (f, c, m) = blast_sui::math::instant_mint_quote('
        yield f'        {deposit}, {assets}, {supply}, {bps}, {posting},'
        yield '    );'
        yield f'    assert!(f == {fee} && c == {charge} && m == {issued}, {i});'
        if i % 20 == 19:
            yield '}'


def main():
    check_residual_exposure()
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
