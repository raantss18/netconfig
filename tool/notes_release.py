#!/usr/bin/env python3
"""Notes d'une version, tirées de docs/CHANGELOG.md.

Usage : tool/notes_release.py docs/CHANGELOG.md 0.1.0
"""
import re
import sys


def notes(changelog: str, version: str) -> str:
    m = re.search(rf"^## \[{re.escape(version)}\][^\n]*\n(.*?)(?=^## \[|\Z)", changelog, re.S | re.M)
    if not m or not m.group(1).strip():
        raise SystemExit(f"Pas de notes pour la version {version} dans le CHANGELOG")
    return m.group(1).strip()


if __name__ == "__main__":
    chemin, version = sys.argv[1:3]
    print(notes(open(chemin, encoding="utf-8").read(), version))
    print(
        "\n## Téléchargement\n\n"
        "- Android (arm64) : `netconfig-arm64-v8a.apk`\n"
        "- Linux (x86_64) : `netconfig-x86_64.AppImage` — `chmod +x` puis lancer\n\n"
        "Sommes de contrôle dans `SHA256SUMS.txt`. Limites connues : voir `SECURITY.md`."
    )
