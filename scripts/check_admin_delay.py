#!/usr/bin/env python3
"""Check the ADR 0134 authority, storage and pause boundaries against production functions."""
# This checker enforces its invariants with `assert`; Python compiles `assert`
# statements out under `-O`, which would make the whole checker a silent no-op that
# prints "OK" while checking nothing. Refuse to run optimized instead.
if not __debug__:
    raise SystemExit("check_admin_delay.py must run without -O: its checks are assertions")
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
LAUNCH = ROOT / 'sui/launch'
READER = LAUNCH / 'launchpad/scripts/move_facts.awk'


def module_path(package, module):
    """The one source file declaring `module`, at any depth under the package's sources."""
    package_dir = {'admin': ROOT / 'sui/governance/admin',
                   'blast_sui': ROOT / 'sui/defi/blast_sui',
                   'orders': ROOT / 'sui/utilities/orders'}.get(package, LAUNCH / package)
    paths = list((package_dir / 'sources').rglob(f'{module}.move'))
    assert len(paths) == 1, (package, module, paths)
    return paths[0]


def facts(package, module):
    path = module_path(package, module)
    rows = subprocess.check_output(['awk', '-f', str(READER), str(path)], text=True).splitlines()
    assert not any(row.startswith('MALFORMED') for row in rows), path
    return [row.split('\t') for row in rows]


def functions(package, module):
    return {row[1]: (row[8], row[9]) for row in facts(package, module)
            if row[0] == 'FN' and row[5] == '0'}


def require(text, *parts):
    for part in parts:
        assert part in text, f'missing {part}'


def governed(package, module, fields, version='package_version', shared_delay=(), current='();'):
    """Fields in `shared_delay` wait a delay shared with other entries, so their schedules
    take no delay of their own; the shared delay is governed as `<field>_delay`."""
    fs = functions(package, module)
    for field, role in fields.items():
        for phase in ('schedule', 'apply', 'cancel'):
            name = f'{phase}_{field}'
            signature, body = fs[name]
            assert body.startswith(f'{version}.assert_current{current}'), (package, module, name)
            if phase == 'apply':
                assert 'AdminWitness' not in signature, (module, name)
                require(signature, 'clock: &Clock')
                assert re.search(r'\.apply\([^;]*clock\);', body), (module, name)
            else:
                require(signature, f'&AdminWitness<{role if phase == "schedule" else "CancelAdmin"}>')
                if phase == 'schedule':
                    require(signature, 'clock: &Clock')
                    if field in shared_delay:
                        assert 'delay_ms: u64' not in signature, (module, name)
                    else:
                        require(signature, 'delay_ms: u64')
                require(body, '.schedule(' if phase == 'schedule' else '.cancel(')
        assert f'set_{field}' not in fs, (module, field)


# The launchpad runs on the generic package administration: its version check names its compiled
# version, and Blast's fees go to the core treasury, so it governs no destination of its own.
LAUNCHPAD_CURRENT = '(constants::version!());'
governed('launchpad', 'runtime_config', {'protocol_fee_share': 'FeeAdmin'}, current=LAUNCHPAD_CURRENT)
governed('launchpad', 'launch_config', {'creation_fee': 'FeeAdmin', 'trade_fees': 'FeeAdmin', 'protocol_allocation': 'TreasuryAdmin', 'protocol_lp_fees': 'FeeAdmin'}, current=LAUNCHPAD_CURRENT)
assert 'treasury' not in functions('launchpad', 'runtime_config') and 'schedule_treasury' not in functions('launchpad', 'runtime_config')
for name in ('package_admin', 'blast_fun_domain', 'fees', 'blast_events'):
    assert not list((ROOT / 'sui/launch/launchpad/sources').rglob(f'{name}.move')), name
otw_source = (ROOT / 'sui/launch/launchpad/sources/blast_fun.move').read_text()
require(otw_source, 'public struct BLAST_FUN() has drop;', 'public struct PackageWitness() has drop;')
otw_fs = functions('launchpad', 'blast_fun')
assert set(otw_fs) == {'init', 'activate_upgrade', 'package_witness'}, otw_fs
assert otw_fs['package_witness'][1] == 'PackageWitness()', otw_fs['package_witness']
# The package witness is constructed only by its module; no launchpad function stores it, takes it,
# or returns it except the package-only constructor.
for path in (ROOT / 'sui/launch/launchpad/sources').rglob('*.move'):
    for name, (signature, _) in functions('launchpad', path.stem).items():
        assert 'PackageWitness' not in signature or (path.stem, name) == ('blast_fun', 'package_witness'), (path, name)
# Only the launchpad's unpause clears bits, after checking every launchpad delay.
callers = [(path, name) for path in (ROOT / 'sui/launch/launchpad/sources').rglob('*.move')
           for name, (_, body) in functions('launchpad', path.stem).items()
           if 'clear_pause_bits(' in body]
assert [(path.stem, name) for path, name in callers] == [('launch_config', 'unpause')], callers
signature, body = functions('launchpad', 'launch_config')['unpause']
assert signature.split('(', 1)[1].replace(' ', '').replace('\n', '') == (
    'self:&LaunchConfig,package_version:&mutPackageVersion<BLAST_FUN>,'
    'unpause_admin:&AdminWitness<UnpauseAdmin<BLAST_FUN>>,package_admin:&PackageAdmin<BLAST_FUN>,'
    'runtime_config:&RuntimeConfig,treasury:&Treasury,bits:u8,)'
), signature
assert body.startswith(f'package_version.assert_current{LAUNCHPAD_CURRENT}'), body
assert body.index('self.is_guarded() && runtime_config.is_guarded() && treasury.is_guarded()') < body.index('clear_pause_bits('), body
require(body, 'package_admin.clear_pause_bits(unpause_admin, package_witness(), package_version, bits)')
# The presale runs on the generic package administration too, and pays Blast's fees to the core
# treasury, so it governs no destination of its own.
PRESALE_CURRENT = '(constants::version!());'
governed('presale', 'fee_policy', {'fees': 'FeeAdmin'}, current=PRESALE_CURRENT)
assert not any('destination' in name for name in functions('presale', 'fee_policy'))
for name in ('package_admin', 'blast_presale_domain', 'cetus', 'bluefin', 'aftermath', 'venue_config', 'migration_math'):
    assert not list((ROOT / 'sui/launch/presale/sources').rglob(f'{name}.move')), name
presale_otw_source = (ROOT / 'sui/launch/presale/sources/blast_presale_package.move').read_text()
require(presale_otw_source, 'public struct BLAST_PRESALE_PACKAGE() has drop;', 'public struct PackageWitness() has drop;')
presale_otw_fs = functions('presale', 'blast_presale_package')
assert set(presale_otw_fs) == {'init', 'activate_upgrade', 'package_witness'}, presale_otw_fs
assert presale_otw_fs['package_witness'][1] == 'PackageWitness()', presale_otw_fs['package_witness']
for path in (ROOT / 'sui/launch/presale/sources').rglob('*.move'):
    for name, (signature, _) in functions('presale', path.stem).items():
        assert 'PackageWitness' not in signature or (path.stem, name) == ('blast_presale_package', 'package_witness'), (path, name)
# Only the presale's unpause clears bits, after checking every presale delay.
presale_callers = [(path.stem, name) for path in (ROOT / 'sui/launch/presale/sources').rglob('*.move')
                   for name, (_, body) in functions('presale', path.stem).items() if 'clear_pause_bits(' in body]
assert presale_callers == [('creation_policy', 'release')], presale_callers
signature, body = functions('presale', 'creation_policy')['unpause']
assert signature.split('(', 1)[1].replace(' ', '').replace('\n', '') == (
    'self:&CreationPolicy,package_version:&mutPackageVersion<BLAST_PRESALE_PACKAGE>,'
    'unpause_admin:&AdminWitness<UnpauseAdmin<BLAST_PRESALE_PACKAGE>>,'
    'package_admin:&PackageAdmin<BLAST_PRESALE_PACKAGE>,fee_policy:&FeePolicy,treasury:&Treasury,bits:u8,)'
), signature
assert body.startswith(f'package_version.assert_current{PRESALE_CURRENT}'), body
assert body.index('bits & constants::migration_pause_bit!() == 0') < body.index('self.release('), body
# Migration reopens only through the call that records when, which invalidates earlier notices.
signature, body = functions('presale', 'creation_policy')['reopen']
require(signature, 'unpause_admin: &AdminWitness<UnpauseAdmin<BLAST_PRESALE_PACKAGE>>', 'clock: &Clock')
assert body.startswith(f'package_version.assert_current{PRESALE_CURRENT}'), body
assert body.index('bits & constants::migration_pause_bit!() != 0') < body.index('self.release(') < body.index('MigrationReopenedKey(), now'), body
signature, body = functions('presale', 'creation_policy')['release']
assert body.index('self.is_guarded() && fee_policy.is_guarded() && treasury.is_guarded()') < body.index('clear_pause_bits('), body
require(body, 'package_admin.clear_pause_bits(unpause_admin, package_witness(), package_version, bits)')
for path in (ROOT / 'sui/launch/presale/sources').rglob('*.move'):
    production = path.read_text().split('// === Test-Only Functions ===')[0]
    assert 'Bootstrap' not in production and 'set_now' not in production, path
    if path.stem != 'blast_presale_package':
        assert not re.search(r'\bPublication\b', production), path
    for name, (signature, body) in functions('presale', path.stem).items():
        if not re.search(r'\.schedule(_add|_value)?\(', body):
            continue
        require(signature, 'clock: &Clock')
        if name == 'schedule_venue':
            assert 'delay_ms: u64' not in signature, (path, name)
        else:
            require(signature, 'delay_ms: u64')
        assert 'new_pending' not in body and 'take_ready' not in body, (path, name)

for package, module in [('launchpad', 'launch_config'), ('presale', 'creation_policy')]:
    fs = functions(package, module)
    source = module_path(package, module).read_text()
    require(source, 'venues: DelayedSet<VenueKey, TypeName>,')
    assert 'migration_witness' not in source and 'pending_venue' not in source, package
    require(fs['schedule_venue'][0], '&AdminWitness<VenueAdmin>', 'clock: &Clock')
    assert 'delay_ms: u64' not in fs['schedule_venue'][0], package
    body = fs['schedule_venue'][1]
    require(body, 'venue.is_primitive()', 'origin != @0x1 && origin != @0x2', 'self.venues.schedule_add(venue, clock)')
    assert body.index('origin != @0x1') < body.index('schedule_add'), package
    # One list bounds the venues it holds, admitted and pending together.
    require(body, 'let is_listed = self.venues.contains(&venue) || self.venues.is_pending(&venue);',
            'is_listed || self.venues.length() + self.venues.pending_count() < constants::max_listed_venues!()',
            '::errors::too_many_venues!()')
    assert body.index('max_listed_venues') < body.index('schedule_add'), package
    require(fs['apply_venue'][1], 'self.venues.apply_add(')
    assert 'AdminWitness' not in fs['apply_venue'][0]
    require(fs['cancel_venue'][0], '&AdminWitness<CancelAdmin>')
    require(fs['cancel_venue'][1], 'self.venues.cancel_add(')
    require(fs['remove_venue'][0], '&AdminWitness<VenueAdmin>')
    require(fs['remove_venue'][1], 'self.venues.remove(')
    require(fs['schedule_venue_delay'][0], '&AdminWitness<VenueAdmin>', 'delay_ms: u64', 'clock: &Clock')
    require(fs['schedule_venue_delay'][1], 'self.venues.schedule_delay(delay_ms, clock)')
    require(fs['apply_venue_delay'][1], 'self.venues.apply_delay(clock)')
    assert 'AdminWitness' not in fs['apply_venue_delay'][0]
    require(fs['cancel_venue_delay'][0], '&AdminWitness<CancelAdmin>')
    assert 'set_venue_allowed' not in fs

fs = functions('launchpad', 'launch')
source = (ROOT / 'sui/launch/launchpad/sources/launch/launch.move').read_text()
assert 'apply_cap_reassignment_delay' not in fs and '_delay_ms: u64,' not in source.split('public struct Launch<')[1].split('\n}')[0]
for cap in ['curve_fee_cap', 'creator_metadata_cap']:
    require(fs[f'schedule_{cap}_reassignment'][0], '&AdminWitness<CreatorAdmin>', 'clock: &Clock')
    assert 'delay_ms: u64' not in fs[f'schedule_{cap}_reassignment'][0], cap
    require(fs[f'schedule_{cap}_reassignment'][1], f'.schedule(recipient, clock)')
    require(fs[f'cancel_{cap}_reassignment'][0], '&AdminWitness<CancelAdmin>')
    require(fs[f'cancel_{cap}_reassignment'][1], '.cancel()')
    require(fs[f'schedule_{cap}_delay'][0], '&AdminWitness<CreatorAdmin>', 'delay_ms: u64', 'clock: &Clock')
    require(fs[f'schedule_{cap}_delay'][1], '.schedule_delay(delay_ms, clock)')
    require(fs[f'apply_{cap}_reassignment'][1], '.take_action(clock)')
    require(fs[f'apply_{cap}_delay'][1], '.apply_delay(clock)')
    for phase in ('reassignment', 'delay'):
        assert 'AdminWitness' not in fs[f'apply_{cap}_{phase}'][0], (cap, phase)

for package, module, current, actions in [
    ('launchpad', 'launch', LAUNCHPAD_CURRENT, {
        'new': 'constants::create_pause_bit!()',
        'finalize': 'constants::create_pause_bit!()',
        'share': 'constants::create_pause_bit!()',
        'buy': 'constants::trading_pause_bit!()',
        'join_opening_round': 'constants::trading_pause_bit!()',
        'settle_opening_round': 'constants::trading_pause_bit!()',
        'sell': 'constants::trading_pause_bit!()',
        'migrate': 'constants::migration_pause_bit!()',
        'migrate_to_replacement': 'constants::migration_pause_bit!()',
    }),
    ('presale', 'blast_presale', PRESALE_CURRENT, {
        'new': 'constants::create_pause_bit!()',
        'share': 'constants::create_pause_bit!()',
        'request_cancellation': 'constants::migration_pause_bit!()',
        'cancel_after_notice': 'constants::migration_pause_bit!()',
        'commit_open': 'constants::commit_pause_bit!()',
        'commit_allowlisted': 'constants::commit_pause_bit!()',
        'commit_uncapped': 'constants::commit_pause_bit!()',
        'migrate': 'constants::migration_pause_bit!()',
    }),
]:
    fs = functions(package, module)
    for name, bit in actions.items():
        body = fs[name][1]
        assert body.startswith(f'package_version.assert_current{current} package_version.assert_not_paused({bit});'), (package, name)
    for name, (_, body) in fs.items():
        if package == 'presale' and name == 'cancel_unlaunched':
            # The unconditional refund exit a day after the LP deadline reads no pause or notice.
            require(body, 'now - deadline >= constants::lp_max_extension_ms!()', 'self.cancel();')
        if name not in actions: assert 'assert_not_paused' not in body, (package, name)

# The generic package administration every upgradeable package shares: role-gated, waits the
# package's own upgrade delay, and keeps the native capabilities sealed.
generic = functions('admin', 'package_admin')
generic_source = (ROOT / 'sui/governance/admin/sources/package/package_admin.move').read_text()
require(generic_source, 'upgrade: DelayedAction<UpgradeKey<OTW>, UpgradeAction>,',
        'upgrade_cap: Option<UpgradeCap>,', 'const INITIAL_UPGRADE_DELAY_MS: u64 = 48 * 60 * 60 * 1_000;')
for name in ('schedule_upgrade', 'schedule_make_immutable', 'authorize_upgrade', 'make_immutable', 'schedule_upgrade_delay'):
    require(generic[name][0], '&AdminWitness<UpgradeAdmin<OTW>>', 'clock: &Clock')
for name in ('schedule_upgrade', 'schedule_make_immutable'):
    assert 'delay_ms: u64' not in generic[name][0], name
for name in ('schedule_upgrade', 'schedule_make_immutable', 'schedule_upgrade_delay', 'apply_upgrade_delay'):
    assert generic[name][1].startswith('assert!(self.upgrade_cap.is_some(), blast_admin::errors::upgrade_cap_unavailable!());'), name
require(generic['schedule_upgrade'][1], 'digest.length() == PACKAGE_DIGEST_LENGTH', 'self.upgrade.schedule(UpgradeAction::Upgrade(digest), clock)')
require(generic['schedule_make_immutable'][1], 'self.upgrade.schedule(UpgradeAction::MakeImmutable, clock)')
for name, action, effect in [('authorize_upgrade', 'Upgrade(digest)', 'upgrade_cap.authorize(policy, digest)'),
                             ('make_immutable', 'MakeImmutable', 'package::make_immutable(upgrade_cap)')]:
    body = generic[name][1]
    require(body, 'let action = self.upgrade.take_action(clock);')
    assert body.index('self.upgrade.take_action(clock)') < body.index(f'action == UpgradeAction::{action}') < body.index(effect), name
# Only the package's own code, with its pinned package witness, ends its upgrades; checked first.
require(generic['make_immutable'][0], '_: PackageWitness', 'package_version: &PackageVersion<OTW>')
assert generic['make_immutable'][1].startswith('package_version.assert_package_witness<_, PackageWitness>();')
# The vault (#195) wraps it on its live version only; the upgradeable products have no wrapper.
signature, body = functions('vault', 'blast_vault_package')['make_immutable']
require(signature, '&AdminWitness<UpgradeAdmin<BLAST_VAULT_PACKAGE>>', 'package_version: &PackageVersion<BLAST_VAULT_PACKAGE>')
assert body.startswith('package_version.assert_current(constants::version!());'), body
require(body, 'package_admin.make_immutable(upgrade_admin, PackageWitness(), package_version, clock)')
# The vault's unpause runs on its live version only and, like the products', refuses while
# either admission list's delay or the core treasury's delay is unguarded.
vault_callers = [(path.stem, name) for path in (ROOT / 'sui/launch/vault/sources').rglob('*.move')
                 for name, (_, body) in functions('vault', path.stem).items() if 'clear_pause_bits(' in body]
assert vault_callers == [('blast_vault_package', 'unpause')], vault_callers
signature, body = functions('vault', 'blast_vault_package')['unpause']
assert signature.split('(', 1)[1].replace(' ', '').replace('\n', '') == (
    'self:&VaultRegistry,unpause_admin:&AdminWitness<UnpauseAdmin<BLAST_VAULT_PACKAGE>>,'
    'package_admin:&PackageAdmin<BLAST_VAULT_PACKAGE>,package_version:&mutPackageVersion<BLAST_VAULT_PACKAGE>,'
    'treasury:&Treasury,bits:u8,)'
), signature
assert body.startswith('package_version.assert_current(constants::version!());'), body
for guard in ('self.witnesses.is_guarded()', 'self.has_terms_witnesses() && self.terms_witnesses().is_guarded()', 'treasury.is_guarded()'):
    assert body.index(guard) < body.index('clear_pause_bits('), body
# Venues and terms witnesses are independent delayed lists with the same roles. No call moves a
# witness between them, and only the terms-witness list's own accessor creates it, at zero delay.
registry_fs = functions('vault', 'blast_vault_package')
for name, role in (('schedule_terms_witness', 'VenueAdmin'), ('remove_terms_witness', 'VenueAdmin'),
                   ('schedule_terms_witness_delay', 'VenueAdmin'), ('cancel_terms_witness', 'CancelAdmin'),
                   ('cancel_terms_witness_delay', 'CancelAdmin'), ('apply_terms_witness', None),
                   ('apply_terms_witness_delay', None)):
    entry, effect = registry_fs[name]
    assert effect.startswith('package_version.assert_current(constants::version!());'), name
    require(effect, 'self.terms_witnesses_mut()')
    assert 'self.witnesses' not in effect, name
    if role:
        require(entry, f'&AdminWitness<{role}>')
    else:
        assert 'AdminWitness' not in entry, name
# Both lists admit through one helper that bounds how many witnesses each holds.
for name, witnesses in (('schedule_witness', '&mut self.witnesses'), ('schedule_terms_witness', 'self.terms_witnesses_mut()')):
    require(registry_fs[name][1], f'schedule_admission({witnesses}, witness, clock)')
bounded = registry_fs['schedule_admission'][1]
require(bounded, 'let is_listed = witnesses.contains(&witness) || witnesses.is_pending(&witness);',
        'is_listed || witnesses.length() + witnesses.pending_count() < constants::max_listed_witnesses!()',
        'blast_vault::errors::too_many_witnesses!()', 'witnesses.schedule_add(witness, clock)')
assert bounded.index('max_listed_witnesses') < bounded.index('schedule_add'), bounded
creators = sorted(name for name, (_, effect) in registry_fs.items() if 'dynamic_field::add(' in effect)
assert creators == ['terms_witnesses_mut'], creators
require(registry_fs['terms_witnesses_mut'][1],
        'delayed_set::new<_, TypeName>( TermsWitnessesKey(), &self.id, constants::witness_admission_delay_ms!(), )')
require(registry_fs['assert_venue'][1], 'self.witnesses.contains(')
# Only the terms-witness list answers the terms check, even while it is empty or not yet created.
require(registry_fs['assert_terms_witness'][1],
        'self.has_terms_witnesses() && self.terms_witnesses().contains(&package_witness)')
assert 'self.witnesses' not in registry_fs['assert_terms_witness'][1], registry_fs['assert_terms_witness']
require(body, 'package_admin.clear_pause_bits(unpause_admin, PackageWitness(), package_version, bits)')
for package in ('launchpad', 'presale', 'migrators'):
    for path in (LAUNCH / package / 'sources').rglob('*.move'):
        assert '.make_immutable(' not in path.read_text(), path
require(generic['cancel_upgrade_action'][0], '&AdminWitness<CancelAdmin<OTW>>')
require(generic['cancel_upgrade_action'][1], 'self.upgrade.cancel()')
require(generic['schedule_upgrade_delay'][1], 'self.upgrade.schedule_delay(delay_ms, clock)')
require(generic['apply_upgrade_delay'][1], 'self.upgrade.apply_delay(clock)')
assert 'AdminWitness' not in generic['apply_upgrade_delay'][0]
# A commit never moves the version. Only the new bytecode does, with its own compiled version, so a
# wrong build leaves the old one serving. The first release's combined call only aborts.
assert generic['commit_upgrade_and_advance'][1].strip() == 'abort blast_admin::errors::deprecated_function!()'
commit = generic['commit_upgrade']
require(commit[0], '&AdminWitness<UpgradeAdmin<OTW>>')
require(commit[1], 'upgrade_cap.commit(receipt);')
assert 'PackageVersion' not in commit[0] and 'advance' not in commit[1], commit
activate = generic['activate_upgrade']
require(activate[0], '&AdminWitness<UpgradeAdmin<OTW>>', '_: PackageWitness',
        'package_version: &mut PackageVersion<OTW>', 'compiled_version: u64')
assert (activate[1].index('package_version.assert_package_witness<_, PackageWitness>();')
        < activate[1].index('self.upgrade_cap.is_some()')
        < activate[1].index('package_version.advance(compiled_version);')), activate
assert {name for name, (_, body) in generic.items() if '.advance(' in body} == {'activate_upgrade'}
advance = functions('admin', 'package_version')['advance'][1]
assert advance.index('compiled_version > previous_version') < advance.index('self.version = compiled_version;'), advance
# Every package with a version must ship the call, or its next upgrade could never take over.
for package, module, otw, witness, version in (
    ('vault', 'blast_vault_package', 'BLAST_VAULT_PACKAGE', 'PackageWitness()', 'constants::version!()'),
    ('presale', 'blast_presale_package', 'BLAST_PRESALE_PACKAGE', 'package_witness()', 'constants::version!()'),
    ('launchpad', 'blast_fun', 'BLAST_FUN', 'package_witness()', 'constants::version!()'),
    ('migrators', 'blast_migrators', 'BLAST_MIGRATORS', 'PackageWitness()', 'blast_migrators::constants::version!()'),
    ('blast_sui', 'blast_sui_package', 'BLAST_SUI_PACKAGE', 'package_witness()', 'constants::version!()'),
    ('orders', 'blast_orders', 'BLAST_ORDERS', 'PackageWitness()', 'constants::version!()'),
):
    module_functions = functions(package, module)
    bits = '0' if package == 'migrators' else 'constants::valid_pause_bits!()'
    require(module_functions['init'][1],
            f'package_version::new_publication_with_witness(otw, {witness}, {bits}, ctx)')
    signature, body = module_functions['activate_upgrade']
    require(signature, f'&AdminWitness<UpgradeAdmin<{otw}>>', f'package_version: &mut PackageVersion<{otw}>')
    assert ' '.join(body.split()) == (
        f'package_admin.activate_upgrade( upgrade_admin, {witness}, package_version, {version}, );'), body
require(generic['pause'][0], '&AdminWitness<PauseAdmin<OTW>>')
require(generic['clear_pause_bits'][0], '&AdminWitness<UnpauseAdmin<OTW>>', '_: PackageWitness')
# Only the package itself, holding its pinned package witness, borrows its Publisher, by reference.
require(generic['publisher'][0], 'self: &PackageAdmin<OTW>', '_: PackageWitness',
        'package_version: &PackageVersion<OTW>', '): &Publisher')
require(generic['publisher_mut'][0], 'self: &mut PackageAdmin<OTW>', '_: PackageWitness',
        'package_version: &PackageVersion<OTW>', '): &mut Publisher')
for name in ('publisher', 'publisher_mut'):
    assert generic[name][1].startswith('package_version.assert_package_witness<_, PackageWitness>();'), name
clear = generic['clear_pause_bits'][1]
assert generic['is_upgrade_delay_guarded'][1].strip() == 'self.upgrade_cap.is_none() || self.upgrade.is_guarded()'
assert clear.index('assert_unpause_witness') < clear.index('assert!(self.is_upgrade_delay_guarded()') < clear.index('package_version.clear_pause_bits(bits)')
require(generic['wrap'][0], 'publication: Publication<OTW>', 'upgrade_cap: UpgradeCap')
require(generic['new'][1], 'delayed_action::new(UpgradeKey<OTW>(), &id, INITIAL_UPGRADE_DELAY_MS)')
assert {name for name, (_, body) in generic.items() if 'PackageAdmin {' in body} == {'new'}
assert not any(re.search(r'\):\s*(Publisher|UpgradeCap|&\s*(mut\s+)?UpgradeCap)', signature) for signature, _ in generic.values())
assert {name for name, (signature, _) in generic.items() if re.search(r'\):\s*&\s*mut\s+Publisher', signature)} == {'publisher_mut'}
assert {name for name, (signature, _) in generic.items() if re.search(r'\):\s*&Publisher', signature)} == {'publisher'}
assert not any(word in generic_source for word in ('only_additive_upgrades', 'only_dep_upgrades', 'restrict_to'))

acl = (ROOT / 'sui/governance/admin/sources/blast_acl.move').read_text()
require(acl, 'admins: Table<ID, VecSet<TypeName>>,', 'super_admin_transfer: DelayedAction<SuperAdminTransfer, address>,')
assert 'MAX_ADMINS' not in acl and 'Timelocked' not in acl

# Blast SUI uses the same generic administration: a delayed fee whose delay has a minimum,
# deposit-only pause, and a release that refuses while the validator delay is unguarded.
governed('blast_sui', 'vault', {'redeem_fee': 'FeeAdmin'}, current='(constants::version!());')
blast_sui_vault = functions('blast_sui', 'vault')
body = blast_sui_vault['schedule_redeem_fee'][1]
assert body.index('delay_ms >= constants::min_delay_ms!()') < body.index('self.redeem_fee.schedule('), body
require(blast_sui_vault['create'][1], 'constants::min_delay_ms!()')
blast_sui_current = 'package_version.assert_current(constants::version!());'
for name, bit in [('mint_fun_sui', 'fun_mint'), ('request_blast_sui', 'blast_request'), ('claim_blast_sui', 'blast_claim')]:
    assert blast_sui_vault[name][1].startswith(
        f'{blast_sui_current} package_version.assert_not_paused(constants::{bit}_pause_bit!());'), name
assert blast_sui_vault['mint_blast_sui_instant'][1].startswith(
    f'{blast_sui_current} package_version.assert_not_paused(constants::instant_mint_pause_mask!());')
for phase, role, action in [('schedule', 'FeeAdmin', 'schedule_value(terms, clock)'),
                            ('apply', None, 'apply(clock)'), ('cancel', 'CancelAdmin', 'cancel()')]:
    signature, body = blast_sui_vault[f'{phase}_instant_terms']
    assert body.startswith(blast_sui_current) and 'delay_ms' not in signature, signature
    if role:
        require(signature, f'&AdminWitness<{role}>')
    else:
        assert 'AdminWitness' not in signature, signature
    require(body, f'self.instant_terms.{action}')
require(blast_sui_vault['schedule_instant_terms'][1], 'constants::max_instant_fee_bps!()',
        'constants::max_instant_epoch_limit_bps!()', 'constants::max_reward_multiplier_bps!()',
        'constants::min_reward_lookback_epochs!()', 'constants::max_reward_lookback_epochs!()')
signature, body = blast_sui_vault['record_reward_growth']
assert 'AdminWitness' not in signature and body.startswith(blast_sui_current), signature
for name, (_, body) in blast_sui_vault.items():
    if name not in ('mint_fun_sui', 'request_blast_sui', 'claim_blast_sui', 'mint_blast_sui_instant'):
        assert 'assert_not_paused' not in body, name
signature, body = blast_sui_vault['unpause']
require(signature, '&AdminWitness<UnpauseAdmin<BLAST_SUI_PACKAGE>>', '&PackageAdmin<BLAST_SUI_PACKAGE>',
        'package_version: &mut PackageVersion<BLAST_SUI_PACKAGE>')
assert body.startswith(blast_sui_current), body
assert body.index('package_admin.upgrade_policy()') < body.index('clear_pause_bits('), body
assert body.index('self.validators.is_guarded()') < body.index('clear_pause_bits('), body
require(body, 'package_admin.clear_pause_bits(unpause_admin, package_witness(), package_version, bits)')
# Validator admissions wait a shared delay; removal reduces risk, so it is immediate.
blast_sui_source = module_path('blast_sui', 'vault').read_text()
require(blast_sui_source, 'validators: DelayedSet<ValidatorKey, ID>,')
signature, body = blast_sui_vault['schedule_validator']
require(signature, '&AdminWitness<ValidatorAdmin>', 'clock: &Clock')
assert 'delay_ms: u64' not in signature, signature
assert body.startswith(blast_sui_current), body
require(body, 'constants::max_validators!()', 'self.validators.schedule_add(pool_id, clock)')
assert body.index('max_validators') < body.index('schedule_add'), body
signature, body = blast_sui_vault['apply_validator']
assert 'AdminWitness' not in signature and body.startswith(blast_sui_current), signature
require(signature, 'clock: &Clock')
require(blast_sui_vault['admit_pool'][1], 'self.validators.apply_add(pool_id, clock)')
for name, role, call in [('cancel_validator', 'CancelAdmin', 'self.validators.cancel_add(pool_id)'),
                         ('schedule_validator_delay', 'ValidatorAdmin', 'self.validators.schedule_delay(delay_ms, clock)'),
                         ('cancel_validator_delay', 'CancelAdmin', 'self.validators.cancel_delay()')]:
    signature, body = blast_sui_vault[name]
    require(signature, f'&AdminWitness<{role}>')
    assert body.startswith(blast_sui_current), name
    require(body, call)
body = blast_sui_vault['schedule_validator_delay'][1]
assert body.index('delay_ms >= constants::min_delay_ms!()') < body.index('schedule_delay('), body
signature, body = blast_sui_vault['apply_validator_delay']
assert 'AdminWitness' not in signature and body.startswith(blast_sui_current), signature
require(body, 'self.validators.apply_delay(clock)')
signature, body = blast_sui_vault['remove_validator']
require(signature, '&AdminWitness<ValidatorAdmin>')
assert 'clock' not in signature and body.startswith(blast_sui_current), signature
require(body, 'self.retire_pool(system_state, pool_id, ctx)', 'self.validators.remove(pool_id)')
signature, body = blast_sui_vault['remove_validator_and_forfeit_rewards']
require(signature, '&AdminWitness<EmergencyRemovalAdmin>')
assert 'clock' not in signature and body.startswith(blast_sui_current), signature
blast_sui_init = functions('blast_sui', 'blast_sui_package')['init']
require(blast_sui_init[1], '.keep(ctx)')
assert 'share_object' not in blast_sui_init[1] and blast_sui_init[0].startswith('fun init(')
print('ADR 0134 administration boundaries: OK')

# Publication proves unique native custody intake; it never authorizes policy changes.
for package, otw_module in [('launchpad', 'blast_fun')]:
    otw_fs = functions(package, otw_module)
    source = module_path(package, otw_module).read_text()
    assert 'admin_delay' not in source
    # The generic `package_version::new_publication_with_witness` claims the Publisher and seeds the version.
    require(otw_fs['init'][1], '.keep(ctx)')
    assert 'share_object' not in otw_fs['init'][1] and 'public struct Publication' not in source
    assert otw_fs['init'][0].startswith('fun init(')
    for path in (LAUNCH / package / 'sources').rglob('*.move'):
        production = path.read_text().split('// === Test-Only Functions ===')[0]
        assert 'Bootstrap' not in production, path
        assert 'set_now' not in production, path
        if path.stem not in (otw_module, 'package_admin'):
            assert not re.search(r'\bPublication\b', production), path
        for name, (signature, body) in functions(package, path.stem).items():
            if not re.search(r'\.schedule(_add|_value)?\(', body):
                continue
                continue
            require(signature, 'clock: &Clock')
            action_only = (
                path.stem == 'package_admin' and name in ('schedule_upgrade', 'schedule_make_immutable')
                or path.stem in ('launch_config', 'creation_policy') and name == 'schedule_venue'
                or package == 'launchpad' and path.stem == 'runtime_config'
                and name == 'schedule_creator_claim_signer'
                or package == 'launchpad' and path.stem == 'launch'
                and name in ('schedule_curve_fee_cap_reassignment', 'schedule_creator_metadata_cap_reassignment', 'schedule_venue_recovery')
            )
            if action_only:
                assert 'delay_ms: u64' not in signature, (path, name)
            else:
                require(signature, 'delay_ms: u64')
            assert 'admin_delay_ms()' not in body, (path, name)
            assert 'new_pending' not in body and 'take_ready' not in body, (path, name)

primitive = functions('admin', 'delayed')
assert not any(name.startswith(('set_', 'force', 'bypass')) for name in primitive)
assert 'new_pending' not in primitive and 'take_ready' not in primitive
require(primitive['ready_at_ms_after'][1], 'clock.timestamp_ms().checked_add(applied_delay_ms)', '.destroy_or!(abort blast_admin::errors::invalid_delay!())', 'ready_at_ms.checked_add(next_delay_ms).is_some()')
require(primitive['assert_ready_at'][1], 'clock.timestamp_ms() >= ready_at_ms', 'clock.timestamp_ms().checked_add(next_delay_ms).is_some()')
require(primitive['schedule'][1], 'ready_at_ms_after(self.delay_ms, delay_ms, clock)')
require(functions('admin', 'delayed_set')['schedule_add'][1], 'delayed::ready_at_ms_after(self.delay_ms, 0, clock)')
require(functions('admin', 'delayed_map')['schedule'][1], 'delayed::ready_at_ms_after(self.delay_ms, 0, clock)')
for module in ('delayed_action', 'delayed_set', 'delayed_map'):
    assert not any(name.startswith(('set_', 'force', 'bypass')) for name in functions('admin', module)), module
require(primitive['apply'][1], 'self.assert_ready(clock)', 'self.value = value;', 'self.delay_ms = delay_ms;')
for name in ('schedule_value', 'schedule_delay'):
    require(primitive[name][1], 'self.schedule(value, delay_ms, clock)')

# Creator-controlled migrated-vault policy follows the same delayed value invariant,
# but its authority is the operation-specific live creator cap rather than an admin role.
require(primitive['assert_ready'][0], 'self: &Delayed<K, T>', 'clock: &Clock')
require(primitive['assert_ready'][1], 'self.pending.is_some()', 'errors::no_pending!()', 'assert_ready_at(')
assert 'self.pending =' not in primitive['assert_ready'][1]
# The vault's fee split waits its fixed delay under an owner proof the sale's product issues; each
# venue settles accrued fees under the current split before applying the next.
fs = functions('vault', 'vault')
require(module_path('vault', 'vault').read_text(), 'fee_split: Delayed<FeeSplitKey, FeeSplit>,')
for name in ('schedule_fee_split', 'cancel_fee_split'):
    signature, body = fs[name]
    assert body.startswith('package_version.assert_current(constants::version!()); proof.assert_terms(&self.terms);'), name
    require(signature, 'proof: OwnerProof')
    assert 'AdminWitness' not in signature and 'delay_ms' not in signature, name
require(fs['schedule_fee_split'][1], 'self.fee_split.schedule_value(proposed, clock)')
require(fs['cancel_fee_split'][1], 'self.fee_split.cancel()')
require(fs['assert_fee_split_ready'][1], 'self.fee_split.assert_ready(clock)')
require(fs['apply_fee_split'][0], '_: &Venue')
require(fs['apply_fee_split'][1], 'self.assert_position<_, _, Venue>()', 'self.fee_split.apply(clock)')
for package, venue, settlement in (
    ('migrators', 'bluefin', 'self.settle_fees('), ('migrators', 'cetus', 'self.settle_fees('),
):
    signature, body = functions(package, venue)['settle_and_apply_fee_split']
    assert 'FeeSplit' not in signature and 'Cap' not in signature, (package, venue)
    assert body.index('.assert_fee_split_ready(clock)') < body.index(settlement) < body.index(
        '.apply_fee_split(&Venue(), vault_version, clock)'), (package, venue)

# Holder-reward rounds publish only from each vault's delayed action slot: RewardsAdmin schedules
# checked terms and the delay, CancelAdmin cancels either kind, and anyone publishes a ready round
# or applies a ready delay. The vault never lends the slot, and publication re-checks the terms.
package, module, rewards, version = 'vault', 'vault', 'holder_rewards', 'package_version'
error = lambda name: 'blast_vault::errors::' + re.sub(r'(?<!^)(?=[A-Z])', '_', name[1:]).lower() + '!()'
current = 'package_version.assert_current(constants::version!());'
if True:
    source = module_path(package, module).read_text()
    require(source, 'round_publication: DelayedAction<RoundPublicationKey, RoundTerms>,',
            'public struct RoundPublicationKey() has copy, drop, store;', 'constants::round_delay_ms!(),')
    slot = functions(package, module)
    require(slot['schedule_round_publication'][1], 'self.round_publication.schedule(terms, clock)')
    require(slot['take_round_publication'][1], 'self.round_publication.take_action(clock)')
    require(slot['schedule_round_publication_delay'][1], 'self.round_publication.schedule_delay(delay_ms, clock)')
    require(slot['apply_round_publication_delay'][1], 'self.round_publication.apply_delay(clock)')
    for name, kind in (('cancel_round_publication', 'is_some'), ('cancel_round_publication_delay', 'is_none')):
        body = slot[name][1]
        require(body, f'proposal.proposal_value().action().{kind}()', error('EWrongRoundProposal'), 'self.round_publication.cancel()')
        assert body.index(error('EWrongRoundProposal')) < body.index('self.round_publication.cancel()'), name
    require(slot['new_round_terms'][1], error('EInvalidCommitment'), error('EInvalidLeafCount'), error('EEmptyBudget'),
            'start_checkpoint < end_checkpoint', 'quote_amount.checked_add(gas_reserve_amount).is_some()',
            'expected_treasury != @0x0',
            'claim_window_duration_ms >= constants::min_claim_window_duration_ms!()',
            'claim_window_duration_ms <= constants::max_claim_window_duration_ms!()')
    visibility = {row[1]: row[2] for row in facts(package, module) if row[0] == 'FN' and row[5] == '0'}
    for name in ('new_round_terms', 'schedule_round_publication', 'take_round_publication', 'cancel_round_publication',
                 'schedule_round_publication_delay', 'apply_round_publication_delay', 'cancel_round_publication_delay'):
        assert visibility[name] == 'package', name
    for name, (signature, body) in slot.items():
        assert 'DelayedAction' not in signature and '&mut self.round_publication' not in body, name
    flows = functions(package, rewards)
    roles = {'schedule_proven_round': 'RewardsAdmin', 'schedule_round_delay': 'RewardsAdmin',
             'cancel_round': 'CancelAdmin', 'cancel_round_delay': 'CancelAdmin'}
    # The first release's entry stored a root nothing had checked, so it only aborts.
    assert flows['schedule_round'][1].rstrip('; ') == 'abort ' + error('EUnprovenRound'), flows['schedule_round']
    for name in ('schedule_proven_round', 'publish_round', 'cancel_round', 'schedule_round_delay', 'apply_round_delay', 'cancel_round_delay'):
        signature, body = flows[name]
        assert body.startswith(current), name
        if name in roles:
            require(signature, f'&AdminWitness<{roles[name]}>')
        else:
            assert 'AdminWitness' not in signature, name
    signature, body = flows['schedule_proven_round']
    require(signature, 'treasury: &Treasury', 'claim_window_duration_ms: u64', 'expected_treasury: address', 'clock: &Clock')
    assert 'delay_ms: u64,' not in signature.replace('claim_window_duration_ms: u64,', '')
    steps = [f'{module}::new_round_terms(',
             'end_checkpoint <= clock.timestamp_ms() / constants::min_ms_per_checkpoint!()', error('EFutureCheckpoint'),
             'expected_treasury == treasury.destination()', 'treasury.pending_destination()',
             error('ETreasuryChanged'), 'assert_fundable(vault, &terms);', 'reward_tree::open(',
             'totals.meme_amount() == meme_amount && totals.quote_amount() == quote_amount', error('ERoundMismatch'),
             'vault.set_proven_root(root);', 'vault.schedule_round_publication(terms, clock);']
    require(body, *steps)
    assert [body.index(step) for step in steps] == sorted(body.index(step) for step in steps)
    signature, body = flows['publish_round']
    assert not re.search(r'\b(u64|address|vector<u8>)\b', signature), signature
    steps = ['vault.take_round_publication(clock);', 'vault.take_proven_root() == option::some(terms.root())',
             error('EUnprovenRound'), 'treasury.destination();', '== terms.expected_treasury(),',
             error('ETreasuryChanged'), 'assert_fundable(vault, &terms);', '.checked_add(terms.claim_window_duration_ms())',
             'vault.fund_round(']
    require(body, *steps)
    assert [body.index(step) for step in steps] == sorted(body.index(step) for step in steps)
    require(flows['cancel_round'][1], 'vault.cancel_round_publication()')
    require(flows['schedule_round_delay'][1], 'vault.schedule_round_publication_delay(delay_ms, clock)')
    require(flows['apply_round_delay'][1], 'vault.apply_round_publication_delay(clock)')
    require(flows['cancel_round_delay'][1], 'vault.cancel_round_publication_delay()')
    assert not any('fund_round(' in body for name, (_, body) in flows.items() if name != 'publish_round')

# Signer admission waits the set's delay and is capped; revocation stays immediate.
signer = functions('launchpad', 'runtime_config')
require((ROOT / 'sui/launch/launchpad/sources/config/runtime_config.move').read_text(),
        'creator_claim_signers: DelayedSet<ClaimSignerKey, vector<u8>>,')
for name in signer:
    if name.endswith(('_creator_claim_signer', '_creator_claim_signer_delay')):
        assert signer[name][1].startswith(f'package_version.assert_current{LAUNCHPAD_CURRENT}'), name
schedule_signature, schedule_body = signer['schedule_creator_claim_signer']
require(schedule_signature, '&AdminWitness<ClaimSignerAdmin>', 'clock: &Clock')
assert 'delay_ms: u64' not in schedule_signature
require(schedule_body, 'constants::ed25519_public_key_length!()',
        'signers.members().length() + signers.pending_count() - replaced',
        '< constants::max_claim_signers!()', 'blast_fun::errors::too_many_claim_signers!()',
        'self.creator_claim_signers.schedule_add(signer_public_key, clock)')
assert schedule_body.index('max_claim_signers') < schedule_body.index('schedule_add')
require(signer['apply_creator_claim_signer'][1], 'self.creator_claim_signers.apply_add(')
require(signer['apply_creator_claim_signer'][0], 'clock: &Clock')
require(signer['cancel_creator_claim_signer'][0], '&AdminWitness<CancelAdmin>')
require(signer['cancel_creator_claim_signer'][1], 'self.creator_claim_signers.cancel_add(')
require(signer['revoke_creator_claim_signer'][0], '&AdminWitness<ClaimSignerAdmin>')
require(signer['revoke_creator_claim_signer'][1], 'self.creator_claim_signers.remove(')
assert 'clock' not in signer['revoke_creator_claim_signer'][0]
require(signer['schedule_creator_claim_signer_delay'][0], '&AdminWitness<ClaimSignerAdmin>', 'delay_ms: u64', 'clock: &Clock')
require(signer['schedule_creator_claim_signer_delay'][1], 'self.creator_claim_signers.schedule_delay(delay_ms, clock)')
require(signer['apply_creator_claim_signer_delay'][1], 'self.creator_claim_signers.apply_delay(clock)')
require(signer['cancel_creator_claim_signer_delay'][0], '&AdminWitness<CancelAdmin>')
require(signer['cancel_creator_claim_signer_delay'][1], 'self.creator_claim_signers.cancel_delay()')
for name in ('apply_creator_claim_signer', 'apply_creator_claim_signer_delay'):
    assert 'AdminWitness' not in signer[name][0], name
assert 'set_creator_claim_signer' not in signer
# Migrators defines no pause bits. Only init and activate_upgrade construct the package witness.
# Shared administration owns custody and versioning. Each public venue route checks the compiled
# version before doing anything else.
migrators_sources = ROOT / 'sui/launch/migrators/sources'
assert not (migrators_sources / 'package_admin.move').exists()
otw_fs = functions('migrators', 'blast_migrators')
assert set(otw_fs) == {'init', 'activate_upgrade'}, set(otw_fs)
assert otw_fs['init'][1] == 'package_version::new_publication_with_witness(otw, PackageWitness(), 0, ctx).keep(ctx);', otw_fs['init'][1]
for path in migrators_sources.rglob('*.move'):
    production = path.read_text().split('// === Test-Only Functions ===')[0]
    assert not re.search(r'\b(OperationalVersion|UpgradeCustody|DelayedAction|operational_version|upgrade_custody)\b', production), path
    uses = production.replace('public struct PackageWitness() has drop;', '').count('PackageWitness()')
    assert uses == (2 if path.stem == 'blast_migrators' else 0), path
for venue in ('bluefin', 'cetus'):
    routes = [row for row in facts('migrators', venue) if row[0] == 'FN' and (row[2] == 'public' or row[3] == '1') and row[5] == '0']
    assert sorted(row[1] for row in routes) == [
        'buyback_and_burn', 'collect_fees', 'collect_reward', 'compound_auto_lp', 'compound_auto_lp_restricted', 'migrate', 'prepare', 'readiness',
        'settle_and_apply_fee_split',
    ], (venue, routes)
    for row in routes:
        require(row[8], 'migrators_version: &PackageVersion<BLAST_MIGRATORS>')
        assert row[9].startswith('migrators_version.assert_current(constants::version!());'), (venue, row[1])
print('Per-operation delays, no bypass, delayed signer admission, and publication custody: OK')

# Partner share and cap wait one fixed seven-day delay: PartnerAdmin proposes or cancels, anyone
# applies, payments read the applied share with no Clock, and nothing can change the delay.
partners_source = module_path('partners', 'blast_partners').read_text()
partners_production = partners_source.split('// === Test-Only Functions ===')[0]
require(partners_source, 'share_bps: Delayed<ShareKey, u64>,', 'cap_id: Delayed<CapKey, ID>,',
        'public struct ShareKey() has copy, drop, store;', 'public struct CapKey() has copy, drop, store;',
        'const PARTNER_CHANGE_DELAY_MS: u64 = 7 * 24 * 60 * 60 * 1_000;')
for forbidden in (r'\bschedule_delay\b', r'\bdelayed::schedule\b', r'\bapply_delay\b',
                  r'\bcancel_delay\b', r'\bTimelocked\b', r'\bblast_fun_timelock\b'):
    assert not re.search(forbidden, partners_production), ('blast_partners', forbidden)
assert 'timelock' not in (ROOT / 'sui/launch/partners/Move.toml').read_text()
partner_fs = functions('partners', 'blast_partners')
require(partner_fs['new'][1], 'delayed::new(ShareKey(), &id, share_bps, PARTNER_CHANGE_DELAY_MS)',
        # No cap manages a partner until the nominated holder confirms one, so the term starts on the
        # zero ID under a zero delay. Version one's `set_recipient` reads the same field.
        'delayed::new(CapKey(), &id, object::id_from_address(@0x0), 0)')
signature, body = partner_fs['schedule_share']
require(signature, '_: &AdminWitness<PartnerAdmin>', 'clock: &Clock')
assert 'delay_ms' not in signature
require(body, 'self.share_bps.schedule_value(')
# Only the confirmation, signed by the nominated holder with the cap itself, reaches the cap term. The
# first one installs the fixed delay; it is the module's one call that names a delay.
cap_schedule = 'self.cap_id.schedule(cap_id, PARTNER_CHANGE_DELAY_MS, clock);'
assert re.findall(r'[\w.]+\.schedule\([^;]*;', partners_production) == [cap_schedule]
signature, body = partner_fs['confirm_cap']
require(signature, 'cap: &PartnerCap', 'clock: &Clock', 'ctx: &mut TxContext')
assert 'AdminWitness' not in signature
checks = ('assert!(cap.id.to_inner() == cap_id,', 'assert!(ctx.sender() == holder,',
          'dynamic_field::remove(&mut self.id, CapNominationKey())', 'if (self.awaits_first_cap())',
          cap_schedule, 'self.cap_id.schedule_value(cap_id, clock)')
require(body, *checks)
assert [body.index(check) for check in checks] == sorted(body.index(check) for check in checks)
assert partners_production.count('self.cap_id.schedule_value(') == 1
for name in ('register', 'schedule_cap'):
    assert partner_fs[name][1].strip() == 'abort blast_partners::errors::deprecated_function!()', name
for name in ('register', 'register_with_holder', 'schedule_cap', 'nominate_cap'):
    signature, body = partner_fs[name]
    require(signature, '&AdminWitness<PartnerAdmin>')
    assert 'delayed::' not in body and 'self.cap_id.schedule' not in body, name
for field, store in (('share', 'share_bps'), ('cap', 'cap_id')):
    signature, body = partner_fs[f'apply_{field}']
    assert 'AdminWitness' not in signature, field
    require(signature, 'clock: &Clock')
    require(body, f'self.{store}.apply(clock)')
    signature, body = partner_fs[f'cancel_{field}']
    require(signature, '_: &AdminWitness<PartnerAdmin>')
    require(body, f'self.{store}.cancel()')
for name in ('pay', 'credit_partner', 'set_recipient', 'register', 'register_with_holder'):
    assert 'Clock' not in partner_fs[name][0], name
require(partner_fs['pay'][1], 'self.share_bps.value()')
require(partner_fs['set_recipient'][1], 'self.cap_id.value()')
assert not any(name.startswith('set_') and name != 'set_recipient' for name in partner_fs)
print('Partner fixed delay, permissionless application, and Clock-free payment: OK')
