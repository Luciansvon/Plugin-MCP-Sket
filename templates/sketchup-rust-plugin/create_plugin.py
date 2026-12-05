"""Create a standalone SketchUp Rust plugin beside the ecosystem Hub."""

import argparse
import json
import re
from pathlib import Path
from tempfile import TemporaryDirectory

TEMPLATE = Path(__file__).resolve().parent / "scaffold"
DEFAULT_WORKSPACE = TEMPLATE.parents[2] / "plugins"
PLUGIN_ID = re.compile(r"[a-z][a-z0-9]*(?:_[a-z0-9]+)*")
RESERVED = re.compile(r"hub|con|prn|aux|nul|com[0-9]|lpt[0-9]", re.IGNORECASE)
TOKEN = re.compile(r"__PLUGIN_ID__|__RUBY_NAMESPACE__|__DISPLAY_NAME_LITERAL__")


def create(workspace: Path, slug: str, name: str) -> Path:
    if not 2 <= len(slug) <= 41 or not PLUGIN_ID.fullmatch(slug) or RESERVED.fullmatch(slug):
        raise ValueError("ID harus 2–41 karakter, diawali huruf kecil, dan memakai angka atau _ bila perlu.")
    name = name.strip()
    if not name or len(name) > 80 or not name.isprintable():
        raise ValueError("Nama plugin harus 1–80 karakter yang dapat ditampilkan.")
    root = workspace.resolve(strict=True)
    if not root.is_dir():
        raise ValueError("Workspace harus berupa direktori.")
    folder = slug.replace("_", "-")
    output = root / folder
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"Folder sudah ada: {output}")

    values = {
        "__PLUGIN_ID__": slug,
        "__RUBY_NAMESPACE__": f"BimaPlugin_{slug}",
        "__DISPLAY_NAME_LITERAL__": json.dumps(name, ensure_ascii=False).replace("#", "\\#"),
    }

    def expand(text: str) -> str:
        return TOKEN.sub(lambda token: values[token[0]], text)

    with TemporaryDirectory(prefix=".sketchup-rust-template-", dir=root) as staging:
        project = Path(staging) / folder
        project.mkdir()
        for source in sorted(TEMPLATE.rglob("*")):
            relative = source.relative_to(TEMPLATE)
            if not source.is_file() or {"target", "__pycache__"}.intersection(relative.parts):
                continue
            target = project / expand(relative.as_posix())
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(expand(source.read_text(encoding="utf-8")), encoding="utf-8", newline="\n")
        project.rename(output)
    return output


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plugin_id")
    parser.add_argument("--name", required=True)
    parser.add_argument("--workspace", type=Path, default=DEFAULT_WORKSPACE)
    args = parser.parse_args()
    try:
        output = create(args.workspace, args.plugin_id, args.name)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print(output)


if __name__ == "__main__":
    main()
