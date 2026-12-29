"""Local AppStream catalog reader for the simplified Ezhou application store.

No network is used here: Debian's AppStream XML pool (refreshed by apt) and
Flatpak's exported AppStream metadata are read directly.  The UI only needs a
category, install/uninstall state and a progress bar.
"""

from __future__ import annotations

import gzip
import os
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
    # AppStream 1.0 (Debian 13) writes `appstreamcli refresh --source=os`
    # output to /var/cache/swcatalog/xml.  This is the location Discover uses
    # and the one r47 accidentally omitted (leaving the store empty).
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


def _localized(element, name: str) -> str:
    fallback = ""
    for child in element:
        if _tag(child) != name:
            continue
        lang = child.get(XML_LANG, "")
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
    description = _localized(element, "description")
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
    flatpak_root = Path("/var/lib/flatpak/appstream")
    if flatpak_root.is_dir():
        for path in sorted(flatpak_root.rglob("appstream.xml.gz")):
            if "active" in path.parts and path not in seen:
                seen.add(path)
                result.append((path, "flatpak"))
    return result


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
) -> list[StoreApp]:
    sources = appstream_paths() if sources is None else sources
    installed_apt = installed_apt_packages() if installed_apt is None else installed_apt
    installed_flatpak = installed_flatpak_apps() if installed_flatpak is None else installed_flatpak
    apps: dict[str, StoreApp] = {}
    for path, origin in sources:
        try:
            for app in _iter_components(path, origin):
                if app.id in apps:
                    continue
                if origin == "flatpak":
                    app.installed = app.app_id in installed_flatpak
                else:
                    app.installed = app.pkgname in installed_apt
                apps[app.id] = app
        except (OSError, ET.ParseError) as exc:
            print(f"ezhou-store: skipped {path}: {exc}", file=sys.stderr)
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
