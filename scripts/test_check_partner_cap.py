import unittest

from check_partner_cap import MAINNET, address, cap_type, verify


class PartnerCapTests(unittest.TestCase):
    def setUp(self):
        self.cap = address("0x123")
        self.owner = address("0xab")
        self.obj = {
            "address": self.cap,
            "version": 42,
            "owner": {"__typename": "AddressOwner", "address": {"address": self.owner}},
            "asMoveObject": {"contents": {"type": {"repr": cap_type()}}},
        }
        self.data = {"chainIdentifier": MAINNET, "object": self.obj}
        self.response = {"data": self.data}

    def test_exact_cap_and_owner(self):
        self.assertEqual(verify(self.response, self.cap, self.owner), 42)

    def test_wrong_owner_or_object(self):
        for cap, owner in [(self.owner, self.owner), (self.cap, self.cap)]:
            with self.assertRaises(ValueError):
                verify(self.response, cap, owner)

    def test_wrong_package(self):
        self.obj["asMoveObject"]["contents"]["type"]["repr"] = "0x1::blast_partners::PartnerCap"
        with self.assertRaises(ValueError):
            verify(self.response, self.cap, self.owner)

    def test_unavailable_cap(self):
        for owner in [None, {"__typename": "Shared"}, {"__typename": "ObjectOwner"}]:
            self.obj["owner"] = owner
            with self.assertRaises(ValueError):
                verify(self.response, self.cap, self.owner)
        self.data["object"] = None
        with self.assertRaises(ValueError):
            verify(self.response, self.cap, self.owner)

    def test_partial_response_or_wrong_chain(self):
        self.response["errors"] = [{"message": "partial data"}]
        with self.assertRaises(ValueError):
            verify(self.response, self.cap, self.owner)
        del self.response["errors"]
        self.data["chainIdentifier"] = "testnet"
        with self.assertRaises(ValueError):
            verify(self.response, self.cap, self.owner)

    def test_invalid_inputs(self):
        for value in ["0x0", "0x", "0xg", "0x" + "1" * 65]:
            with self.assertRaises(ValueError):
                address(value)
