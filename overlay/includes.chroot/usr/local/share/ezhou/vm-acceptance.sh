#!/bin/bash
# Run inside the built Ezhou Linux VM (Live or installed) before publishing a
# release. It checks the Windows-like desktop regression points from r41:
# startup menu state, context menu cleanliness, Explorer wrapper, settings
# hub, wallpaper/sort helpers, desktop refresh and common application presence.
set -u

FAIL=0
REPORT="${XDG_CACHE_HOME:-$HOME/.cache}/ezhou-vm-acceptance.txt"
mkdir -p "$(dirname "$REPORT")" 2>/dev/null || true
: > "$REPORT"

check() {
    local name=$1
    shift
    if "$@" >/dev/null 2>&1; then
        echo "OK: $name" | tee -a "$REPORT"
    else
        echo "FAIL: $name" | tee -a "$REPORT"
        FAIL=1
    fi
}

has_text() {
    local file=$1 pattern=$2
    [ -f "$file" ] && grep -Fq -- "$pattern" "$file"
}
has_not_text() {
    local file=$1 pattern=$2
    [ -f "$file" ] && ! grep -Fq -- "$pattern" "$file"
}

THEME_QML=/usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/main.qml
KICKOFF_QML=/usr/share/plasma/plasmoids/org.kde.plasma.kickoff/contents/ui/main.qml
KICKER_RC=/etc/xdg/kicker-extra-favoritesrc

check "context menu has wallpaper settings" has_text "$THEME_QML" 'text: i18n("壁纸设置")'
check "context menu has show desktop" has_text "$THEME_QML" 'text: i18n("显示桌面")'
check "context menu removes align/sort clutter" has_not_text "$THEME_QML" '自动对齐图标'
check "context menu has no sort submenu" has_not_text "$THEME_QML" '按名称排序'
check "context menu keeps About last" bash -c \
    "a=\$(grep -n 'text: i18n(\"关于鄂州品牌网\")' '$THEME_QML' | head -1 | cut -d: -f1); s=\$(grep -n 'text: i18n(\"系统设置\")' '$THEME_QML' | head -1 | cut -d: -f1); [ -n \"\$a\" ] && [ -n \"\$s\" ] && [ \"\$a\" -gt \"\$s\" ]"

check "Kickoff Winux layout patch mounted" has_text "$KICKOFF_QML" 'ezhou-kickoff-menu-v2'
check "Kickoff all apps flat list" has_text "$KICKOFF_QML" 'showAllAppsCategorized: false'
check "Kickoff recent apps enabled" has_text "$KICKOFF_QML" 'showRecentApps: true'
check "Kickoff placeholder disabled" has_text "$KICKOFF_QML" 'showFavoritesPlaceholder: false'
check "Kickoff favorites use XDG semicolon list" has_text "$KICKER_RC" \
    'Prepend=preferred://browser;ezhou-explorer.desktop;org.kde.konsole.desktop;ezhou-ai.desktop;ezhou-app-center.desktop;ezhou-settings.desktop'

check "This PC uses Explorer wrapper without computer protocol" bash -c \
    "grep -q '^Exec=/usr/local/bin/ezhou-explorer /$' \"$HOME/Desktop/my-computer.desktop\" || grep -q '^Exec=/usr/local/bin/ezhou-explorer /$' /etc/skel/Desktop/my-computer.desktop"
check "Explorer maps legacy computer:/ to /" bash -c \
    "out=\$(ezhou-explorer --print-command --json computer:/ 2>/dev/null) && echo \"\$out\" | grep -q '\"/\"'"
check "Explorer defaults show places sidebar" has_text /etc/skel/.config/dolphinrc 'ShowFullPath=false'
check "Explorer state shows PlacesPanel" bash -c \
    "grep -q '^visible=true$' /etc/skel/.local/state/dolphin/dolphinstaterc"

check "settings hub categories" bash -c \
    "out=\$(ezhou-settings --list --json) && echo \"\$out\" | grep -q '\"id\": \"system\"' && echo \"\$out\" | grep -q '\"id\": \"personalization\"'"
check "settings hub searches wallpaper" bash -c \
    "out=\$(ezhou-settings --search 壁纸 --json) && echo \"\$out\" | grep -q '\"id\": \"wallpaper\"'"
check "wallpaper settings CLI" bash -c \
    "out=\$(ezhou-wallpaper-settings --get --json) && echo \"\$out\" | grep -q '\"ok\": true'"
check "desktop icons sort script dry-run" bash -c \
    "out=\$(ezhou-desktop-icons sort name --dry-run --json) && echo \"\$out\" | grep -q '\"sort_mode\": 1'"
check "desktop refresh helper" bash -c \
    "out=\$(ezhou-desktop-refresh --json --no-dbus) && echo \"\$out\" | grep -q '\"ok\": true'"

for app in dolphin konsole kate gwenview okular vlc chromium plasma-discover \
           systemsettings plasma-systemmonitor spectacle ark kcalc kfind fcitx5; do
    check "command available: $app" bash -c "command -v '$app' >/dev/null 2>&1"
done
for entry in org.kde.dolphin.desktop org.kde.konsole.desktop org.kde.kate.desktop \
             org.kde.gwenview.desktop org.kde.okular.desktop vlc.desktop \
             ezhou-browser.desktop ezhou-settings.desktop ezhou-explorer.desktop \
             ezhou-ai.desktop ezhou-app-center.desktop; do
    check "desktop entry: $entry" bash -c \
        "for d in /usr/local/share/applications /usr/share/applications /usr/share/applications/kde6; do [ -f \"\$d/$entry\" ] && exit 0; done; exit 1"
done

if command -v desktop-file-validate >/dev/null 2>&1; then
    while IFS= read -r file; do
        case "$file" in
            /usr/local/share/applications/ezhou-*.desktop|/usr/share/applications/ezhou-*.desktop)
                if ! desktop-file-validate "$file" >/dev/null 2>&1; then
                    echo "FAIL: desktop-file-validate $file" | tee -a "$REPORT"
                    FAIL=1
                fi
                ;;
        esac
    done < <(find /usr/local/share/applications /usr/share/applications -maxdepth 1 -name '*.desktop' 2>/dev/null)
fi

if pgrep -x plasmashell >/dev/null 2>&1; then
    echo "OK: plasmashell running" | tee -a "$REPORT"
else
    echo "FAIL: plasmashell not running" | tee -a "$REPORT"
    FAIL=1
fi

echo "Report: $REPORT"
exit "$FAIL"
