"""Exercise rollback when publishing the SketchUp loader fails."""

from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from install_local import EXTENSION, LOADER, install


class InstallerTest(unittest.TestCase):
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


if __name__ == "__main__":
    unittest.main()
