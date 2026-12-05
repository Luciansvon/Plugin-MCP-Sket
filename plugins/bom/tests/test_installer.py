from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from install_local import install  # noqa: E402


class InstallerTest(unittest.TestCase):
    def test_failed_upgrade_restores_previous_files(self):
        loader = "bima_furniture_bom.rb"
        main = "bima_furniture_bom/main.rb"
        panel = "bima_furniture_bom/panel.js"
        contents = {loader: b"new loader", main: b"new main", panel: b"new panel"}
        with TemporaryDirectory() as directory:
            root = Path(directory)
            (root / main).parent.mkdir()
            (root / loader).write_bytes(b"old loader")
            (root / main).write_bytes(b"old main")
            real_replace = Path.replace

            def failed_replace(source, destination):
                if destination.name == loader and source.name.startswith("new-"):
                    raise PermissionError("SketchUp locks the loader")
                return real_replace(source, destination)

            with patch.object(Path, "replace", failed_replace):
                with self.assertRaises(PermissionError):
                    install(root, contents)
            self.assertEqual(b"old loader", (root / loader).read_bytes())
            self.assertEqual(b"old main", (root / main).read_bytes())
            self.assertFalse((root / panel).exists())


if __name__ == "__main__":
    unittest.main()
