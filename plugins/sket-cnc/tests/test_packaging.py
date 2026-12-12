"""Focused release-packaging regression checks for Sket CNC."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
import tomllib
from pathlib import Path
from zipfile import ZipFile

SCRIPT_DIR = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPT_DIR))

import build_rbz
import package_plugin


def valid_pe32_plus() -> bytes:
    pe_offset = 0x80
    optional_header_size = 0xF0
    image = bytearray(pe_offset + 24 + optional_header_size)
    image[:2] = b"MZ"
    image[0x3C : 0x40] = pe_offset.to_bytes(4, "little")
    image[pe_offset : pe_offset + 4] = b"PE\0\0"
    image[pe_offset + 4 : pe_offset + 6] = package_plugin.PE_MACHINE_AMD64.to_bytes(2, "little")
    image[pe_offset + 20 : pe_offset + 22] = optional_header_size.to_bytes(2, "little")
    optional_header = pe_offset + 24
    image[optional_header : optional_header + 2] = package_plugin.PE_MAGIC_PE32_PLUS.to_bytes(2, "little")
    return bytes(image)


class PackagingTests(unittest.TestCase):
    def test_release_profile_has_required_hardening(self) -> None:
        manifest = SCRIPT_DIR.parent / "native" / "backend" / "Cargo.toml"
        with manifest.open("rb") as source:
            release = tomllib.load(source)["profile"]["release"]
        self.assertIs(release["overflow-checks"], True)
        self.assertEqual(release["panic"], "abort")
        self.assertEqual(release["lto"], "thin")

    def test_worker_accepts_x64_pe32_plus_and_rejects_mz_only(self) -> None:
        package_plugin._validate_windows_x64_pe32_plus(valid_pe32_plus())
        with self.assertRaisesRegex(ValueError, "header PE"):
            package_plugin._validate_windows_x64_pe32_plus(b"MZ" + bytes(80))

    def test_worker_rejects_wrong_machine_and_pe_magic(self) -> None:
        wrong_machine = bytearray(valid_pe32_plus())
        wrong_machine[0x84:0x86] = (0x014C).to_bytes(2, "little")
        with self.assertRaisesRegex(ValueError, "x64"):
            package_plugin._validate_windows_x64_pe32_plus(bytes(wrong_machine))

        wrong_magic = bytearray(valid_pe32_plus())
        wrong_magic[0x98:0x9A] = (0x010B).to_bytes(2, "little")
        with self.assertRaisesRegex(ValueError, r"PE32\+"):
            package_plugin._validate_windows_x64_pe32_plus(bytes(wrong_magic))

    def test_worker_build_adds_remap_flag_without_losing_encoded_flags(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            crate = Path(directory) / "crate with spaces"
            environment, options = package_plugin._cargo_build_environment(
                crate,
                {"CARGO_ENCODED_RUSTFLAGS": "--cfg\x1ffeature=local"},
            )

        flags = environment["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")
        self.assertEqual(options, [])
        self.assertEqual(flags[:2], ["--cfg", "feature=local"])
        self.assertEqual(flags[2], "--remap-path-prefix")
        self.assertTrue(flags[3].endswith("crate with spaces=."))

    def test_worker_remap_config_covers_windows_and_relative_separators(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            crate = Path(directory) / "crate"
            environment, options = package_plugin._cargo_build_environment(crate, {})

        self.assertEqual(environment, {})
        self.assertEqual(options[0], "--config")
        remap_args = json.loads(options[1].split("=", 1)[1])
        self.assertEqual(remap_args[0], "--remap-path-prefix")
        remaps = remap_args[1::2]
        self.assertIn("native/backend=.", remaps)
        self.assertIn("./native/backend=.", remaps)
        self.assertIn(".\\native\\backend=.", remaps)
        self.assertTrue(any(prefix.endswith("/crate=.") or prefix.endswith("\\crate=.") for prefix in remaps))

    def test_rbz_bytes_and_member_order_are_independent_of_mapping_order(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            first = Path(directory) / "first.rbz"
            second = Path(directory) / "second.rbz"
            first_members = {"z/file.txt": b"last", "a/file.txt": b"first"}
            second_members = dict(reversed(list(first_members.items())))

            first_hash = build_rbz.build(first, first_members)
            second_hash = build_rbz.build(second, second_members)

            self.assertEqual(first_hash, second_hash)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            with ZipFile(first) as archive:
                self.assertEqual(archive.namelist(), ["a/file.txt", "z/file.txt"])
                self.assertIsNone(archive.testzip())


if __name__ == "__main__":
    unittest.main()
