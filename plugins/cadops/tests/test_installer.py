"""Verify RBZ packaging and atomic rollback behavior of install_local.py."""

from hashlib import sha256
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile


SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))
from build_rbz import MEMBERS, SOURCE_MEMBERS, TARGET, WORKER_BIN_MEMBER, WORKER_MANIFEST_MEMBER, build, read_sources
from install_local import EXTENSION, LOADER, install


class InstallerAndPackagingTest(unittest.TestCase):
    def test_build_rbz_contains_all_verified_members_and_worker(self):
        ruby_only = read_sources(include_worker=False)
        self.assertEqual(set(ruby_only.keys()), set(SOURCE_MEMBERS))

        contents = read_sources(include_worker=True)
        self.assertEqual(set(contents.keys()), set(MEMBERS))
        self.assertTrue(contents[WORKER_BIN_MEMBER].startswith(b"MZ"))
        manifest = json.loads(contents[WORKER_MANIFEST_MEMBER].decode("utf-8"))
        self.assertEqual(manifest["schema_version"], 1)
        self.assertEqual(manifest["target"], TARGET)
        self.assertEqual(manifest["sha256"], sha256(contents[WORKER_BIN_MEMBER]).hexdigest())

        with TemporaryDirectory() as tmp:
            out = Path(tmp) / "CadOps-Studio-test.rbz"
            digest = build(out, contents)
            self.assertEqual(len(digest), 64)
            with ZipFile(out) as archive:
                self.assertEqual(archive.namelist(), list(MEMBERS))
                self.assertIsNone(archive.testzip())

    def test_failed_loader_replacement_restores_complete_old_package(self):
        with TemporaryDirectory() as target:
            root = Path(target).resolve()
            main = f"{EXTENSION}/main.rb"
            (root / EXTENSION).mkdir()
            (root / LOADER).write_bytes(b"old loader")
            (root / main).write_bytes(b"old main")
            source = {LOADER: b"new loader", main: b"new main"}
            replace = Path.replace

            def fail_on_publish(path, destination):
                if path.parent.name == "new" and path.name == LOADER:
                    raise OSError("simulated loader publish failure")
                return replace(path, destination)

            with patch.object(Path, "replace", fail_on_publish):
                with self.assertRaisesRegex(OSError, "simulated"):
                    install(root, source)

            self.assertEqual((root / LOADER).read_bytes(), b"old loader")
            self.assertEqual((root / main).read_bytes(), b"old main")
            self.assertEqual({entry.name for entry in root.iterdir()}, {LOADER, EXTENSION})

            install(root, source)
            self.assertEqual((root / LOADER).read_bytes(), b"new loader")
            self.assertEqual((root / main).read_bytes(), b"new main")

    def test_installed_package_enables_ruby_boolean_kernel(self):
        ruby = shutil.which("ruby")
        if not ruby:
            self.skipTest("ruby not found on PATH")
        contents = read_sources(include_worker=True)
        manifest = json.loads(contents[WORKER_MANIFEST_MEMBER].decode("utf-8"))
        with TemporaryDirectory() as target:
            root = install(Path(target), contents)
            kernel_rb = root / EXTENSION / "core" / "boolean_kernel.rb"
            probe = (
                f"require {str(kernel_rb)!r}; "
                "caps = Bima::CadOps::Core::BooleanKernel.capabilities; "
                "raise caps.inspect unless caps['available'] && caps['sha256'] == "
                f"{manifest['sha256']!r}"
            )
            subprocess.run([ruby, "-e", probe], check=True)


if __name__ == "__main__":
    unittest.main()
