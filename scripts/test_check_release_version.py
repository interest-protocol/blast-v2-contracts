from argparse import Namespace
import base64
import unittest
from unittest.mock import patch

import check_release_version as release
from check_partner_cap import MAINNET, address
from check_release_version import (
    PACKAGES,
    ROOT,
    check_activation,
    check_fresh,
    check_scheduled,
    check_upgrade,
    check_wrap,
    compiled_version,
    contents,
    origin,
    package_digest,
    recorded_ids,
    relink,
    scheduled_digest,
    upgraded_package_id,
)


def listing(*versions, name="package_version"):
    return "\n".join(
        f"B0:\n\t0: MoveLoc[2](v#0#0: &PackageVersion<VAULT>)\n\t1: LdU64({version})\n"
        f"\t2: Call {name}::assert_current<VAULT>(&PackageVersion<VAULT>, u64)"
        for version in versions
    )


def package_admin(action):
    pending = action and {"value": action, "delay_ms": "172800000", "ready_at_ms": "1"}
    return {"upgrade": {"pending": pending}}


def upgrade_action(digest):
    encoded = base64.b64encode(digest).decode()
    return {"@variant": "Action", "pos0": {"@variant": "Upgrade", "pos0": encoded}}


class CompiledVersionTests(unittest.TestCase):
    def test_reads_the_constant_at_every_gate(self):
        self.assertEqual(compiled_version([listing(2, 2), "module 0x0.events {}", listing(2)]), 2)

    def test_ignores_other_constants_and_aliased_modules(self):
        noise = "\t0: LdU64(9)\n\t1: Call balance::split<SUI>(&mut Balance<SUI>, u64)\n"
        self.assertEqual(compiled_version([noise + listing(3, name="1package_version")]), 3)

    def test_refuses_gates_that_disagree(self):
        with self.assertRaisesRegex(ValueError, r"different versions: \[1, 2\]"):
            compiled_version([listing(2), listing(1)])

    def test_refuses_a_package_without_gates(self):
        with self.assertRaisesRegex(ValueError, "no version gate"):
            compiled_version(["module 0x0.events {}"])

    def test_refuses_a_version_the_caller_supplies(self):
        runtime = listing(2).replace("LdU64(2)", "CopyLoc[1](version#0#0: u64)")
        with self.assertRaisesRegex(ValueError, "compiled constant"):
            compiled_version([runtime])


    def test_reads_the_version_the_activation_passes(self):
        activation = listing(2).replace("package_version::assert_current", "package_admin::activate_upgrade")
        self.assertEqual(compiled_version([activation, listing(2)]), 2)
        check_activation([listing(2), activation])
        with self.assertRaisesRegex(ValueError, r"different versions: \[1, 2\]"):
            compiled_version([activation, listing(1)])

    def test_refuses_an_upgrade_that_cannot_activate(self):
        with self.assertRaisesRegex(ValueError, "can never go live"):
            check_activation([listing(2)])


class CounterTests(unittest.TestCase):
    def test_an_upgrade_compiles_the_next_version(self):
        check_upgrade(compiled=2, stored=1, committed={"0x1": 1})

    def test_refuses_a_lower_or_unchanged_version(self):
        for compiled in (1, 2):
            with self.subTest(compiled=compiled), self.assertRaisesRegex(ValueError, "higher unused version"):
                check_upgrade(compiled, stored=2, committed={"0x1": 1, "0x2": 2})

    def test_a_repair_can_skip_a_rejected_build(self):
        committed = {"0x1": 1, "0x2": 2}
        check_upgrade(compiled=3, stored=1, committed=committed)
        with self.assertRaisesRegex(ValueError, "0x2 already compiles version 2"):
            check_upgrade(compiled=2, stored=1, committed=committed)
        with self.assertRaisesRegex(ValueError, "higher unused version"):
            check_upgrade(compiled=3, stored=3, committed=committed)

    def test_refuses_a_jump_past_the_next_unused_version(self):
        for compiled in (4, 2**64 - 1):
            with self.subTest(compiled=compiled), self.assertRaisesRegex(ValueError, "next unused version is 3"):
                check_upgrade(compiled, stored=1, committed={"0x1": 1, "0x2": 2})

    def test_refuses_a_step_that_activation_would_refuse(self):
        check_upgrade(compiled=101, stored=1, committed={"0x1": 1, "0x2": 100})
        with self.assertRaisesRegex(ValueError, "more than 100 above the live counter 1"):
            check_upgrade(compiled=102, stored=1, committed={"0x1": 1, "0x2": 101})

    def test_the_history_must_be_complete(self):
        def response(*versions, more=False):
            nodes = [{"address": f"0x{version}", "version": version} for version in versions]
            return {"data": {"chainIdentifier": MAINNET,
                             "packageVersions": {"pageInfo": {"hasNextPage": more}, "nodes": nodes}}}

        self.assertEqual(release.package_history(response(1, 2)), [("0x1", 1), ("0x2", 2)])
        for partial in (response(2), response(1, 3), response(1, more=True)):
            with self.assertRaisesRegex(ValueError, "every committed build"):
                release.package_history(partial)
        with self.assertRaisesRegex(ValueError, "no committed build"):
            release.package_history(response())

    def test_a_fresh_publication_compiles_version_one(self):
        check_fresh(1)
        with self.assertRaisesRegex(ValueError, "compiles version 2, but wrap starts"):
            check_fresh(2)


class BlastSuiUpgradeTests(unittest.TestCase):
    def preflight(self, compiled, scheduled, digest=bytes(32)):
        args = Namespace(package="blast_sui", relink=None, scheduled=scheduled)
        admin = package_admin(upgrade_action(bytes(32)) if scheduled else None)
        activation = listing(compiled).replace("package_version::assert_current", "package_admin::activate_upgrade")
        with (
            patch.object(release, "origin", return_value="0x1"),
            patch.object(release, "recorded_ids", return_value=("0x2", "0x3")),
            patch.object(release, "read_objects", return_value=[{"version": "2"}, admin]),
            patch.object(release, "build", return_value=([], [], digest)),
            patch.object(release, "disassemble", return_value=[listing(compiled), activation]),
            patch.object(release, "committed_versions", return_value={"0x1": 1, "0x4": 2}),
            patch("builtins.print"),
        ):
            release.upgrade(args)

    def test_requires_a_bump_before_scheduling_and_before_commit(self):
        for scheduled in (False, True):
            with self.subTest(scheduled=scheduled):
                self.preflight(3, scheduled)
                for compiled in (1, 2):
                    with self.assertRaisesRegex(ValueError, "higher unused version"):
                        self.preflight(compiled, scheduled)

    def test_a_bump_does_not_replace_the_scheduled_digest_check(self):
        with self.assertRaisesRegex(ValueError, "digest"):
            self.preflight(3, True, digest=bytes(range(32)))


class ScheduledDigestTests(unittest.TestCase):
    def test_the_scheduled_digest_is_this_build(self):
        digest = bytes(range(32))
        check_scheduled(scheduled_digest(package_admin(upgrade_action(digest))), digest)

    def test_refuses_another_digest_or_none(self):
        with self.assertRaisesRegex(ValueError, "is not this build's"):
            check_scheduled(bytes(32), bytes(range(32)))
        with self.assertRaisesRegex(ValueError, "no upgrade is scheduled"):
            check_scheduled(scheduled_digest(package_admin(None)), bytes(32))

    def test_refuses_a_pending_delay_or_immutability(self):
        for action in (
            {"@variant": "Delay"},
            {"@variant": "Action", "pos0": {"@variant": "MakeImmutable"}},
        ):
            with self.assertRaisesRegex(ValueError, "not an upgrade"):
                scheduled_digest(package_admin(action))


class RelinkTests(unittest.TestCase):
    def setUp(self):
        self.modules = [b"one", b"two"]
        self.links = [address("0x1"), address("0xe9")]
        self.digest = package_digest(self.modules, self.links)

    def test_the_digest_covers_dependency_ids_in_any_order(self):
        self.assertEqual(self.digest, package_digest(self.modules[::-1], self.links[::-1]))
        links, digest = relink(self.modules, self.links, self.digest, [(address("0xe9"), address("0xea"))])
        self.assertEqual(links, [address("0x1"), address("0xea")])
        self.assertEqual(digest, package_digest(self.modules, links))
        self.assertNotEqual(digest, self.digest)

    def test_an_upgrade_package_id_follows_from_the_transaction_digest(self):
        # A mainnet upgrade of a venue package that the migrators link.
        self.assertEqual(
            upgraded_package_id("Gw3d3xwyJtgQ2Qf9GKUnJAwhyiRNGDZwyTMzWbFU8kk5"),
            "0x48dcc51091e692a0c8a64930fc839fb5a8e58de3590c084a8322b9cd34754c36",
        )

    def test_refuses_an_unlinked_dependency_or_an_unknown_digest(self):
        with self.assertRaisesRegex(ValueError, "does not link"):
            relink(self.modules, self.links, self.digest, [(address("0xbb"), address("0xea"))])
        with self.assertRaisesRegex(ValueError, "cannot reproduce"):
            relink(self.modules, self.links, bytes(32), [])


class LiveObjectTests(unittest.TestCase):
    def setUp(self):
        self.id = address("0x12")
        self.object = {
            "address": self.id,
            "owner": {"__typename": "Shared"},
            "asMoveObject": {"contents": {"type": {"repr": "0xa::m::T<0xb::n::N>"}, "json": {"version": "1"}}},
        }
        self.response = {"data": {"chainIdentifier": MAINNET, "multiGetObjects": [self.object]}}
        self.wanted = [(self.id, r"0xa::m::T<0xb::\w+::\w+>", {"Shared"})]

    def test_returns_the_fields(self):
        self.assertEqual(contents(self.response, self.wanted), [{"version": "1"}])

    def test_refuses_another_package_owner_or_missing_object(self):
        for wanted in (
            [(self.id, r"0xa::m::T<0xc::\w+::\w+>", {"Shared"})],
            [(self.id, self.wanted[0][1], {"AddressOwner"})],
            [(address("0x13"), self.wanted[0][1], {"Shared"})],
        ):
            with self.assertRaises(ValueError):
                contents(self.response, wanted)

    def test_refuses_partial_data_or_another_chain(self):
        for change in ({"errors": [{"message": "partial"}]}, {"data": {"chainIdentifier": "testnet"}}):
            with self.assertRaisesRegex(ValueError, "chain mismatch"):
                contents(self.response | change, self.wanted)


class WrapTests(unittest.TestCase):
    def setUp(self):
        self.package = address("0xabc")
        self.cap = {"package": self.package, "version": "1", "policy": 0}
        self.publication = {
            "publisher": {"package": self.package[2:]},
            "package_witness": f"{self.package[2:]}::m::PackageWitness",
        }

    def check(self, compiled=1):
        check_wrap(compiled, self.package, self.cap, self.publication)

    def test_a_matching_publication(self):
        self.check()

    def test_refuses_a_later_compiled_version(self):
        with self.assertRaisesRegex(ValueError, "must compile 1"):
            self.check(compiled=2)

    def test_refuses_a_narrowed_used_or_foreign_cap(self):
        for change in ({"policy": 128}, {"version": "2"}, {"package": address("0xdef")}):
            with self.subTest(change), self.assertRaisesRegex(ValueError, "UpgradeCap"):
                check_wrap(1, self.package, self.cap | change, self.publication)

    def test_refuses_a_foreign_publication_or_witness(self):
        foreign = address("0xdef")[2:]
        for change in ({"publisher": {"package": foreign}}, {"package_witness": f"{foreign}::m::W"}):
            with self.subTest(change), self.assertRaises(ValueError):
                check_wrap(1, self.package, self.cap, self.publication | change)


class RepositoryTests(unittest.TestCase):
    def test_every_published_package_has_recorded_shared_objects(self):
        for path in PACKAGES.values():
            if (ROOT / path / "Published.toml").exists():
                self.assertEqual(len(set(recorded_ids(origin(path)))), 2)

    def test_an_unpublished_package_cannot_be_upgraded(self):
        with patch.object(release, "ROOT", ROOT / "missing"):
            with self.assertRaisesRegex(ValueError, "no Published.toml"):
                origin("sui/defi/blast_sui")
