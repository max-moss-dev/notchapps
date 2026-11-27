#!/usr/bin/env python3
"""Install self-contained island pages into the local NotchApps launcher."""

import argparse
import base64
import json
import os
from pathlib import Path
import re
import tempfile


MAX_BYTES = 2_000_000
ENTRY = "island.html"
ID = re.compile(r"claude-[a-z0-9]+(?:-[a-z0-9]+)*")
HEADER = "<!-- notchapps-name "


def valid_id(app_id):
    return len(app_id) <= 64 and ID.fullmatch(app_id) is not None


def install(root, app_id, title, source, update=False):
    if not valid_id(app_id):
        raise ValueError("ID must start with claude- and use lowercase letters, digits, and single hyphens.")
    title = title.strip()
    if not title or len(title) > 80 or not title.isprintable():
        raise ValueError("Name must be 1 to 80 printable characters.")

    with source.open("rb") as page:
        source_bytes = page.read(MAX_BYTES + 1)
    if len(source_bytes) > MAX_BYTES:
        raise ValueError("The HTML source must fit within 2 MB.")
    html = source_bytes.decode("utf-8-sig")
    # Installed pages can also be the input to an update.
    if html.startswith(HEADER):
        html = html.partition("\n")[2]
    if not re.match(r"\s*<!doctype\s+html\s*>", html, re.IGNORECASE) or not re.search(r"</html\s*>\s*$", html, re.IGNORECASE):
        raise ValueError("Expected a complete HTML document with <!doctype html> and </html>.")
    metadata = base64.b64encode(title.encode("utf-8")).decode("ascii")
    contents = f"{HEADER}{metadata} -->\n{html}".encode("utf-8")
    if len(contents) > MAX_BYTES:
        raise ValueError("The installed HTML page must fit within 2 MB.")

    folder = root / app_id
    entry = folder / ENTRY
    root.mkdir(parents=True, exist_ok=True)
    if folder.is_symlink():
        raise ValueError("App folder cannot be a symlink.")
    if update:
        if entry.is_symlink() or not entry.is_file():
            raise ValueError(f"{app_id} is not installed.")
        # Replace the complete page and its title together. The app ID and data stay in place.
        with tempfile.TemporaryDirectory(prefix=".update-", dir=folder) as staging:
            staged = Path(staging) / ENTRY
            staged.write_bytes(contents)
            os.replace(staged, entry)
    else:
        if folder.exists():
            raise ValueError(f"{app_id} already exists. Use a new ID or update the existing app with --update.")
        # Publish only after the new folder contains a complete app.
        with tempfile.TemporaryDirectory(prefix=".install-", dir=root) as staging:
            staged = Path(staging) / app_id
            staged.mkdir()
            (staged / ENTRY).write_bytes(contents)
            staged.rename(folder)
    return {"id": app_id, "name": title, "html": str(entry)}


def installed_apps(root):
    apps = []
    if not root.is_dir():
        return apps
    for folder in sorted(root.iterdir()):
        entry = folder / ENTRY
        if not valid_id(folder.name) or folder.is_symlink() or entry.is_symlink() or not entry.is_file():
            continue
        try:
            with entry.open("rb") as page:
                header = page.readline(512).decode("utf-8").rstrip("\n")
            if header.startswith(HEADER) and header.endswith(" -->"):
                token = header[len(HEADER):-4]
                title = base64.b64decode(token, validate=True).decode("utf-8")
                apps.append({"id": folder.name, "name": title, "html": str(entry)})
        except (OSError, ValueError):
            continue
    return apps


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("list", help="List installed Claude miniapps.")
    writer = commands.add_parser("install", help="Install a self-contained HTML page.")
    writer.add_argument("--id", required=True)
    writer.add_argument("--name", required=True)
    writer.add_argument("--html", type=Path, required=True)
    writer.add_argument("--update", action="store_true")
    args = parser.parse_args()

    if os.uname().sysname != "Darwin":
        parser.error("Run this on the Mac that runs NotchApps.")
    root = Path.home() / "Library" / "Application Support" / "NotchApps" / "ClaudeApps"
    try:
        result = installed_apps(root) if args.command == "list" else install(
            root, args.id, args.name, args.html, args.update
        )
    except (OSError, ValueError) as error:
        parser.exit(1, f"NotchApps: {error}\n")
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
