#!/usr/bin/python3
"""Build the bundled app-store catalog JSON while Debian's DEP-11 data exists.

r47 assumed AppStream XML was present in the image, but Debian 13 / AppStream
1.0 only ships the compiled binary cache (*.xb).  The DEP-11 YAML indexes that
apt downloaded during the image build are readable at hook time, so snapshot
them (and the Flatpak appstream XML) into a compact JSON file that the store
reads offline at runtime.
"""

from __future__ import annotations

import argparse
import gzip
import html
import json
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ezhou_store_catalog as catalog  # noqa: E402

try:
    import yaml
except ImportError:  # pragma: no cover - build image installs python3-yaml
    yaml = None

LOCALE_KEYS = ("zh_CN", "zh_Hans", "zh-Hans", "zh", "C", "en")


def _pick(value) -> str:
    if isinstance(value, str):
        return value.strip()
    if not isinstance(value, dict):
        return ""
    for key in LOCALE_KEYS:
        text = value.get(key)
        if isinstance(text, str) and text.strip():
            return text.strip()
    for text in value.values():
        if isinstance(text, str) and text.strip():
            return text.strip()
    return ""


def _clean_description(text: str) -> str:
    text = html.unescape(text or "")
    text = re.sub(r"(?i)<br\s*/?>", "\n", text)
    text = re.sub(r"(?i)</(p|li|ul|ol|div|tr|h[1-6])>", "\n", text)
    text = re.sub(r"(?i)<li[^>]*>", "• ", text)
    text = re.sub(r"<[^>]+>", "", text)
    lines = [" ".join(line.split()) for line in text.splitlines()]
    return "\n".join(line for line in lines if line).strip()


def _from_dep11(apt_lists: Path) -> list[catalog.StoreApp]:
    apps: list[catalog.StoreApp] = []
    if yaml is None:
        raise RuntimeError("python3-yaml is required to build the Debian catalog")
    paths = sorted(apt_lists.glob("*Components-*.yml.gz"))
    paths += sorted(apt_lists.glob("*Components-*.yml"))
    seen_files: set[str] = set()
    for path in paths:
        if str(path) in seen_files:
            continue
        seen_files.add(str(path))
        try:
            opener = gzip.open if path.suffix == ".gz" else open
            with opener(path, "rt", encoding="utf-8", errors="replace") as handle:
                for document in yaml.safe_load_all(handle):
                    items = document if isinstance(document, list) else [document]
                    for item in items:
                        if not isinstance(item, dict):
                            continue
                        if item.get("Type") != "desktop-application":
                            continue
                        component_id = str(item.get("ID") or "").strip()
                        name = _pick(item.get("Name"))
                        if not component_id or not name:
                            continue
                        summary = _pick(item.get("Summary"))
                        description = _clean_description(_pick(item.get("Description")))
                        icon_value = item.get("Icon")
                        icon = ""
                        if isinstance(icon_value, dict):
                            icon = str(
                                icon_value.get("stock")
                                or icon_value.get("cached")
                                or ""
                            )
                        elif isinstance(icon_value, str):
                            icon = icon_value
                        categories = item.get("Categories") or []
                        if isinstance(categories, str):
                            categories = [categories]
                        apps.append(
                            catalog.StoreApp(
                                id=component_id,
                                name=name,
                                summary=summary,
                                description=description or summary,
                                categories=[str(cat) for cat in categories if cat],
                                icon=icon,
                                pkgname=str(item.get("Package") or ""),
                                origin="apt",
                                app_id=component_id[:-8]
                                if component_id.endswith(".desktop")
                                else component_id,
                            )
                        )
        except (OSError, ValueError, yaml.YAMLError) as exc:
            print(f"ezhou-build-store-catalog: skipped {path}: {exc}", file=sys.stderr)
    return apps


def _from_flatpak(root: Path) -> list[catalog.StoreApp]:
    apps: list[catalog.StoreApp] = []
    for path in catalog.flatpak_appstream_paths(root):
        try:
            apps.extend(catalog._iter_components(path, "flatpak"))
        except Exception as exc:  # XML parse / gzip errors
            print(
                f"ezhou-build-store-catalog: skipped Flatpak catalog {path}: {exc}",
                file=sys.stderr,
            )
    return apps


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="ezhou-build-store-catalog")
    parser.add_argument("--lists", default="/var/lib/apt/lists")
    parser.add_argument("--flatpak", default="/var/lib/flatpak/appstream")
    parser.add_argument(
        "--output", default="/usr/local/share/ezhou/store-catalog.json"
    )
    args = parser.parse_args(argv)

    apt_apps = _from_dep11(Path(args.lists))
    flatpak_apps = _from_flatpak(Path(args.flatpak))
    merged: dict[str, catalog.StoreApp] = {}
    names: set[str] = set()
    for app in apt_apps + flatpak_apps:
        key = app.name.strip().casefold()
        if app.id in merged or key in names:
            continue
        names.add(key)
        merged[app.id] = app
    if not apt_apps:
        print("ezhou-build-store-catalog: no Debian DEP-11 desktop applications found", file=sys.stderr)
        return 1
    if not flatpak_apps:
        print("ezhou-build-store-catalog: no Flatpak appstream applications found", file=sys.stderr)
        return 1
    if not merged:
        print("ezhou-build-store-catalog: merged catalog is empty", file=sys.stderr)
        return 1

    payload = {
        "version": 1,
        "generated": int(time.time()),
        "counts": {"apt": len(apt_apps), "flatpak": len(flatpak_apps)},
        "apps": [
            {
                "id": app.id,
                "name": app.name,
                "summary": app.summary,
                "description": app.description[:2000],
                "categories": app.categories,
                "icon": app.icon,
                "pkgname": app.pkgname,
                "origin": app.origin,
                "app_id": app.app_id,
            }
            for app in merged.values()
        ],
    }
    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary = output.with_name(f".{output.name}.tmp")
    temporary.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    temporary.replace(output)
    print(
        f"ezhou-build-store-catalog: {len(merged)} apps "
        f"(apt={len(apt_apps)}, flatpak={len(flatpak_apps)}) -> {output}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
