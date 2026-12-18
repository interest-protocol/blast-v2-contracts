"""Verify a directly held PartnerCap on Sui mainnet before submitting its ID."""

import argparse
import json
from pathlib import Path
import re
import tomllib
from urllib.request import Request, urlopen

PUBLICATION = Path(__file__).resolve().parents[1] / "sui/launch/partners/Published.toml"
MAINNET = "4btiuiMPvEENsttpZC7CZ53DruC3MAgfznDbASZ7DR6S"
ENDPOINT = "https://graphql.mainnet.sui.io/graphql"
QUERY = """
query PartnerCap($id: SuiAddress!) {
  chainIdentifier
  object(address: $id) {
    address version
    owner { __typename ... on AddressOwner { address { address } } }
    asMoveObject { contents { type { repr } } }
  }
}
"""


def address(value):
    if not re.fullmatch(r"0x[0-9a-fA-F]{1,64}", value) or int(value, 16) == 0:
        raise ValueError("expected a nonzero Sui address")
    return f"0x{int(value, 16):064x}"


def cap_type():
    with PUBLICATION.open("rb") as file:
        origin = tomllib.load(file)["published"]["mainnet"]["original-id"]
    return f"{address(origin)}::blast_partners::PartnerCap"


def verify(response, cap, expected_owner):
    if response.get("errors") or response["data"]["chainIdentifier"] != MAINNET:
        raise ValueError("mainnet query failed or chain mismatch")
    obj = response["data"]["object"]
    if not obj or obj["address"] != cap or not obj.get("asMoveObject"):
        raise ValueError("no live Move object at the proposed ID")
    if obj["asMoveObject"]["contents"]["type"]["repr"] != cap_type():
        raise ValueError("object is not the published Blast PartnerCap type")
    owner = obj["owner"]
    if not owner or owner["__typename"] != "AddressOwner":
        raise ValueError("cap must be directly address-owned")
    if owner["address"]["address"] != expected_owner:
        raise ValueError("cap owner differs from the expected managing address")
    return obj["version"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cap_id", type=address)
    parser.add_argument("expected_owner", type=address)
    args = parser.parse_args()
    body = json.dumps({"query": QUERY, "variables": {"id": args.cap_id}}).encode()
    request = Request(ENDPOINT, data=body, headers={"Content-Type": "application/json"})
    try:
        with urlopen(request, timeout=15) as result:
            version = verify(json.load(result), args.cap_id, args.expected_owner)
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"PartnerCap verification failed: {error}\n")
    print(f"Verified mainnet PartnerCap {args.cap_id} at version {version} owned by {args.expected_owner}")


if __name__ == "__main__":
    main()
