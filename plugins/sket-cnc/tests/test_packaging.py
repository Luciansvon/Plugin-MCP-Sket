"""Focused release-packaging regression checks for Sket CNC."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from zipfile import ZipFile

import tomllib

SCRIPT_DIR = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPT_DIR))

import build_rbz
import package_plugin


def valid_pe32_plus() -> bytes:
    pe_offset = 0x80
    optional_header_size = 0xF0
    section_table = pe_offset + 24 + optional_header_size
    image = bytearray(section_table + 40 + 4)
    image[:2] = b"MZ"
    image[0x3C : 0x40] = pe_offset.to_bytes(4, "little")
    image[pe_offset : pe_offset + 4] = b"PE\0\0"
    image[pe_offset + 4 : pe_offset + 6] = package_plugin.PE_MACHINE_AMD64.to_bytes(2, "little")
    image[pe_offset + 6 : pe_offset + 8] = (1).to_bytes(2, "little")
    image[pe_offset + 20 : pe_offset + 22] = optional_header_size.to_bytes(2, "little")
    image[pe_offset + 22 : pe_offset + 24] = package_plugin.PE_EXECUTABLE_IMAGE.to_bytes(2, "little")
    optional_header = pe_offset + 24
    image[optional_header : optional_header + 2] = package_plugin.PE_MAGIC_PE32_PLUS.to_bytes(2, "little")
    image[section_table + 16 : section_table + 20] = (4).to_bytes(4, "little")
    image[section_table + 20 : section_table + 24] = (section_table + 40).to_bytes(4, "little")
    return bytes(image)


def install_members() -> dict[str, bytes]:
    return {package_plugin.LOADER: b"new loader", f"{package_plugin.PLUGIN_ID}/main.rb": b"new plugin"}


class PackagingTests(unittest.TestCase):
    def test_quoted_windows_flags(self):
        env, _ = package_plugin._cargo_build_environment(SCRIPT_DIR, {
            'RUSTFLAGS': r'-C linker="C:\Build Tools\link.exe" -C opt-level=2'
        })
        self.assertEqual(env["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")[:4],
                         ["-C", r"linker=C:\Build Tools\link.exe", "-C", "opt-level=2"])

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

    def test_worker_rejects_dll_non_executable_and_missing_or_truncated_sections(self) -> None:
        dll = bytearray(valid_pe32_plus())
        dll[0x96:0x98] = (package_plugin.PE_EXECUTABLE_IMAGE | package_plugin.PE_DLL).to_bytes(2, "little")
        with self.assertRaisesRegex(ValueError, "bukan DLL"):
            package_plugin._validate_windows_x64_pe32_plus(bytes(dll))

        non_executable = bytearray(valid_pe32_plus())
        non_executable[0x96:0x98] = (0).to_bytes(2, "little")
        with self.assertRaisesRegex(ValueError, "executable"):
            package_plugin._validate_windows_x64_pe32_plus(bytes(non_executable))

        no_sections = bytearray(valid_pe32_plus())
        no_sections[0x86:0x88] = (0).to_bytes(2, "little")
        with self.assertRaisesRegex(ValueError, "section"):
            package_plugin._validate_windows_x64_pe32_plus(bytes(no_sections))

        truncated = valid_pe32_plus()[:-1]
        with self.assertRaisesRegex(ValueError, "Data section"):
            package_plugin._validate_windows_x64_pe32_plus(truncated)

    def test_manifest_rejects_unsafe_names_and_case_collisions(self) -> None:
        bad_names = ["/absolute.txt", "C:/absolute.txt", "../escape.txt", "a/../escape.txt", "a\\b.txt", "a//b.txt", "CON/data.txt", "bad?.txt", "trailing."]
        for name in bad_names:
            with self.subTest(name=name), self.assertRaises(ValueError):
                package_plugin.validate_members({name: b"x"})
        with self.assertRaisesRegex(ValueError, "kapitalisasi"):
            package_plugin.validate_members({"Assets/tool.PNG": b"a", "assets/TOOL.png": b"b"})
        with self.assertRaisesRegex(ValueError, "root"):
            package_plugin.validate_members({"elsewhere/file.rb": b"x"}, allowed_roots={package_plugin.PLUGIN_ID})

    def test_manifest_rejects_control_characters_and_reserved_stems(self) -> None:
        for name in ("CON .rb", "nul.txt", "bad\x00.txt", "bad\x1f.txt", "bad\x7f.txt"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                package_plugin.validate_members({name: b"x"})

    def test_manifest_rejects_loader_children_and_bare_plugin_root(self) -> None:
        roots = {package_plugin.LOADER, package_plugin.PLUGIN_ID}
        for name in (f"{package_plugin.LOADER}/child.rb", package_plugin.PLUGIN_ID):
            with self.subTest(name=name), self.assertRaises(ValueError):
                package_plugin.validate_members({name: b"x"}, allowed_roots=roots)
        package_plugin.validate_members({
            package_plugin.LOADER: b"x",
            f"{package_plugin.PLUGIN_ID}/main.rb": b"x",
        }, allowed_roots=roots)

    def test_payload_collects_uppercase_asset_extensions_and_tool_catalog(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / "src"
            plugin = source / package_plugin.PLUGIN_ID
            plugin.mkdir(parents=True)
            (source / package_plugin.LOADER).write_text("VERSION = '1.2.3'\n", encoding="utf-8")
            (plugin / "main.rb").write_text("# main\n", encoding="utf-8")
            (plugin / "tool_catalog.json").write_text("{}\n", encoding="utf-8")
            (plugin / "ICON.PNG").write_bytes(b"png")
            (plugin / "bin").mkdir()
            (plugin / "bin" / "ignored.exe").write_bytes(b"exe")
            with patch.object(package_plugin, "ROOT", root), patch.object(package_plugin, "worker_bytes", return_value=valid_pe32_plus()):
                version, members = package_plugin.payload()
        self.assertEqual(version, "1.2.3")
        self.assertIn(f"{package_plugin.PLUGIN_ID}/tool_catalog.json", members)
        self.assertIn(f"{package_plugin.PLUGIN_ID}/ICON.PNG", members)
        self.assertNotIn(f"{package_plugin.PLUGIN_ID}/bin/ignored.exe", members)

    def test_worker_build_adds_remap_flag_without_losing_encoded_flags(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            crate = Path(directory) / "crate with spaces"
            environment, options = package_plugin._cargo_build_environment(
                crate,
                {"CARGO_ENCODED_RUSTFLAGS": "--cfg\x1ffeature=local"},
            )

        flags = environment["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")
        self.assertEqual(options, [])
        self.assertIn("link-arg=/Brepro",flags)
        self.assertEqual(flags[:2], ["--cfg", "feature=local"])
        self.assertEqual(flags[2], "--remap-path-prefix")
        self.assertTrue(flags[3].endswith("crate with spaces=."))

    def test_worker_treats_blank_home_variables_as_unset(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            crate = Path(directory) / "crate"
            _, options = package_plugin._cargo_build_environment(crate, {
                "HOME": directory,
                "CARGO_HOME": "",
                "RUSTUP_HOME": "   ",
            })
        self.assertEqual(options[0], "--config")
        remaps = json.loads(options[1].split("=", 1)[1])[1::2]
        self.assertFalse(any(value in {".=CARGO_HOME", ".=RUSTUP_HOME"} for value in remaps))
        self.assertTrue(any(value.endswith(".cargo=CARGO_HOME") for value in remaps))
        self.assertTrue(any(value.endswith(".rustup=RUSTUP_HOME") for value in remaps))

    def test_worker_preserves_existing_target_rustflags_from_config(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            crate = Path(directory) / "crate"
            config = crate / ".cargo" / "config.toml"
            config.parent.mkdir(parents=True)
            config.write_text(
                f'[target.{package_plugin.TARGET}]\nrustflags = ["-C", "debug-assertions=off"]\n',
                encoding="utf-8",
            )
            environment, options = package_plugin._cargo_build_environment(crate, {})
        self.assertEqual(environment, {})
        self.assertEqual(options[0], "--config")
        combined = json.loads(options[1].split("=", 1)[1])
        self.assertEqual(combined[:2], ["-C", "debug-assertions=off"])
        self.assertIn("--remap-path-prefix", combined)

    def test_worker_keeps_existing_cargo_build_rustflags(self) -> None:
        environment, options = package_plugin._cargo_build_environment(
            SCRIPT_DIR, {"CARGO_BUILD_RUSTFLAGS": "-C opt-level=2"}
        )
        self.assertEqual(options, [])
        self.assertEqual(environment["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")[:2], ["-C", "opt-level=2"])
        self.assertNotIn("CARGO_BUILD_RUSTFLAGS", environment)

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
        self.assertTrue(any(prefix.endswith(("/crate=.", "\\crate=.")) for prefix in remaps))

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

    def test_rbz_rejects_bad_members_before_creating_output_or_staging(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "space dir" / "bad.rbz"
            with self.assertRaises(ValueError):
                build_rbz.build(output, {"../escape": b"bad"})
            self.assertFalse(output.parent.exists())

    def test_install_refuses_stale_staging_directory(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / package_plugin.INSTALL_STAGE_NAME).mkdir()
            with self.assertRaisesRegex(ValueError, "Staging lama"):
                package_plugin.install(root, install_members())

    def test_install_rolls_back_partial_replacement(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / package_plugin.LOADER).write_bytes(b"old loader")
            old_plugin = root / package_plugin.PLUGIN_ID
            old_plugin.mkdir()
            (old_plugin / "main.rb").write_bytes(b"old plugin")
            original_replace = Path.replace

            def fail_loader_install(path: Path, target: Path) -> Path:
                if path == root / package_plugin.INSTALL_STAGE_NAME / "new" / package_plugin.LOADER:
                    raise OSError("injected install failure")
                return original_replace(path, target)

            with patch.object(Path, "replace", fail_loader_install), self.assertRaisesRegex(OSError, "injected"):
                package_plugin.install(root, install_members())
            self.assertEqual((root / package_plugin.LOADER).read_bytes(), b"old loader")
            self.assertEqual((root / package_plugin.PLUGIN_ID / "main.rb").read_bytes(), b"old plugin")
            self.assertFalse((root / package_plugin.INSTALL_STAGE_NAME).exists())

    def test_validate_members_rejects_folder_file_prefix_collision_s50k_45(self) -> None:
        with self.assertRaisesRegex(ValueError, "bentrok"):
            package_plugin.validate_members({"sket_cnc/sub": b"a", "sket_cnc/SUB/child.rb": b"b"})
        with self.assertRaisesRegex(ValueError, "bentrok"):
            package_plugin.validate_members({"sket_cnc/SUB/child.rb": b"b", "sket_cnc/sub": b"a"})

    def test_config_rustflags_string_quoted_build_and_target_env_s50k_46_47_48_58(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            crate_both = Path(directory) / "crate_both"
            config_both = crate_both / ".cargo" / "config.toml"
            config_both.parent.mkdir(parents=True)
            config_both.write_text(
                '[build]\nrustflags = \'-C linker="C:\\Build Tools\\link.exe"\'\n'
                f'[target.{package_plugin.TARGET}]\nrustflags = ["-C", "debug-assertions=off"]\n',
                encoding="utf-8",
            )
            env, options = package_plugin._cargo_build_environment(crate_both, {})
            self.assertEqual(env, {})
            self.assertEqual(options[0], "--config")
            target_only = json.loads(options[1].split("=", 1)[1])
            self.assertEqual(target_only[:2], ["-C", "debug-assertions=off"])
            self.assertNotIn(r"linker=C:\Build Tools\link.exe", target_only)

            crate_build_only = Path(directory) / "crate_build"
            config_build_only = crate_build_only / ".cargo" / "config.toml"
            config_build_only.parent.mkdir(parents=True)
            config_build_only.write_text(
                '[build]\nrustflags = \'-C linker="C:\\Build Tools\\link.exe"\'\n',
                encoding="utf-8",
            )
            _, build_options = package_plugin._cargo_build_environment(crate_build_only, {})
            build_flags = json.loads(build_options[1].split("=", 1)[1])
            self.assertEqual(build_flags[:2], ["-C", r"linker=C:\Build Tools\link.exe"])

        env_empty_rf, opts_empty_rf = package_plugin._cargo_build_environment(
            SCRIPT_DIR, {"RUSTFLAGS": "", "CARGO_BUILD_RUSTFLAGS": "-C opt-level=2"}
        )
        self.assertEqual(opts_empty_rf, [])
        self.assertEqual(env_empty_rf["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")[:2], ["-C", "opt-level=2"])

        target_var = f"CARGO_TARGET_{package_plugin.TARGET.upper().replace('-', '_')}_RUSTFLAGS"
        env_target, opts_target = package_plugin._cargo_build_environment(
            SCRIPT_DIR, {target_var: "-C opt-level=3"}
        )
        self.assertEqual(opts_target, [])
        self.assertEqual(env_target["CARGO_ENCODED_RUSTFLAGS"].split("\x1f")[:2], ["-C", "opt-level=3"])
        self.assertNotIn(target_var, env_target)

        _, opts_blank_home = package_plugin._cargo_build_environment(
            SCRIPT_DIR, {"USERPROFILE": "   ", "HOME": ""}
        )
        remaps = json.loads(opts_blank_home[1].split("=", 1)[1])[1::2]
        self.assertFalse(any(val.startswith((" ", ".cargo=", ".rustup=")) for val in remaps))

    def test_install_rejects_dangling_symlink_and_build_rbz_allowed_roots_s50k_49_59(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plugin_path = root / package_plugin.PLUGIN_ID
            original_is_symlink = Path.is_symlink

            def fake_is_symlink(path: Path) -> bool:
                return path == plugin_path or original_is_symlink(path)

            with patch.object(Path, "is_symlink", fake_is_symlink), self.assertRaisesRegex(ValueError, "tidak aman"):
                package_plugin.install(root, install_members())

            bad_rbz = root / "bad.rbz"
            with self.assertRaisesRegex(ValueError, "root"):
                build_rbz.build(bad_rbz, {"evil/file.txt": b"x"}, allowed_roots={package_plugin.LOADER, package_plugin.PLUGIN_ID})


if __name__ == "__main__":
    unittest.main()
