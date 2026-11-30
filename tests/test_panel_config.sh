#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CONFIG=${1:-"$ROOT/overlay/includes.chroot/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml"}
PYTHON=${PYTHON:-python3}

"$PYTHON" - "$CONFIG" <<'PY'
import sys
import xml.etree.ElementTree as ET

path = sys.argv[1]
root = ET.parse(path).getroot()


def get_property(container, name):
    for item in container.findall("property"):
        if item.get("name") == name:
            return item
    return None


panels = get_property(root, "panels")
if panels is None:
    raise SystemExit("xfce4-panel.xml has no /panels container")

panel = get_property(panels, "panel-1")
if panel is None:
    raise SystemExit(
        "panel-1 must be nested under /panels; XFCE reads /panels/panel-1"
    )

position = get_property(panel, "position")
if position is None or position.get("value") != "p=12;x=0;y=0":
    raise SystemExit("XFCE panel must be positioned at the bottom border")

length = get_property(panel, "length")
if length is None or length.get("type") != "double":
    raise SystemExit("XFCE panel length must be a double")

plugin_ids = get_property(panel, "plugin-ids")
if plugin_ids is None:
    raise SystemExit("XFCE panel has no plugin-ids array")

plugins = get_property(root, "plugins")
if plugins is None:
    raise SystemExit("xfce4-panel.xml has no /plugins container")

available = {}
for item in plugins.findall("property"):
    name = item.get("name", "")
    if name.startswith("plugin-"):
        available[name.removeprefix("plugin-")] = item.get("value")

referenced = [
    value.get("value", "").strip()
    for value in plugin_ids.findall("value")
    if value.get("value", "").strip()
]

for plugin_id in referenced:
    if plugin_id not in available:
        raise SystemExit(f"panel references missing plugin definition: {plugin_id}")

required = {
    "whiskermenu",
    "tasklist",
    "separator",
    "systray",
    "clock",
    "showdesktop",
}
loaded = {available[plugin_id] for plugin_id in referenced}
missing = required - loaded
if missing:
    raise SystemExit(f"panel plugin-ids is missing: {sorted(missing)}")

print("panel configuration exposes /panels/panel-1 with the required plugins")
PY
