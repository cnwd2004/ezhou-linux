# Desktop Menu and Offline Bottles Implementation Plan

> 注：v1.8.1 起桌面右键菜单为八项（新增“刷新”“图标对齐”，底部增加“关于鄂州品牌网”）。本计划记录的是 v1.7.0 当时的五项目标，保留作历史归档。

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a reusable single-file Windows compatibility payload and a five-item XFCE desktop menu, then release and verify Ezhou Linux v1.7.0.

**Architecture:** A pinned payload manifest and builder collect Bottles 67.7, GNOME Runtime 50, Soda 11.0-10, helper scripts, and menu assets into one checksummed archive. Build hooks expand and install that payload into Flatpak, the user template, MIME defaults, and a minimally patched xfdesktop 4.18.1.

**Tech Stack:** Debian live-build, POSIX shell, Flatpak, Bottles, Soda Wine Runner, xfdesktop 4.18.1, Python standard library, GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-11-30-desktop-menu-bottles-design.md`

## Global Constraints

- Bottles version is exactly `67.7`.
- GNOME Runtime is exactly `org.gnome.Platform/x86_64/50`.
- Wine Runner is exactly `soda-11.0-10`.
- Runner file is `soda-11.0-10-x86_64.tar.xz`.
- Runner size is exactly `174028776` bytes.
- Runner upstream checksum is exactly `26dd7c203b6722c9702c8b661f27e888`.
- xfdesktop source version is exactly `4.18.1-1`.
- Desktop menu contains exactly five actions.
- Windows MIME types are `application/x-ms-dos-executable`, `application/x-msi`, `application/x-ms-shortcut`, and `application/x-wine-extension-msp`.
- The final ISO must not retain `ezhou-windows-compat-1.7.0.tar.zst`.
- All downloads are pinned and checksum-verified before installation.
- User state lives under the Bottles Flatpak per-app data directory; root never executes unknown EXE files.

---

### Task 1: Pin Windows Compatibility Components

**Files:**
- Create: `branding/windows-compat/components.lock.json`
- Create: `tests/test_windows_compat_lock.sh`

**Interfaces:**
- Consumes: nothing.
- Produces: JSON keys `bottles.version`, `runtime.ref`, `runner.name`, `runner.file`, `runner.size`, `runner.upstream_checksum`, and `runner.url`.

- [ ] **Step 1: Write the failing lock test**

```sh
#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/branding/windows-compat/components.lock.json"

python3 - "$LOCK" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
assert data["bottles"]["version"] == "67.7"
assert data["runtime"]["ref"] == "org.gnome.Platform/x86_64/50"
assert data["runner"]["name"] == "soda-11.0-10"
assert data["runner"]["file"] == "soda-11.0-10-x86_64.tar.xz"
assert data["runner"]["size"] == 174028776
assert data["runner"]["upstream_checksum"] == "26dd7c203b6722c9702c8b661f27e888"
assert data["runner"]["url"].endswith("/soda-11.0-10/soda-11.0-10-x86_64.tar.xz")
PY
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `sh tests/test_windows_compat_lock.sh`

Expected: FAIL because `components.lock.json` does not exist.

- [ ] **Step 3: Add the pinned manifest**

```json
{
  "bottles": {
    "id": "com.usebottles.bottles",
    "version": "67.7",
    "branch": "stable"
  },
  "runtime": {
    "ref": "org.gnome.Platform/x86_64/50"
  },
  "runner": {
    "name": "soda-11.0-10",
    "file": "soda-11.0-10-x86_64.tar.xz",
    "size": 174028776,
    "upstream_checksum": "26dd7c203b6722c9702c8b661f27e888",
    "url": "https://github.com/bottlesdevs/wine/releases/download/soda-11.0-10/soda-11.0-10-x86_64.tar.xz"
  }
}
```

- [ ] **Step 4: Verify the lock test passes**

Run: `sh tests/test_windows_compat_lock.sh`

Expected: PASS with exit code 0.

- [ ] **Step 5: Commit**

```bash
git add branding/windows-compat/components.lock.json tests/test_windows_compat_lock.sh
git commit -m "Pin offline Bottles components"
```

### Task 2: Build the Single Compatibility Payload

**Files:**
- Create: `branding/windows-compat/build-payload.sh`
- Create: `branding/windows-compat/prepare-components.sh`
- Create: `tests/test_windows_payload.sh`

**Interfaces:**
- Consumes: `components.lock.json`.
- Produces: `output/ezhou-windows-compat-1.7.0.tar.zst` containing `manifest.json`, `bottles/*.flatpak`, `runner/*.tar.xz`, and `system/`.
- `build-payload.sh OUTPUT_DIR WORK_DIR` exits nonzero if any version or checksum differs.

- [ ] **Step 1: Write the failing payload test**

```sh
#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/file-tools" "$TMP/build/bottles" "$TMP/build/runner" "$TMP/output"

cat > "$TMP/file-tools/flatpak" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_FLATPAK_LOG"
EOF
chmod +x "$TMP/file-tools/flatpak"

printf 'bottles' > "$TMP/build/bottles/com.usebottles.bottles-67.7.flatpak"
printf 'runtime' > "$TMP/build/bottles/org.gnome.Platform-50-x86_64.flatpak"
printf 'runner' > "$TMP/build/runner/soda-11.0-10-x86_64.tar.xz"
export FAKE_FLATPAK_LOG="$TMP/flatpak.log"
PATH="$TMP/file-tools:$PATH"
export PATH

sh "$ROOT/branding/windows-compat/build-payload.sh" \
  "$TMP/output" "$TMP/build" "$TMP/source"

test -s "$TMP/output/ezhou-windows-compat-1.7.0.tar.zst"
tar --zstd -tf "$TMP/output/ezhou-windows-compat-1.7.0.tar.zst" \
  | grep -q '^manifest.json$'
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `sh tests/test_windows_payload.sh`

Expected: FAIL because `build-payload.sh` does not exist.

- [ ] **Step 3: Implement the payload builder**

First add `prepare-components.sh` to install the pinned refs into a temporary Flatpak installation and copy the resulting `/var/lib/flatpak` tree:

```sh
#!/bin/sh
set -eu

WORK=${1:?work directory required}
mkdir -p "$WORK/bottles" "$WORK/runner" "$WORK/system"
apt-get install -y flatpak
flatpak remote-add --if-not-exists flathub \
  https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install --system --noninteractive flathub \
  com.usebottles.bottles/x86_64/stable \
  org.gnome.Platform/x86_64/50
cp -a /var/lib/flatpak "$WORK/bottles/flatpak-system"
curl -L --fail -o "$WORK/runner/soda-11.0-10-x86_64.tar.xz" \
  https://github.com/bottlesdevs/wine/releases/download/soda-11.0-10/soda-11.0-10-x86_64.tar.xz
```

`build-payload.sh` validates `components.lock.json`, verifies the Runner size, computes a SHA-256, writes `manifest.json`, copies `system/`, and creates a deterministic sorted `tar.zst`.

```sh
#!/bin/sh
set -eu

OUTPUT=${1:?output directory required}
BUILD=${2:?build directory required}
SOURCE=${3:?source directory required}
NAME=ezhou-windows-compat-1.7.0.tar.zst

mkdir -p "$OUTPUT"
python3 - "$BUILD" "$SOURCE" "$OUTPUT" <<'PY'
import hashlib, json, shutil, subprocess, sys
from pathlib import Path

build, source, output = map(Path, sys.argv[1:])
lock_path = Path(__file__).resolve()
PY
```

Implementation completes the script with:

```sh
runner="$BUILD/runner/soda-11.0-10-x86_64.tar.xz"
[ "$(wc -c < "$runner")" -eq 174028776 ] || {
  echo "Soda Runner size mismatch" >&2
  exit 1
}
runner_sha=$(sha256sum "$runner" | cut -d' ' -f1)
cp -a "$SOURCE/system" "$BUILD/system"
python3 - "$BUILD/manifest.json" "$runner_sha" <<'PY'
import json
import sys
from datetime import datetime, timezone

manifest = {
    "payload": "ezhou-windows-compat-1.7.0",
    "bottles": "67.7",
    "runtime": "org.gnome.Platform/x86_64/50",
    "runner": "soda-11.0-10",
    "runner_sha256": sys.argv[2],
    "generated_at": datetime.now(timezone.utc).isoformat(),
}
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(manifest, handle, ensure_ascii=False, indent=2)
PY
tar --zstd --sort=name --owner=0 --group=0 --numeric-owner \
  -C "$BUILD" -cf "$OUTPUT/$NAME" manifest.json bottles runner system
```

- [ ] **Step 4: Verify manifest and archive checksums**

Run: `sh tests/test_windows_payload.sh && sha256sum output/ezhou-windows-compat-1.7.0.tar.zst`

Expected: PASS and one SHA-256 line.

- [ ] **Step 5: Commit**

```bash
git add branding/windows-compat/build-payload.sh tests/test_windows_payload.sh
git commit -m "Build single offline Windows compatibility payload"
```

### Task 3: Add EXE MIME Handling and Bottles Launcher

**Files:**
- Create: `overlay/includes.chroot/usr/local/bin/ezhou-windows-open`
- Create: `overlay/includes.chroot/usr/local/share/applications/ezhou-windows-app.desktop`
- Modify: `overlay/includes.chroot/etc/xdg/mimeapps.list`
- Create: `tests/test_windows_mime.sh`

**Interfaces:**
- Consumes: Flatpak Bottles installed as `com.usebottles.bottles`.
- Produces: `ezhou-windows-open FILE` and Desktop Entry `ezhou-windows-app.desktop`.

- [ ] **Step 1: Write the failing MIME and launcher test**

```sh
#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$FAKE_FLATPAK_CALL"
EOF
chmod +x "$TMP/bin/flatpak"
printf 'MZ' > "$TMP/setup.exe"
PATH="$TMP/bin:$PATH"
FAKE_FLATPAK_CALL="$TMP/call"
export PATH FAKE_FLATPAK_CALL

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-open" "$TMP/setup.exe"
grep -q 'com.usebottles.bottles' "$FAKE_FLATPAK_CALL"
grep -q 'application/x-ms-dos-executable' \
  "$ROOT/overlay/includes.chroot/etc/xdg/mimeapps.list"
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `sh tests/test_windows_mime.sh`

Expected: FAIL because `ezhou-windows-open` does not exist.

- [ ] **Step 3: Implement the launcher**

```sh
#!/bin/sh
set -eu

FILE=${1:-}
if [ -z "$FILE" ]; then
  FILE=$(zenity --file-selection \
    --title='选择 Windows 程序' \
    --file-filter='Windows 程序 | *.exe *.msi *.lnk *.msp') || exit 0
fi

[ -f "$FILE" ] || {
  zenity --error --text='文件不存在'
  exit 1
}

case "$FILE" in
  /*) ;;
  *) FILE="$(cd "$(dirname "$FILE")" && pwd)/$(basename "$FILE")" ;;
esac

exec flatpak run --file-forwarding --arch=x86_64 --branch=stable \
  com.usebottles.bottles @@ "$FILE" @@
```

- [ ] **Step 4: Add MIME registration**

```ini
[Default Applications]
application/x-ms-dos-executable=ezhou-windows-app.desktop
application/x-msi=ezhou-windows-app.desktop
application/x-ms-shortcut=ezhou-windows-app.desktop
application/x-wine-extension-msp=ezhou-windows-app.desktop
```

The Desktop Entry uses `Exec=/usr/local/bin/ezhou-windows-open %f`, `Icon=ezhou-windows-app`, and the four MIME values in `MimeType=`.

- [ ] **Step 5: Run the MIME test**

Run: `sh tests/test_windows_mime.sh`

Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add overlay/includes.chroot/usr/local/bin/ezhou-windows-open \
  overlay/includes.chroot/usr/local/share/applications/ezhou-windows-app.desktop \
  overlay/includes.chroot/etc/xdg/mimeapps.list tests/test_windows_mime.sh
git commit -m "Open Windows files with Bottles"
```

### Task 4: Generate Windows Program Desktop Shortcuts

**Files:**
- Create: `overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts`
- Create: `tests/test_windows_shortcuts.sh`

**Interfaces:**
- Consumes: `BOTTLE_PATH` containing `drive_c/Program Files`, `Program Files (x86)`, and `ProgramData/Microsoft/Windows/Start Menu/Programs`.
- Produces: executable `.desktop` files in `${DESKTOP_DIR:-$HOME/Desktop}`.

- [ ] **Step 1: Write the failing shortcut test**

```sh
#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
BOT="$TMP/bottle"
DESK="$TMP/desktop"
mkdir -p "$BOT/drive_c/Program Files/Demo" "$DESK"
printf 'MZ' > "$BOT/drive_c/Program Files/Demo/Demo.exe"
printf 'MZ' > "$BOT/drive_c/Program Files/Demo/uninstall.exe"

BOTTLE_PATH="$BOT" DESKTOP_DIR="$DESK" BOTTLE_NAME="Windows Apps" \
  sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts"

test "$(find "$DESK" -name '*.desktop' | wc -l)" -eq 1
grep -q '^Name=Demo$' "$DESK/Demo.desktop"
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `sh tests/test_windows_shortcuts.sh`

Expected: FAIL because the shortcut script does not exist.

- [ ] **Step 3: Implement deterministic candidate scanning**

The script scans only regular `.exe` files in the three approved program directories, sorts paths, excludes case-insensitive names containing `uninstall`, `unins`, `updater`, `update`, `crash`, `report`, and `setup`, and creates one launcher per remaining basename.

```sh
#!/bin/sh
set -eu

: "${BOTTLE_PATH:?}"
: "${BOTTLE_NAME:?}"
DESKTOP_DIR=${DESKTOP_DIR:-$HOME/Desktop}
mkdir -p "$DESKTOP_DIR"

for root in \
  "$BOTTLE_PATH/drive_c/Program Files" \
  "$BOTTLE_PATH/drive_c/Program Files (x86)" \
  "$BOTTLE_PATH/drive_c/ProgramData/Microsoft/Windows/Start Menu/Programs"; do
  [ -d "$root" ] || continue
  find "$root" -type f -iname '*.exe' -print
done | sort | while IFS= read -r exe; do
  base=$(basename "$exe" .exe)
  lower=$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')
  case "$lower" in
    *uninstall*|*unins*|*updater*|*update*|*crash*|*report*|*setup*) continue ;;
  esac
  tmp="$DESKTOP_DIR/.$base.desktop.tmp"
  out="$DESKTOP_DIR/$base.desktop"
  {
    printf '%s\n' '[Desktop Entry]'
    printf 'Type=Application\nName=%s\n' "$base"
    printf 'Exec=/usr/local/bin/ezhou-windows-open %s\n' "$exe"
    printf 'Icon=ezhou-windows-app\nTerminal=false\n'
    printf 'X-Ezhou-Bottle=%s\n' "$BOTTLE_NAME"
  } > "$tmp"
  chmod 0755 "$tmp"
  mv -f "$tmp" "$out"
done
```

- [ ] **Step 4: Run the shortcut test**

Run: `sh tests/test_windows_shortcuts.sh`

Expected: PASS and exactly one `Demo.desktop`.

- [ ] **Step 5: Commit**

```bash
git add overlay/includes.chroot/usr/local/bin/ezhou-windows-shortcuts \
  tests/test_windows_shortcuts.sh
git commit -m "Generate Windows program desktop shortcuts"
```

### Task 5: Link a Single Menu Action to Bottles

**Files:**
- Create: `overlay/includes.chroot/usr/local/bin/ezhou-windows-menu`
- Modify: `overlay/includes.chroot/usr/local/bin/ezhou-windows-open`
- Create: `tests/test_windows_menu.sh`

**Interfaces:**
- Consumes: `ezhou-windows-open` from Task 3.
- Produces: `ezhou-windows-menu` with no arguments, used by the patched xfdesktop menu.

- [ ] **Step 1: Write the failing no-argument test**

```sh
#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
cat > "$TMP/bin/zenity" <<'EOF'
#!/bin/sh
printf 'fake.exe\n'
EOF
chmod +x "$TMP/bin/zenity"
cat > "$TMP/bin/flatpak" <<'EOF'
#!/bin/sh
printf '%s\n' "$*"
EOF
chmod +x "$TMP/bin/flatpak"
mkdir -p "$TMP/work"
touch "$TMP/work/fake.exe"
cd "$TMP/work"
PATH="$TMP/bin:$PATH" sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-windows-menu"
```

- [ ] **Step 2: Run it and verify it fails**

Run: `sh tests/test_windows_menu.sh`

Expected: FAIL because `ezhou-windows-menu` does not exist.

- [ ] **Step 3: Add the menu entry point**

```sh
#!/bin/sh
exec /usr/local/bin/ezhou-windows-open
```

Ensure `ezhou-windows-open` treats the selected relative file as relative to the caller's current directory and converts it to an absolute path before passing it to Flatpak.

- [ ] **Step 4: Confirm both launcher tests pass**

Run: `sh tests/test_windows_mime.sh && sh tests/test_windows_menu.sh`

Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add overlay/includes.chroot/usr/local/bin/ezhou-windows-menu \
  tests/test_windows_menu.sh
git commit -m "Add Bottles desktop menu action"
```

### Task 6: Patch xfdesktop 4.18.1 to the Five-Item Menu

**Files:**
- Create: `branding/windows-compat/xfdesktop-4.18.1-menu.patch`
- Create: `overlay/hooks/normal/0060-ezhou-xfdesktop.hook.chroot`
- Create: `overlay/includes.chroot/usr/local/bin/ezhou-desktop-new-folder`
- Create: `overlay/includes.chroot/usr/local/bin/ezhou-desktop-terminal`
- Create: `overlay/includes.chroot/usr/local/bin/ezhou-desktop-show`
- Create: `tests/test_xfdesktop_menu_patch.sh`
- Create: `tests/test_desktop_menu_helpers.sh`

**Interfaces:**
- Consumes: `ezhou-windows-menu`.
- Produces: `/usr/bin/xfdesktop` with exactly the five actions in the spec.

- [ ] **Step 1: Write the failing patch-content test**

```sh
#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATCH="$ROOT/branding/windows-compat/xfdesktop-4.18.1-menu.patch"
grep -q 'ezhou-windows-menu' "$PATCH"
grep -q 'gtk_menu_shell_append' "$PATCH"
```

- [ ] **Step 2: Run it and verify it fails**

Run: `sh tests/test_xfdesktop_menu_patch.sh`

Expected: FAIL because the patch does not exist.

- [ ] **Step 3: Apply a source-level menu patch**

Build xfdesktop 4.18.1 from the Debian source archive, locate the root-menu population function in `src/`, and replace the built-in menu-item construction with these five insertions:

```c
append_command(menu, _("_New Folder"), "folder-new",
               "/usr/local/bin/ezhou-desktop-new-folder");
append_command(menu, _("Open _Terminal"), "utilities-terminal",
               "/usr/local/bin/ezhou-desktop-terminal");
append_command(menu, _("Run Windows _Program"), "system-run",
               "/usr/local/bin/ezhou-windows-menu");
append_separator(menu);
append_command(menu, _("Desktop _Settings"), "preferences-desktop",
               "/usr/bin/xfdesktop-settings");
append_command(menu, _("Show _Desktop"), "user-desktop",
               "/usr/local/bin/ezhou-desktop-show");
```

The patch defines one command callback and helper before the menu population function:

```c
static void
on_menu_command(GtkMenuItem *item,
                gpointer user_data)
{
    gchar *command = g_object_get_data(G_OBJECT(item), "ezhou-command");
    g_spawn_command_line_async(command, NULL);
}

static void
append_command(GtkWidget *menu,
               const gchar *label,
               const gchar *icon_name,
               const gchar *command)
{
    GtkWidget *item = gtk_image_menu_item_new_with_mnemonic(label);
    GtkWidget *image = gtk_image_new_from_icon_name(icon_name, GTK_ICON_SIZE_MENU);
    gtk_image_menu_item_set_image(GTK_IMAGE_MENU_ITEM(item), image);
    g_object_set_data_full(G_OBJECT(item), "ezhou-command",
                           g_strdup(command), g_free);
    g_signal_connect(item, "activate", G_CALLBACK(on_menu_command), NULL);
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    gtk_widget_show(item);
}

static void
append_separator(GtkWidget *menu)
{
    GtkWidget *item = gtk_separator_menu_item_new();
    gtk_menu_shell_append(GTK_MENU_SHELL(menu), item);
    gtk_widget_show(item);
}
```

The five commands are `/usr/local/bin/ezhou-desktop-new-folder`, `/usr/local/bin/ezhou-desktop-terminal`, `/usr/local/bin/ezhou-windows-menu`, `/usr/bin/xfdesktop-settings`, and `/usr/local/bin/ezhou-desktop-show`. Task 6 also creates these three small helpers and tests their observable behavior.

Helper implementations:

```sh
# ezhou-desktop-new-folder
#!/bin/sh
set -eu
desktop=$(xdg-user-dir DESKTOP)
base="$desktop/新建文件夹"
name=$base
index=2
while [ -e "$name" ]; do name="$base $index"; index=$((index + 1)); done
mkdir -- "$name"
```

```sh
# ezhou-desktop-terminal
#!/bin/sh
cd "$(xdg-user-dir DESKTOP)"
exec xfce4-terminal
```

```sh
# ezhou-desktop-show
#!/bin/sh
exec wmctrl -k on
```

Add `wmctrl` to the package hook. The helper test uses command doubles and temporary desktop directories:

```sh
#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/Desktop"
cat > "$TMP/bin/xdg-user-dir" <<EOF
#!/bin/sh
printf '%s\n' '$TMP/Desktop'
EOF
cat > "$TMP/bin/xfce4-terminal" <<'EOF'
#!/bin/sh
pwd > "$TERMINAL_CWD"
EOF
cat > "$TMP/bin/wmctrl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" > "$WMCTRL_CALL"
EOF
chmod +x "$TMP/bin/xdg-user-dir" "$TMP/bin/xfce4-terminal" "$TMP/bin/wmctrl"
PATH="$TMP/bin:$PATH"
TERMINAL_CWD="$TMP/terminal.cwd"
WMCTRL_CALL="$TMP/wmctrl.call"
export PATH TERMINAL_CWD WMCTRL_CALL

sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-new-folder"
test -d "$TMP/Desktop/新建文件夹"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-terminal"
grep -qx "$TMP/Desktop" "$TERMINAL_CWD"
sh "$ROOT/overlay/includes.chroot/usr/local/bin/ezhou-desktop-show"
grep -qx '-k on' "$WMCTRL_CALL"
```

- [ ] **Step 4: Build the patched menu test**

Run inside a Debian 12 build container:

```bash
sh tests/test_xfdesktop_menu_patch.sh
apt-get build-dep -y xfdesktop4
dpkg-source -x /tmp/xfdesktop4_4.18.1-1.dsc /tmp/xfdesktop4
cd /tmp/xfdesktop4
patch -p1 < "$OLDPWD/branding/windows-compat/xfdesktop-4.18.1-menu.patch"
dpkg-buildpackage -b -us -uc
```

Expected: PASS and a generated `xfdesktop4_4.18.1-1_amd64.deb`.

- [ ] **Step 5: Commit**

```bash
git add branding/windows-compat/xfdesktop-4.18.1-menu.patch \
  overlay/hooks/normal/0060-ezhou-xfdesktop.hook.chroot \
  tests/test_xfdesktop_menu_patch.sh
git commit -m "Patch xfdesktop with a five-item desktop menu"
```

### Task 7: Install the Payload and Integrate Build Verification

**Files:**
- Create: `overlay/hooks/normal/0075-ezhou-windows-compat.hook.chroot`
- Modify: `.github/workflows/build-iso.yml`
- Modify: `verify.sh`

**Interfaces:**
- Consumes: all prior tasks.
- Produces: Bottles, Runtime, Runner, MIME defaults, helper scripts, and patched xfdesktop inside the ISO.

- [ ] **Step 1: Write a failing integration test**

```sh
#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
grep -q 'ezhou-windows-compat-1.7.0.tar.zst' \
  "$ROOT/overlay/hooks/normal/0075-ezhou-windows-compat.hook.chroot"
```

- [ ] **Step 2: Run it and verify it fails**

Run: `sh tests/test_windows_integration.sh`

Expected: FAIL because the integration hook does not exist.

- [ ] **Step 3: Install payload contents**

The hook performs:

```sh
tar --zstd -xf /root/ezhou-windows-compat-1.7.0.tar.zst -C /root/payload
sha256sum -c /root/payload/manifest.sha256
flatpak install --system --noninteractive /root/payload/bottles/*.flatpak
mkdir -p /etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners
tar -xf /root/payload/runner/soda-11.0-10-x86_64.tar.xz \
  -C /etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners
cp -a /root/payload/system/. /
rm -rf /root/payload /root/ezhou-windows-compat-1.7.0.tar.zst
update-desktop-database /usr/local/share/applications
```

- [ ] **Step 4: Extend CI and ISO verification**

The workflow runs all `tests/test_windows_*.sh`, `tests/test_xfdesktop_menu_patch.sh`, and existing branding tests before `build.sh`.

`verify.sh` extracts and checks:

- `/var/lib/flatpak/app/com.usebottles.bottles`
- Soda Runner directory
- `/usr/local/bin/ezhou-windows-open`
- `/usr/local/bin/ezhou-windows-menu`
- `/usr/local/bin/ezhou-windows-shortcuts`
- `/usr/local/share/applications/ezhou-windows-app.desktop`
- Four MIME defaults
- Patched `/usr/bin/xfdesktop`

- [ ] **Step 5: Run all local tests**

Run:

```bash
for test in tests/test_windows_*.sh tests/test_xfdesktop_menu_patch.sh; do
  sh "$test"
done
```

Expected: every test exits 0.

- [ ] **Step 6: Commit**

```bash
git add overlay/hooks/normal/0075-ezhou-windows-compat.hook.chroot \
  .github/workflows/build-iso.yml verify.sh tests/test_windows_integration.sh
git commit -m "Integrate offline Bottles into the live image"
```

### Task 8: Build and Verify v1.7.0

**Files:**
- Modify: `release.sh`
- Create: `docs/verification/2026-11-30-v1.7.0.md`
- Test: VM evidence under `output/diagnostics/`

**Interfaces:**
- Consumes: all previous tasks.
- Produces: `v1.7.0` tag, GitHub Release, and successful VM acceptance evidence.

- [ ] **Step 1: Run the full test suite**

Run:

```bash
for test in tests/*.sh; do
  sh "$test"
done
git diff --check
```

Expected: every test passes and no whitespace errors.

- [ ] **Step 2: Build and verify the ISO in CI**

Push `master`, create `v1.7.0`, and wait for the Build Ezhou Linux ISO workflow.

Expected: `Build ISO`, `Verify ISO contents`, `Upload release artifacts`, and `Publish GitHub Release` all succeed.

- [ ] **Step 3: Perform VM acceptance**

Record screenshots and command output for:

- exactly five desktop menu actions;
- terminal working directory;
- show-desktop behavior;
- offline Bottles first run;
- an NSIS installer;
- an MSI installer;
- generated desktop shortcut;
- no duplicate shortcut or Bottle on a second run.

Expected: every acceptance item in the design spec is observed.

- [ ] **Step 4: Commit verification report and tag**

```bash
git add docs/verification/2026-11-30-v1.7.0.md
git commit -m "Verify v1.7.0 Windows compatibility"
git tag -a v1.7.0 -m "Ezhou Linux v1.7.0 - offline Bottles and custom desktop menu"
git push origin master v1.7.0
```
