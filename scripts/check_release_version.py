"""Refuse a release whose bytecode compiles the wrong package version.

Run before scheduling and again before committing. A build that repeats the live
number could already serve after commit. A repair may skip an unactivated version.
Use a fresh number above the live version that no committed build compiles.

  upgrade <package>              require a fresh compiled version, higher than the live one but not
                                 past the next unused number or 100 above the live
                                 one, and an activation call
  upgrade <package> --scheduled  and the digest scheduled on mainnet must be this build's
  upgrade <package> --relink LIVE=NEXT
                                 the digest this build will have once the dependency at LIVE is
                                 upgraded to NEXT
  package-id <digest>            the NEXT a fixed, unsigned upgrade transaction will create
  publish <package>              a fresh build must compile version 1, where `wrap` starts the counter
  wrap <package> --package-id ID --upgrade-cap ID --publication ID
                                 the published bytecode, native cap and package witness must match

Needs Python 3.11+ and the pinned Sui CLI. Reads mainnet; sends nothing.
"""

import argparse
import base64
from hashlib import blake2b
import json
from pathlib import Path
import re
import subprocess
import tempfile
import tomllib
from urllib.request import Request, urlopen

from check_partner_cap import ENDPOINT, MAINNET, address

ROOT = Path(__file__).resolve().parents[1]
RECORDS = ROOT / "deployments/sui/mainnet"
ADMIN = "sui/governance/admin"
PACKAGES = {
    "launchpad": "sui/launch/launchpad",
    "presale": "sui/launch/presale",
    "vault": "sui/launch/vault",
    "migrators": "sui/launch/migrators",
    "blast_sui": "sui/defi/blast_sui",
    "orders": "sui/utilities/orders",
}
BASE58 = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"
FRESH_VERSION = 1
MAX_VERSION_STEP = 100  # blast_admin::package_version refuses a larger activation
COMPATIBLE = 0
GATE = re.compile(r"\bCall (?:\w+::)*\w*package_(?:version::assert_current|admin::activate_upgrade)<")
ACTIVATION = re.compile(r"\bCall (?:\w+::)*\w*package_admin::activate_upgrade<")
LITERAL = re.compile(r"\bLdU64\((\d+)\)")
OBJECTS = """
query Objects($keys: [ObjectKey!]!) {
  chainIdentifier
  multiGetObjects(keys: $keys) {
    address
    owner { __typename }
    asMoveObject { contents { type { repr } json } }
  }
}
"""
MODULES = """
query Modules($id: SuiAddress!) {
  chainIdentifier
  package(address: $id) {
    version
    modules(first: 50) { pageInfo { hasNextPage } nodes { name bytes } }
  }
}
"""


HISTORY = """
query History($id: SuiAddress!) {
  chainIdentifier
  packageVersions(address: $id, first: 50) { pageInfo { hasNextPage } nodes { address version } }
}
"""


def compiled_version(listings):
    """The one version every gate compiles, from the packages' disassembled modules."""
    versions = set()
    for listing in listings:
        lines = listing.splitlines()
        for index, line in enumerate(lines):
            if GATE.search(line):
                literal = LITERAL.search(lines[index - 1])
                if not literal:
                    raise ValueError("a version gate does not compare a compiled constant")
                versions.add(int(literal[1]))
    if not versions:
        raise ValueError("no version gate found in the bytecode")
    if len(versions) > 1:
        raise ValueError(f"gates compile different versions: {sorted(versions)}")
    return versions.pop()


def check_upgrade(compiled, stored, committed):
    """`committed` maps each committed package ID to the version it compiles."""
    if compiled <= stored:
        raise ValueError(
            f"the build compiles version {compiled}, but the live counter is {stored}. "
            "Set constants::version!() to a higher unused version and rebuild"
        )
    for package_id, used in committed.items():
        if used == compiled:
            raise ValueError(f"{package_id} already compiles version {compiled}: use a number no committed build has")
    following = max(stored, *committed.values()) + 1
    if compiled > following:
        raise ValueError(f"the build compiles version {compiled}, but the next unused version is {following}")
    if compiled - stored > MAX_VERSION_STEP:
        raise ValueError(
            f"the build compiles version {compiled}, more than {MAX_VERSION_STEP} above the live "
            f"counter {stored}: activation would abort"
        )


def check_activation(listings):
    """An upgrade that cannot call `activate_upgrade` would install and never take over."""
    if not any(ACTIVATION.search(listing) for listing in listings):
        raise ValueError("the build never calls package_admin::activate_upgrade, so it can never go live")


def check_fresh(compiled):
    if compiled != FRESH_VERSION:
        raise ValueError(
            f"the bytecode compiles version {compiled}, but wrap starts the counter at "
            f"{FRESH_VERSION}: a fresh publication must compile {FRESH_VERSION}"
        )


def scheduled_digest(package_admin):
    """The pending upgrade's digest, or None. Refuses a pending action of another kind."""
    pending = package_admin["upgrade"]["pending"]
    if pending is None:
        return None
    action = pending["value"]
    if action["@variant"] != "Action" or action["pos0"]["@variant"] != "Upgrade":
        raise ValueError("the pending action is not an upgrade")
    return base64.b64decode(action["pos0"]["pos0"])


def package_digest(modules, dependencies):
    """Sui's digest of a package: it covers the exact dependency IDs as well as the bytecode."""
    parts = [blake2b(module, digest_size=32).digest() for module in modules]
    parts += [bytes.fromhex(dependency[2:]) for dependency in dependencies]
    return blake2b(b"".join(sorted(parts)), digest_size=32).digest()


def upgraded_package_id(transaction_digest):
    """The package ID an upgrade transaction creates before any other object. Not for a publish."""
    number = 0
    for character in transaction_digest:
        number = number * 58 + BASE58.index(character)
    # Sui hashes the regular-object scope, the transaction digest and the creation index, zero.
    preimage = b"\xf1" + number.to_bytes(32) + (0).to_bytes(8, "little")
    return f"0x{blake2b(preimage, digest_size=32).hexdigest()}"


def relink(modules, dependencies, digest, replacements):
    """The dependencies and digest after each live dependency ID is replaced by its next one."""
    if package_digest(modules, dependencies) != digest:
        raise ValueError("cannot reproduce the CLI's digest, so it cannot be predicted")
    for live, following in replacements:
        if live not in dependencies:
            raise ValueError(f"the build does not link {live}")
        dependencies = [following if item == live else item for item in dependencies]
    return dependencies, package_digest(modules, dependencies)


def replacement(value):
    live, _, following = value.partition("=")
    return address(live), address(following)


def check_scheduled(pending, built):
    if pending is None:
        raise ValueError("no upgrade is scheduled")
    if pending != built:
        raise ValueError(
            f"the scheduled digest {pending.hex()} is not this build's {built.hex()}: cancel it, or "
            "check out the exact source that was scheduled"
        )


def contents(response, wanted):
    """Each wanted object's fields, after checking its chain, ID, type and ownership."""
    if response.get("errors") or response["data"]["chainIdentifier"] != MAINNET:
        raise ValueError("mainnet query failed or chain mismatch")
    found = {obj["address"]: obj for obj in response["data"]["multiGetObjects"] if obj}
    fields = []
    for object_id, type_pattern, owners in wanted:
        obj = found.get(object_id)
        if not obj or not obj.get("asMoveObject"):
            raise ValueError(f"no live Move object at {object_id}")
        move = obj["asMoveObject"]["contents"]
        if not re.fullmatch(type_pattern, move["type"]["repr"]):
            raise ValueError(f"{object_id} is a {move['type']['repr']}, not the expected type")
        if obj["owner"]["__typename"] not in owners:
            raise ValueError(f"{object_id} is owned as {obj['owner']['__typename']}")
        fields.append(move["json"])
    return fields


def check_wrap(compiled, package_id, cap, publication):
    check_fresh(compiled)
    if address(cap["package"]) != package_id or int(cap["version"]) != 1:
        raise ValueError("the UpgradeCap is not this publication's original cap")
    if cap["policy"] != COMPATIBLE:
        raise ValueError("the UpgradeCap was narrowed: its policy must be compatible (0)")
    witness, publisher = publication["package_witness"], publication["publisher"]["package"]
    if address("0x" + publisher.removeprefix("0x")) != package_id:
        raise ValueError("the Publication belongs to another package")
    if address("0x" + witness.split("::")[0].removeprefix("0x")) != package_id:
        raise ValueError("the package witness is not a type of this package")


def origin(path):
    manifest = ROOT / path / "Published.toml"
    if not manifest.exists():
        raise ValueError(f"{path} has no Published.toml: an unpublished package uses publish")
    with manifest.open("rb") as file:
        return address(tomllib.load(file)["published"]["mainnet"]["original-id"])


def recorded_ids(original_id):
    """The PackageVersion and PackageAdmin IDs of the lineage's deployment record."""
    for path in sorted(RECORDS.glob("*.json")):
        record = json.loads(path.read_text())
        # A stack record lists its packages; a single-package record is the package itself.
        for package in (record, *record.get("packages", {}).values()):
            if package.get("packageId") == original_id and "packageVersionId" in package:
                return package["packageVersionId"], package["packageAdminId"]
    raise ValueError(f"no deployment record names the shared objects of {original_id}")


def run(*command):
    result = subprocess.run(command, capture_output=True, text=True, cwd=ROOT)
    if result.returncode:
        raise ValueError(f"{' '.join(map(str, command[:3]))} failed: {result.stderr[-600:]}")
    return result.stdout


def disassemble(modules):
    with tempfile.TemporaryDirectory() as directory:
        for index, module in enumerate(modules):
            path = Path(directory) / f"{index}.mv"
            path.write_bytes(module)
            yield run("sui", "move", "disassemble", path)


def build(path):
    """The release build's modules, dependency IDs and 32-byte package digest."""
    lock = ROOT / path / "Move.lock"
    before = lock.read_bytes() if lock.exists() else None
    try:
        output = run("sui", "move", "build", "--path", path, "--build-env", "mainnet",
                     "--dump-bytecode-as-base64")
    finally:
        if before is not None:
            lock.write_bytes(before)
    built = json.loads(output)
    modules = [base64.b64decode(module) for module in built["modules"]]
    return modules, built["dependencies"], bytes(built["digest"])


def query(text, variables):
    body = json.dumps({"query": text, "variables": variables}).encode()
    request = Request(ENDPOINT, data=body, headers={"Content-Type": "application/json"})
    with urlopen(request, timeout=30) as result:
        return json.load(result)


def read_objects(wanted):
    keys = [{"address": object_id} for object_id, _, _ in wanted]
    return contents(query(OBJECTS, {"keys": keys}), wanted)


def package_history(response):
    """Every committed package ID of the lineage with its native version, oldest first."""
    if response.get("errors") or response["data"]["chainIdentifier"] != MAINNET:
        raise ValueError("mainnet query failed or chain mismatch")
    versions = response["data"]["packageVersions"]
    history = [(node["address"], node["version"]) for node in versions["nodes"]]
    if versions["pageInfo"]["hasNextPage"] or [version for _, version in history] != list(range(1, len(history) + 1)):
        raise ValueError("cannot read every committed build of the package")
    if not history:
        raise ValueError("no committed build of the package")
    return history


def committed_versions(original_id):
    history = package_history(query(HISTORY, {"id": original_id}))
    return {package_id: compiled_version(disassemble(published_modules(package_id, version)))
            for package_id, version in history}


def published_modules(package_id, version=1):
    response = query(MODULES, {"id": package_id})
    if response.get("errors") or response["data"]["chainIdentifier"] != MAINNET:
        raise ValueError("mainnet query failed or chain mismatch")
    package = response["data"]["package"]
    if not package or package["version"] != version or package["modules"]["pageInfo"]["hasNextPage"]:
        raise ValueError(f"no build {version} with at most 50 modules at {package_id}")
    return [base64.b64decode(module["bytes"]) for module in package["modules"]["nodes"]]


def upgrade(args):
    path = PACKAGES[args.package]
    original_id, admin = origin(path), origin(ADMIN)
    version_id, admin_id = recorded_ids(original_id)
    typed = rf"{admin}::{{}}<{original_id}::\w+::\w+>"
    version, package_admin = read_objects([
        (version_id, typed.format("package_version::PackageVersion"), {"Shared"}),
        (admin_id, typed.format("package_admin::PackageAdmin"), {"Shared"}),
    ])
    modules, dependencies, digest = build(path)
    if args.relink:
        dependencies, digest = relink(modules, dependencies, digest, args.relink)
    listings = list(disassemble(modules))
    compiled, stored = compiled_version(listings), int(version["version"])
    committed = committed_versions(original_id)
    check_upgrade(compiled, stored, committed)
    check_activation(listings)
    if args.scheduled:
        check_scheduled(scheduled_digest(package_admin), digest)
    print(f"{args.package}: compiles version {compiled}; the live counter is {stored}")
    print("committed builds compile " + ", ".join(f"{used} ({at})" for at, used in committed.items()))
    print(f"digest 0x{digest.hex()}" + (" is the one scheduled" if args.scheduled else ""))
    print("links " + "\n      ".join(dependencies))


def publish(args):
    modules, dependencies, digest = build(PACKAGES[args.package])
    check_fresh(compiled_version(disassemble(modules)))
    print(f"{args.package}: compiles version {FRESH_VERSION}, ready for a fresh publication")
    print(f"digest 0x{digest.hex()}")
    print("links " + "\n      ".join(dependencies))


def wrap(args):
    publication_type = rf"{origin(ADMIN)}::package_version::Publication<{args.package_id}::\w+::\w+>"
    cap, publication = read_objects([
        (args.upgrade_cap, rf"{address('0x2')}::package::UpgradeCap", {"AddressOwner"}),
        (args.publication, publication_type, {"AddressOwner"}),
    ])
    compiled = compiled_version(disassemble(published_modules(args.package_id)))
    check_wrap(compiled, args.package_id, cap, publication)
    print(f"{args.package}: version {compiled}, compatible original cap, ready to wrap")
    print(f"package witness {publication['package_witness']}: confirm that the package constructs it")


def main():
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    commands = parser.add_subparsers(required=True)
    for name, action in (("upgrade", upgrade), ("publish", publish), ("wrap", wrap)):
        command = commands.add_parser(name)
        command.add_argument("package", choices=PACKAGES)
        command.set_defaults(action=action)
        if name == "upgrade":
            command.add_argument("--scheduled", action="store_true")
            command.add_argument("--relink", type=replacement, action="append", metavar="LIVE=NEXT")
        if name == "wrap":
            for option in ("--package-id", "--upgrade-cap", "--publication"):
                command.add_argument(option, type=address, required=True)
    command = commands.add_parser("package-id")
    command.add_argument("digest")
    command.set_defaults(action=lambda args: print(upgraded_package_id(args.digest)))
    args = parser.parse_args()
    try:
        args.action(args)
    except (OSError, OverflowError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Release refused: {error}\n")


if __name__ == "__main__":
    main()
