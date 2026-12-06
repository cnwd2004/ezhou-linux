#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PATCH="$ROOT/branding/windows-compat/xfdesktop-4.18.1-menu.patch"

test -s "$PATCH"
grep -q 'ezhou-windows-menu' "$PATCH"
grep -q 'ezhou-desktop-new-folder' "$PATCH"
grep -q 'ezhou-desktop-show' "$PATCH"
grep -q 'xfdesktop-settings' "$PATCH"
grep -q '/usr/local/bin/ezhou-portal' "$PATCH"
grep -q 'xfdesktop_file_icon_manager_refresh_icons(fmanager)' "$PATCH"
grep -q 'xfdesktop --arrange' "$PATCH"
grep -q 'g_spawn_command_line_async("/usr/local/bin/ezhou-portal"' "$PATCH"

# The overlay copy is what the chroot hook applies; it must not drift.
cmp -s "$PATCH" \
  "$ROOT/overlay/includes.chroot/usr/local/share/ezhou/windows-compat/xfdesktop-4.18.1-menu.patch" || {
  echo "overlay copy of the xfdesktop menu patch differs from branding/windows-compat" >&2
  exit 1
}

# Every labelled menu item that the C hunks add must have a Simplified Chinese
# translation in po/zh_CN.po inside the same patch. xfdesktop looks the labels
# up through gettext, so an untranslated msgid shows up as English even when
# the whole desktop is running in zh_CN.
grep -q '^+++ b/po/zh_CN.po$' "$PATCH" || {
  echo "xfdesktop menu patch carries no po/zh_CN.po translation" >&2
  exit 1
}

expected_zh() {
  case "$1" in
    '_Refresh') printf '刷新(_R)' ;;
    'Align _Icons') printf '图标对齐(_A)' ;;
    '_New Folder') printf '新建文件夹(_N)' ;;
    'Open _Terminal') printf '打开终端(_T)' ;;
    'Run Windows _Program') printf '运行 Windows 程序(_P)' ;;
    'Desktop _Settings') printf '桌面设置(_S)' ;;
    'Show _Desktop') printf '显示桌面(_D)' ;;
    '_About Ezhou Brand Network') printf '关于鄂州品牌网(_B)' ;;
    *) return 1 ;;
  esac
}

labels=$(grep -o '_("[^"]*")' "$PATCH" | sed 's/^_("//; s/")$//' || true)
count=0
echo "$labels" | while IFS= read -r label; do
  [ -n "$label" ] || continue
  zh=$(expected_zh "$label") || {
    echo "menu label '$label' has no expected Chinese translation" >&2
    exit 1
  }
  grep -A1 '^+msgid "'"$label"'"$' "$PATCH" | grep -qxF '+msgstr "'"$zh"'"' || {
    echo "menu label '$label' is not translated to '$zh' in the patch" >&2
    exit 1
  }
done
count=$(printf '%s\n' "$labels" | grep -c .)
[ "$count" -eq 8 ] || {
  echo "expected 8 translated desktop menu labels, found $count" >&2
  exit 1
}

# The po hunk must add exactly 8 msgid/msgstr pairs.
added_pairs=$(sed -n '/^+++ b\/po\/zh_CN.po$/,$p' "$PATCH" | grep -c '^+msgid ')
[ "$added_pairs" -eq 8 ] || {
  echo "po hunk adds $added_pairs msgids, expected 8" >&2
  exit 1
}

echo "xfdesktop menu patch tests passed"
