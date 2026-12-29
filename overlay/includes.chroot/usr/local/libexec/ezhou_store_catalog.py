"""Local AppStream catalog reader for the simplified Ezhou application store.

No network is used here.  r48: Debian 13's AppStream 1.0 keeps its apt data in
the binary cache `/var/cache/swcatalog/cache/*.xb` (not XML), so the image
builder reads the DEP-11 YAML indexes once and stores a compact JSON catalog in
`/usr/local/share/ezhou/store-catalog.json`.  Flatpak's exported XML is also
available at runtime (under its hash directory, reached through the `active`
symlink).  The UI only needs category, install/uninstall state and a progress
bar.
"""

from __future__ import annotations

import gzip
import html
import json
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET
from dataclasses import dataclass, field
from pathlib import Path

XML_LANG = "{http://www.w3.org/XML/1998/namespace}lang"

CATEGORY_LABELS = {
    "AudioVideo": "影音",
    "Audio": "影音",
    "Video": "影音",
    "Development": "开发",
    "Education": "教育",
    "Game": "游戏",
    "Graphics": "图形",
    "Network": "网络",
    "Office": "办公",
    "Science": "科学",
    "Settings": "设置",
    "System": "系统",
    "Utility": "工具",
}
CATEGORY_ORDER = ["影音", "网络", "办公", "开发", "图形", "游戏", "教育", "科学", "系统", "工具", "设置", "其他"]
XML_CACHE_PATTERNS = (
    # Optional XML catalogs (older Debian/appstream-glib or custom builds).
    "/var/cache/swcatalog/xml/*.xml.gz",
    "/var/cache/swcatalog/xml/*.xml",
    "/var/lib/swcatalog/xml/*.xml.gz",
    "/var/lib/swcatalog/xml/*.xml",
    "/usr/share/swcatalog/xml/*.xml.gz",
    "/usr/share/swcatalog/xml/*.xml",
    "/var/cache/app-info/xmls/*.xml.gz",
    "/var/cache/app-info/xmls/*.xml",
    "/var/lib/app-info/xmls/*.xml.gz",
    "/var/lib/app-info/xmls/*.xml",
    "/usr/share/app-info/xmls/*.xml.gz",
    "/usr/share/app-info/xmls/*.xml",
    "/usr/share/app-info/*.xml.gz",
    "/usr/share/app-info/*.xml",
)
BUNDLED_CATALOG = Path("/usr/local/share/ezhou/store-catalog.json")


@dataclass
class StoreApp:
    id: str
    name: str
    summary: str = ""
    description: str = ""
    categories: list[str] = field(default_factory=list)
    icon: str = ""
    pkgname: str = ""
    origin: str = "apt"
    app_id: str = ""
    installed: bool = False

    def category_label(self) -> str:
        for key in self.categories:
            if key in CATEGORY_LABELS:
                return CATEGORY_LABELS[key]
        return "其他"


def _tag(element) -> str:
    return element.tag.rsplit("}", 1)[-1]


def _localized(element, name: str, *, text_content: bool = False) -> str:
    fallback = ""
    for child in element:
        if _tag(child) != name:
            continue
        lang = child.get(XML_LANG, "")
        if text_content:
            raw = ET.tostring(child, encoding="unicode")
            raw = html.unescape(raw)
            raw = re.sub(r"(?i)<br\s*/?>", "\n", raw)
            raw = re.sub(r"(?i)</(p|li|ul|ol|div|tr|h[1-6])>", "\n", raw)
            raw = re.sub(r"(?i)<li[^>]*>", "• ", raw)
            raw = re.sub(r"<[^>]+>", "", raw)
            lines = [" ".join(line.split()) for line in raw.splitlines()]
            value = "\n".join(line for line in lines if line)
        else:
            value = (child.text or "").strip()
        if not value:
            continue
        if lang in {"zh_CN", "zh", "zh-Hans"}:
            return value
        if not lang and not fallback:
            fallback = value
    return fallback


def _first_text(element, name: str) -> str:
    for child in element:
        if _tag(child) == name:
            return (child.text or "").strip()
    return ""


def _parse_component(element, origin: str) -> StoreApp | None:
    if element.get("type") != "desktop-application":
        return None
    component_id = _first_text(element, "id")
    name = _localized(element, "name")
    if not component_id or not name:
        return None
    pkgname = _first_text(element, "pkgname")
    categories: list[str] = []
    for child in element:
        if _tag(child) == "categories":
            categories.extend(
                (entry.text or "").strip()
                for entry in child
                if _tag(entry) == "category" and (entry.text or "").strip()
            )
    icon = ""
    for child in element:
        if _tag(child) == "icon":
            icon = (child.text or "").strip()
            if icon:
                break
    summary = _localized(element, "summary")
    description = _localized(element, "description", text_content=True)
    if not description:
        description = summary
    app_id = component_id[:-8] if component_id.endswith(".desktop") else component_id
    return StoreApp(
        id=component_id,
        name=name,
        summary=summary,
        description=description,
        categories=categories,
        icon=icon,
        pkgname=pkgname,
        origin=origin,
        app_id=app_id,
    )


def _iter_components(path: Path, origin: str):
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rb") as handle:
        for _event, element in ET.iterparse(handle, events=("end",)):
            if _tag(element) != "component":
                continue
            parsed = _parse_component(element, origin)
            element.clear()
            if parsed is not None:
                yield parsed


def flatpak_appstream_paths(root: Path | None = None) -> list[Path]:
    """Find each Flatpak remote's exported appstream.xml(.gz).

    Flatpak keeps appstream.xml inside a content-hash directory and links
    ``active`` to it.  Path.rglob does not follow that symlink, so resolve the
    link explicitly and also accept the hashed directory itself.
    """
    root = Path("/var/lib/flatpak/appstream") if root is None else Path(root)
    result: list[Path] = []
    seen_real: set[str] = set()
    if not root.is_dir():
        return result
    for arch_dir in sorted(root.glob("*/*")):
        if not arch_dir.is_dir():
            continue
        candidates: list[Path] = []
        active = arch_dir / "active"
        if active.is_dir():
            candidates.extend([active / "appstream.xml.gz", active / "appstream.xml"])
        for child in sorted(arch_dir.iterdir()):
            if child.is_dir() and child.name != "active":
                candidates.extend([child / "appstream.xml.gz", child / "appstream.xml"])
        for candidate in candidates:
            try:
                if not candidate.is_file():
                    continue
                real = os.path.realpath(candidate)
            except OSError:
                continue
            if real in seen_real:
                continue
            seen_real.add(real)
            result.append(candidate)
    return result


def appstream_paths() -> list[tuple[Path, str]]:
    result: list[tuple[Path, str]] = []
    seen: set[Path] = set()
    for pattern in XML_CACHE_PATTERNS:
        for path in sorted(Path("/").glob(pattern.lstrip("/"))):
            if path.is_file() and path not in seen:
                seen.add(path)
                result.append((path, "apt"))
    # Safety net for distro versions that use another subdirectory name under
    # the swcatalog root (only XML, never the huge icon tree).
    for root in (
        Path("/var/cache/swcatalog"),
        Path("/var/lib/swcatalog"),
        Path("/usr/share/swcatalog"),
    ):
        if not root.is_dir():
            continue
        for pattern in ("*.xml.gz", "*.xml"):
            for path in sorted(root.rglob(pattern)):
                if "icons" in path.parts or not path.is_file() or path in seen:
                    continue
                seen.add(path)
                result.append((path, "apt"))
    for path in flatpak_appstream_paths():
        real = Path(os.path.realpath(path))
        if real not in seen:
            seen.add(real)
            result.append((path, "flatpak"))
    return result


def _load_bundled_catalog(path: Path) -> list[StoreApp]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        print(f"ezhou-store: skipped bundled catalog {path}: {exc}", file=sys.stderr)
        return []
    apps: list[StoreApp] = []
    for item in data.get("apps") or [] if isinstance(data, dict) else []:
        if not isinstance(item, dict) or not item.get("id") or not item.get("name"):
            continue
        apps.append(
            StoreApp(
                id=str(item["id"]),
                name=str(item["name"]),
                summary=str(item.get("summary") or ""),
                description=str(item.get("description") or ""),
                categories=[str(cat) for cat in item.get("categories") or []],
                icon=str(item.get("icon") or ""),
                pkgname=str(item.get("pkgname") or ""),
                origin=str(item.get("origin") or "apt"),
                app_id=str(item.get("app_id") or ""),
            )
        )
    return apps


def installed_apt_packages() -> set[str]:
    try:
        result = subprocess.run(
            ["dpkg-query", "-W", "-f=${Package}\\t${Status}\\n"],
            capture_output=True,
            text=True,
            timeout=30,
        )
    except (OSError, subprocess.SubprocessError):
        return set()
    installed: set[str] = set()
    for line in result.stdout.splitlines():
        if "\t" not in line:
            continue
        package, status = line.split("\t", 1)
        if "install ok installed" in status:
            installed.add(package)
    return installed


def installed_flatpak_apps() -> set[str]:
    try:
        result = subprocess.run(
            ["flatpak", "list", "--app", "--columns=application"],
            capture_output=True,
            text=True,
            timeout=60,
        )
    except (OSError, subprocess.SubprocessError):
        return set()
    installed: set[str] = set()
    for line in result.stdout.splitlines():
        value = line.strip()
        if not value or " " in value or value.lower() in {"application", "application id", "flatpak"}:
            continue
        installed.add(value)
    return installed


def load_apps(
    sources: list[tuple[Path, str]] | None = None,
    installed_apt: set[str] | None = None,
    installed_flatpak: set[str] | None = None,
    catalog_path: Path | None = None,
) -> list[StoreApp]:
    apps: dict[str, StoreApp] = {}
    def add_app(app: StoreApp) -> None:
        if app.id in apps:
            return
        if not app.app_id:
            app.app_id = app.id[:-8] if app.id.endswith(".desktop") else app.id
        apps[app.id] = app

    bundled = BUNDLED_CATALOG
    explicit_catalog = False
    if catalog_path is not None:
        bundled = Path(catalog_path)
        explicit_catalog = True
    elif os.environ.get("EZHOU_STORE_CATALOG"):
        bundled = Path(os.environ["EZHOU_STORE_CATALOG"])
        explicit_catalog = True
    if (sources is None or explicit_catalog) and bundled.is_file():
        for app in _load_bundled_catalog(bundled):
            add_app(app)
    sources = appstream_paths() if sources is None else sources
    installed_apt = installed_apt_packages() if installed_apt is None else installed_apt
    installed_flatpak = installed_flatpak_apps() if installed_flatpak is None else installed_flatpak
    names: dict[str, str] = {}
    for app in apps.values():
        names.setdefault(app.name.strip().casefold(), app.origin)
    for path, origin in sources:
        try:
            for app in _iter_components(path, origin):
                key = app.name.strip().casefold()
                if app.id in apps or key in names:
                    continue
                add_app(app)
                names[key] = origin
        except (OSError, ET.ParseError) as exc:
            print(f"ezhou-store: skipped {path}: {exc}", file=sys.stderr)
    for app in apps.values():
        if app.origin == "flatpak":
            app.installed = app.app_id in installed_flatpak
        else:
            app.installed = bool(app.pkgname) and app.pkgname in installed_apt
    order = {label: index for index, label in enumerate(CATEGORY_ORDER)}
    return sorted(apps.values(), key=lambda app: (order.get(app.category_label(), 99), app.name.lower()))


def install_command(app: StoreApp) -> list[str]:
    if app.origin == "flatpak":
        return ["flatpak", "install", "-y", "--system", "--noninteractive", "flathub", app.app_id]
    if app.pkgname:
        return ["pkcon", "-p", "-y", "install", app.pkgname]
    return ["appstreamcli", "install", app.id]


def remove_command(app: StoreApp) -> list[str]:
    if app.origin == "flatpak":
        return ["flatpak", "uninstall", "-y", "--system", "--noninteractive", app.app_id]
    if app.pkgname:
        return ["pkcon", "-p", "-y", "remove", app.pkgname]
    return ["appstreamcli", "remove", app.id]


def _desktop_dir() -> Path:
    tool = shutil.which("xdg-user-dir")
    if tool:
        try:
            result = subprocess.run([tool, "DESKTOP"], capture_output=True, text=True, timeout=5)
            if result.returncode == 0 and result.stdout.strip():
                return Path(result.stdout.strip())
        except (OSError, subprocess.SubprocessError):
            pass
    return Path.home() / "Desktop"


def _entry_fields(text: str) -> dict[str, str]:
    fields: dict[str, str] = {}
    in_desktop = False
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("[") and line.endswith("]"):
            in_desktop = line == "[Desktop Entry]"
            continue
        if in_desktop and "=" in line:
            key, value = line.split("=", 1)
            fields.setdefault(key.strip(), value.strip())
    return fields


def _copy_desktop_shortcut(source: Path, desktop_dir: Path, created: list[str]) -> None:
    if not source.is_file() or source.suffix != ".desktop":
        return
    try:
        text = source.read_text(encoding="utf-8-sig")
    except OSError:
        return
    fields = _entry_fields(text)
    if fields.get("Type") != "Application" or not fields.get("Exec"):
        return
    if fields.get("NoDisplay", "").lower() == "true" or fields.get("Hidden", "").lower() == "true":
        return
    try:
        desktop_dir.mkdir(parents=True, exist_ok=True)
        target = desktop_dir / source.name
        if target.exists():
            return
        target.write_text(text, encoding="utf-8", newline="\n")
        os.chmod(target, 0o755)
        created.append(str(target))
    except OSError:
        pass


def create_shortcuts_for_app(app: StoreApp) -> list[str]:
    """Create user Desktop icons after an application is installed.

    Debian packages and Flatpak exports only register Start-menu entries; they
    do not copy an icon to the Desktop.  The store mirrors eligible entries
    into the user's Desktop directory so newly installed apps are visible.
    """
    desktop_dir = Path(os.environ.get("EZHOU_STORE_DESKTOP_DIR", str(_desktop_dir())))
    created: list[str] = []
    if app.origin == "flatpak":
        export_dir = Path("/var/lib/flatpak/exports/share/applications")
        for name in (f"{app.app_id}.desktop", f"{app.id}", app.id):
            candidate = export_dir / name
            if candidate.is_file():
                _copy_desktop_shortcut(candidate, desktop_dir, created)
                break
        return created

    candidates: list[Path] = []
    if app.pkgname:
        try:
            result = subprocess.run(
                ["dpkg-query", "-L", app.pkgname],
                capture_output=True,
                text=True,
                timeout=30,
            )
            for raw in result.stdout.splitlines():
                if raw.startswith(("/usr/share/applications/", "/usr/local/share/applications/")):
                    candidates.append(Path(raw.strip()))
        except (OSError, subprocess.SubprocessError):
            pass
    if not candidates:
        for base in ("/usr/share/applications", "/usr/local/share/applications"):
            candidates.append(Path(base) / app.id)
    for candidate in candidates:
        _copy_desktop_shortcut(candidate, desktop_dir, created)
    return created


if __name__ == "__main__":
    queried = load_apps()
    print(f"{len(queried)} applications; {sum(1 for app in queried if app.installed)} installed")
