#!/usr/bin/env bash
# Verify that the built ISO is a KDE Plasma system with the Ezhou branding.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

ISO="$(ls -t output/*.iso 2>/dev/null | head -n 1 || true)"
if [ -z "$ISO" ] || [ ! -f "$ISO" ]; then
  echo "No ISO under output/; run build.sh first." >&2
  exit 1
fi

TMP="$(mktemp -d)"
# xorriso restores the ISO's original permissions. Platform GRUB files can be
# read-only (and directories non-writable), so a plain `rm -rf` leaves the temp
# tree behind when verify.sh runs as a non-root user. Make it writable first.
trap 'chmod -R u+rwX "$TMP" 2>/dev/null || true; rm -rf "$TMP" 2>/dev/null || true' EXIT

SQUASHFS=""
mkdir -p "$TMP/live"
if xorriso -osirrox on -indev "$ISO" -extract /live "$TMP/live" >/dev/null 2>&1; then
  SQUASHFS="$(find "$TMP/live" -type f -name filesystem.squashfs | head -n 1)"
fi
if [ -z "$SQUASHFS" ] || [ ! -f "$SQUASHFS" ]; then
  echo "filesystem.squashfs not found inside $ISO" >&2
  exit 1
fi

unsquashfs -l "$SQUASHFS" > "$TMP/fs.list" 2>/dev/null || true
if [ ! -s "$TMP/fs.list" ]; then
  echo "could not list $SQUASHFS" >&2
  exit 1
fi

echo "--- critical files ---"
required=(
  usr/bin/plasmashell
  usr/bin/kscreen-doctor
  usr/lib/live/config/0030-user-setup
  usr/bin/sddm
  etc/sddm.conf
  usr/local/libexec/ezhou-force-x11-session
  usr/share/wayland-sessions/plasma.desktop.disabled
  usr/bin/dolphin
  usr/bin/konsole
  usr/bin/plasma-discover
  usr/bin/plasma-systemmonitor
  usr/share/applications/org.kde.plasma-systemmonitor.desktop
  usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml
  usr/bin/calamares
  etc/sddm.conf.d/10-ezhou.conf
  usr/share/sddm/themes/ezhou/theme.conf
  usr/share/backgrounds/ezhou/login-background.png
  usr/share/backgrounds/ezhou/wallpaper.png
  etc/skel/.config/kdeglobals
  etc/skel/.config/kwinrc
  etc/xdg/kwinrc
  etc/skel/.config/plasmarc
  etc/skel/.config/ksplashrc
  etc/skel/.config/kwalletrc
  usr/share/plasma/desktoptheme/Fluent-light/plasmarc
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/layouts/org.kde.plasma.desktop-layout.js
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/splash/Splash.qml
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/splash/images/ezhou-logo.png
  usr/share/icons/hicolor/64x64/apps/ezhou-start.png
  usr/share/icons/hicolor/scalable/apps/ezhou-win11-start.svg
  usr/share/icons/hicolor/256x256/apps/ezhou-logo.png
  usr/share/pixmaps/ezhou-logo.png
  usr/share/pixmaps/ezhou-avatar.png
  etc/skel/.face.icon
  usr/local/share/ezhou/brand-icon.png
  etc/calamares/branding/debian/brand-icon.png
  etc/calamares/branding/debian/branding.desc
  etc/calamares/branding/debian/calamares-sidebar.qml
  usr/share/plasma/wallpapers/org.kde.slideshow/metadata.json
  usr/share/plasma/wallpapers/org.kde.potd/metadata.json
  usr/share/plasma/desktoptheme/Fluent-light/metadata.json
  usr/share/aurorae/themes/Fluent-light/metadata.desktop
  usr/share/Kvantum/Fluent/Fluent.kvconfig
  usr/share/Kvantum/Fluent/FluentDark.kvconfig
  usr/share/color-schemes/FluentLight.colors
  usr/share/icons/Fluent/index.theme
  etc/skel/Desktop/ezhou-app-center.desktop
  etc/skel/Desktop/ezhou-ai.desktop
  etc/skel/Desktop/install-ezhou.desktop
  etc/skel/Desktop/ezhou-browser.desktop
  etc/skel/Desktop/my-computer.desktop
  etc/skel/Desktop/trash.desktop
  usr/share/icons/hicolor/scalable/apps/ezhou-computer.svg
  usr/share/icons/hicolor/scalable/apps/ezhou-recycle-bin.svg
  etc/polkit-1/rules.d/49-ezhou-live-software.rules
  usr/share/applications/ezhou-app-center.desktop
  usr/share/applications/ezhou-browser.desktop
  usr/share/applications/ezhou-portal.desktop
  usr/local/share/applications/chromium.desktop
  usr/local/share/ezhou/initial_bookmarks.html
  usr/share/chromium/initial_bookmarks.html
  etc/chromium/policies/managed/ezhou.json
  usr/local/share/applications/ezhou-windows-app.desktop
  usr/local/bin/ezhou-windows-open
  usr/local/bin/ezhou-open-url
  usr/local/bin/ezhou-file-associations
  usr/local/bin/ezhou-package-finalize
  usr/local/bin/ezhou-deb-install
  usr/local/libexec/ezhou-deb-progress
  usr/local/libexec/ezhou-installed-finalize
  usr/local/libexec/ezhou-apt-install
  usr/local/libexec/ezhou-uefi-boot-first
  usr/local/share/ezhou/file-associations.json
  usr/share/applications/ezhou-file-associations.desktop
  usr/share/applications/ezhou-deb-install.desktop
  etc/apt/apt.conf.d/99ezhou-package-finalize
  etc/xdg/autostart/ezhou-file-associations.desktop
  etc/xdg/kcm-about-distrorc
  etc/default/locale
  etc/localtime
  etc/timezone
  usr/share/zoneinfo/Asia/Shanghai
  etc/locale.conf
  etc/environment
  etc/skel/.config/fcitx5/profile
  etc/skel/.config/fcitx5/conf/classicui.conf
  etc/xdg/autostart/ezhou-fcitx5.desktop
  usr/bin/fcitx5
  usr/bin/fcitx5-configtool
  usr/bin/fcitx5-config-qt
  usr/lib/x86_64-linux-gnu/qt6/plugins/plasma/kcms/systemsettings/kcm_fcitx5.so
  usr/share/applications/kcm_fcitx5.desktop
  usr/local/share/applications/ezhou-pinyin.desktop
  usr/local/libexec/ezhou-brand-surfaces
  usr/local/share/ezhou/i18n/zh_CN-brand.rules
  usr/share/icons/breeze_cursors/index.theme
  usr/share/locale/zh_CN/LC_MESSAGES/fcitx5.mo
  usr/share/locale/zh_CN/LC_MESSAGES/fcitx5-configtool.mo
  usr/share/locale/zh_CN/LC_MESSAGES/kcm_fcitx5.mo
  usr/share/locale/zh_CN/LC_MESSAGES/kcm_about-distro.mo
  usr/share/locale/zh_CN/LC_MESSAGES/plasma-discover.mo
  usr/local/share/ezhou/app-center-catalog.txt
  etc/fonts/conf.d/69-ezhou-wps-fonts.conf
  usr/share/fonts/truetype/wqy/wqy-microhei.ttc
  usr/share/fonts/truetype/wqy/wqy-zenhei.ttc
  usr/share/fonts/truetype/arphic/uming.ttc
  usr/share/fonts/truetype/arphic/ukai.ttc
  etc/skel/.config/fcitx5/config
  usr/local/bin/ezhou-fcitx5-start
  usr/local/libexec/ezhou-fcitx-hotkeys
  etc/xdg/autostart/ezhou-new-app-favorites.desktop
  etc/xdg/autostart/ezhou-wallpaper-style.desktop
  etc/xdg/autostart/ezhou-kwin-software-guard.desktop
  usr/local/bin/ezhou-favorite-apps-start
  usr/local/bin/ezhou-sync-favorites
  usr/local/bin/ezhou-wallpaper-style
  usr/local/bin/ezhou-kwin-software-guard
  usr/local/bin/ezhou-ai
  usr/local/bin/ezhou-app-center
  usr/local/libexec/ezhou-live-memory
  usr/local/libexec/ezhou-live-lockscreen
  etc/systemd/system/ezhou-live-memory.service
  etc/systemd/system/ezhou-live-lockscreen.service
  etc/systemd/system/multi-user.target.wants/ezhou-live-memory.service
  etc/systemd/system/multi-user.target.wants/ezhou-live-lockscreen.service
  usr/share/ezhou/live/MainBlock-prefilled.qml
  usr/share/ezhou/live/LockScreenUi-live.qml
  usr/local/bin/ezhou-ai-desktop
  usr/local/lib/ezhou-ai/llama/llama-server
  etc/systemd/user/ezhou-ai-server.service
  etc/systemd/user/ezhou-ai-idle.service
  etc/systemd/user/ezhou-ai-idle.timer
  etc/systemd/user/timers.target.wants/ezhou-ai-idle.timer
  usr/share/applications/ezhou-ai.desktop
  usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc
  usr/bin/pdftotext
  usr/bin/tesseract
  usr/lib/python3/dist-packages/openpyxl/__init__.py
  usr/lib/python3/dist-packages/docx/__init__.py
  etc/systemd/user/ezhou-app-favorites.path
  etc/systemd/user/ezhou-app-favorites.service
  etc/systemd/user/default.target.wants/ezhou-app-favorites.path
  usr/share/ezhou/known-applications.txt
  usr/bin/xdg-user-dir
  usr/lib/x86_64-linux-gnu/qt6/qml/Qt/labs/platform/qmldir
  usr/sbin/mkfs.fat
  usr/lib/chromium/locales/zh-CN.pak
  etc/calamares/settings.conf
  etc/calamares/modules/shellprocess.conf
  etc/calamares/modules/users.conf
  etc/calamares/modules/locale.conf
  etc/calamares/modules/partition.conf
  usr/lib/grub/x86_64-efi/modinfo.sh
  usr/lib/grub/i386-pc/modinfo.sh
  usr/sbin/grub-install
  usr/bin/os-prober
  usr/sbin/ntfsresize
  usr/lib/shim/shimx64.efi.signed
  usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed
  etc/calamares/branding/debian/stylesheet.qss
  usr/share/plymouth/themes/ezhou/ezhou.script
  usr/share/plymouth/themes/ezhou/background.png
  usr/share/plymouth/themes/ezhou/dot.png
  usr/bin/zenity
  usr/bin/python3
  usr/bin/kdialog
  usr/bin/gwenview
  usr/bin/okular
  usr/bin/vlc
  usr/bin/readelf
  usr/bin/pkcon
  usr/bin/xdg-mime
  usr/bin/desktop-file-validate
  usr/bin/unsquashfs
  usr/local/bin/ezhou-browser-preload
  etc/xdg/autostart/ezhou-browser-preload.desktop
  usr/local/libexec/ezhou-app-menu-visibility
  usr/local/libexec/ezhou_store_catalog.py
  usr/local/libexec/ezhou-build-store-catalog.py
  usr/local/share/ezhou/store-catalog.json
  usr/local/libexec/ezhou-flatpak-update
  etc/systemd/system/ezhou-flatpak-update.service
  etc/systemd/system/ezhou-flatpak-update.timer
  etc/apt/apt.conf.d/20auto-upgrades
  etc/apt/apt.conf.d/51ezhou-unattended-upgrades
  usr/local/libexec/ezhou-memory-tune
  etc/systemd/system/ezhou-memory-tune.service
  etc/systemd/system/multi-user.target.wants/ezhou-memory-tune.service
  etc/sysctl.d/90-ezhou-performance.conf
  etc/xdg/baloofilerc
  etc/systemd/user/kde-baloo.service
  etc/systemd/system/NetworkManager-wait-online.service
  usr/lib/systemd/system/systemd-timesyncd.service
  etc/systemd/timesyncd.conf.d/10-ezhou-ntp.conf
  etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service
  etc/adjtime
)
fail=0
for p in "${required[@]}"; do
  if grep -q "squashfs-root/$p\$" "$TMP/fs.list"; then
    echo "  OK: $p"
  else
    echo "  FAIL: missing $p" >&2
    fail=1
  fi
done

echo "--- no XFCE remnants ---"
# Icon artwork is not a desktop. Plasma Discover's AppStream catalog ships icons
# for every package in the suite (installed or not), and breeze-icon-theme
# carries place icons named after XFCE apps (org.xfce.gigolo.svg). The Fluent
# GTK theme also bundles xfwm4 decoration images as artwork even though XFCE is
# not installed. Those are catalog/theme files, so only runtime paths count.
xfce_hits="$(grep -Ei 'squashfs-root/.*(xfce|xfdesktop|xfwm4|thunar|whisker|lightdm|picom([^a-z]|$))' "$TMP/fs.list" \
  | grep -vE '^squashfs-root/(var/lib/swcatalog|var/lib/flatpak/appstream2?|usr/share/icons|usr/share/themes/Fluent[^/]*)/' || true)"
if [ -n "$xfce_hits" ]; then
  echo "  FAIL: XFCE/LightDM/picom runtime files are still in the image" >&2
  # `|| true` keeps pipefail from turning head's early exit (SIGPIPE on a long
  # hit list) into a silent 141 abort of the whole verification.
  printf '%s\n' "$xfce_hits" | head -20 >&2 || true
  fail=1
else
  echo "  OK: no XFCE/LightDM/picom runtime files"
fi

# The authoritative check: what the image's own dpkg database says is present.
# A stray file is cosmetic; an installed xfce4/thunar/lightdm package means the
# KDE session shares the image with a second desktop, and a package left in the
# "config-files" state means a purge did not finish.
unsquashfs -f -d "$TMP/pkgdb" "$SQUASHFS" var/lib/dpkg/status >/dev/null 2>&1 || true
if [ -f "$TMP/pkgdb/var/lib/dpkg/status" ]; then
  xfce_rows="$(awk '
    BEGIN { RS = ""; FS = "\n" }
    {
      pkg = ""; state = ""
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^Package: /) pkg = substr($i, 10)
        if ($i ~ /^Status: /)  state = $i
      }
      if (pkg ~ /^(xfce4.*|xfdesktop4|xfwm4|thunar|thunar-.*|lightdm|lightdm-.*|picom|whisker.*)$/) {
        if (state ~ /install ok installed$/)      print "installed " pkg
        else if (state ~ /config-files$/)         print "leftover " pkg
      }
    }' "$TMP/pkgdb/var/lib/dpkg/status" | sort -u)"
  xfce_installed="$(printf '%s\n' "$xfce_rows" | grep '^installed ' | cut -d' ' -f2 || true)"
  xfce_leftover="$(printf '%s\n' "$xfce_rows" | grep '^leftover ' | cut -d' ' -f2 || true)"
  if [ -n "$xfce_installed" ]; then
    echo "  FAIL: XFCE/LightDM packages are installed in the image:" >&2
    printf '%s\n' "$xfce_installed" | while IFS= read -r p; do echo "    $p" >&2; done
    fail=1
  else
    echo "  OK: no XFCE/LightDM/picom packages installed"
  fi
  if [ -n "$xfce_leftover" ]; then
    echo "  FAIL: XFCE/LightDM packages still have config files in the image:" >&2
    printf '%s\n' "$xfce_leftover" | while IFS= read -r p; do echo "    $p" >&2; done
    fail=1
  fi
else
  echo "  WARN: could not read the image dpkg status; package check skipped" >&2
fi
if [ -f "$TMP/pkgdb/var/lib/dpkg/status" ] \
  && grep -q '^Package: libreoffice' "$TMP/pkgdb/var/lib/dpkg/status"; then
  echo "  FAIL: LibreOffice is still present in the image" >&2
  fail=1
else
  echo "  OK: LibreOffice was removed"
fi
if [ -f "$TMP/pkgdb/var/lib/dpkg/status" ]; then
  leftover_slim=""
  for pkg in firmware-marvell-prestera firmware-nvidia-tesla-535-gsp \
             firmware-cavium firmware-netronome firmware-netxen \
             firmware-qlogic firmware-myricom firmware-bnx2x \
             firmware-linux-nonfree firmware-linux sassc; do
    if grep -q "^Package: ${pkg}$" "$TMP/pkgdb/var/lib/dpkg/status"; then
      leftover_slim="${leftover_slim} ${pkg}"
    fi
  done
  if [ -n "$leftover_slim" ]; then
    echo "  FAIL: size-optimization packages are still in the image:${leftover_slim}" >&2
    fail=1
  else
    echo "  OK: server-only firmware and build-only sassc are removed"
  fi
fi
if grep -q 'squashfs-root/usr/bin/gnome-shell$' "$TMP/fs.list"; then
  echo "  FAIL: GNOME Shell is still installed" >&2
  fail=1
else
  echo "  OK: GNOME Shell not installed"
fi
if grep -qE 'squashfs-root/.*(Windows-7|win7-icons|aerobird|selawik)' "$TMP/fs.list"; then
  echo "  FAIL: legacy Windows 7 assets found" >&2
  fail=1
else
  echo "  OK: no legacy Windows 7 assets"
fi

echo "--- runtime helpers ---"
mkdir -p "$TMP/root"
unsquashfs -f -d "$TMP/root" "$SQUASHFS" \
  usr/local/bin/ezhou-about \
  usr/local/bin/ezhou-kde-defaults \
  usr/local/bin/ezhou-desktop-refresh \
  usr/local/bin/ezhou-desktop-terminal \
  usr/local/bin/ezhou-portal \
  usr/local/bin/ezhou-open-url \
  usr/local/bin/ezhou-file-associations \
  usr/local/bin/ezhou-package-finalize \
  usr/local/bin/ezhou-deb-install \
  usr/local/libexec/ezhou-deb-progress \
  usr/local/libexec/ezhou-installed-finalize \
  usr/local/libexec/ezhou-apt-install \
  usr/local/libexec/ezhou-uefi-boot-first \
  usr/lib/live/config/0030-user-setup \
  usr/lib/live/config/0085-sddm \
  etc/sddm.conf \
  usr/share/sddm/scripts/Xsetup \
  etc/plymouth/plymouthd.conf \
  etc/default/grub \
  usr/share/applications/systemsettings.desktop \
  usr/share/applications/org.kde.plasma-systemmonitor.desktop \
  usr/local/libexec/ezhou-app-menu-visibility \
  usr/local/libexec/ezhou_store_catalog.py \
  usr/local/libexec/ezhou-build-store-catalog.py \
  usr/local/share/ezhou/store-catalog.json \
  usr/local/libexec/ezhou-flatpak-update \
  etc/systemd/system/ezhou-flatpak-update.service \
  etc/systemd/system/ezhou-flatpak-update.timer \
  etc/systemd/system/timers.target.wants/ezhou-flatpak-update.timer \
  etc/systemd/system/timers.target.wants/apt-daily.timer \
  etc/systemd/system/timers.target.wants/apt-daily-upgrade.timer \
  etc/apt/apt.conf.d/20auto-upgrades \
  etc/apt/apt.conf.d/51ezhou-unattended-upgrades \
  usr/local/bin/ezhou-browser-preload \
  etc/xdg/autostart/ezhou-browser-preload.desktop \
  usr/local/libexec/ezhou-memory-tune \
  etc/systemd/system/ezhou-memory-tune.service \
  etc/sysctl.d/90-ezhou-performance.conf \
  etc/xdg/baloofilerc \
  etc/xdg/autostart/baloo_file.desktop \
  etc/systemd/user/kde-baloo.service \
  etc/systemd/system/NetworkManager-wait-online.service \
  usr/lib/systemd/system/systemd-timesyncd.service \
  etc/systemd/timesyncd.conf.d/10-ezhou-ntp.conf \
  etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service \
  etc/adjtime \
  usr/share/plymouth/themes/ezhou/ezhou.script \
  etc/skel/.config/kdeglobals \
  etc/skel/.config/kwinrc \
  etc/xdg/kwinrc \
  etc/xdg/kcm-about-distrorc \
  etc/skel/.config/plasmarc \
  etc/skel/.config/ksplashrc \
  etc/skel/.config/kwalletrc \
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/layouts/org.kde.plasma.desktop-prelayout.js \
  usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml \
  etc/xdg/kicker-extra-favoritesrc \
  etc/apt/apt.conf.d/99ezhou-package-finalize \
  etc/chromium/policies/managed/ezhou.json \
  usr/share/Kvantum/Fluent/Fluent.kvconfig \
  usr/share/Kvantum/Fluent/FluentDark.kvconfig \
  etc/xdg/mimeapps.list \
  etc/skel/.config/gtk-3.0/settings.ini \
  etc/skel/.config/gtk-4.0/settings.ini \
  etc/skel/Desktop/my-computer.desktop \
  etc/skel/Desktop/trash.desktop \
  etc/skel/Desktop/ezhou-ai.desktop \
  etc/skel/.config/fcitx5/profile \
  etc/skel/.config/fcitx5/conf/classicui.conf \
  etc/skel/.config/fcitx5/config \
  etc/xdg/autostart/ezhou-fcitx5.desktop \
  etc/xdg/autostart/ezhou-new-app-favorites.desktop \
  etc/xdg/autostart/ezhou-wallpaper-style.desktop \
  etc/xdg/autostart/ezhou-kwin-software-guard.desktop \
  etc/xdg/autostart/org.kde.discover.notifier.desktop \
  usr/local/bin/ezhou-fcitx5-start \
  usr/local/bin/ezhou-favorite-apps-start \
  usr/local/bin/ezhou-sync-favorites \
  usr/local/bin/ezhou-wallpaper-style \
  usr/local/bin/ezhou-kwin-software-guard \
  usr/local/bin/ezhou-ai \
  usr/local/bin/ezhou-ai-desktop \
  usr/local/bin/ezhou-app-center \
  usr/local/bin/ezhou-start-position \
  usr/local/libexec/ezhou-live-memory \
  usr/local/libexec/ezhou-live-lockscreen \
  etc/systemd/system/ezhou-live-memory.service \
  etc/systemd/system/ezhou-live-lockscreen.service \
  etc/systemd/system/multi-user.target.wants/ezhou-live-memory.service \
  etc/systemd/system/multi-user.target.wants/ezhou-live-lockscreen.service \
  usr/share/ezhou/live/MainBlock-prefilled.qml \
  usr/share/ezhou/live/LockScreenUi-live.qml \
  usr/share/plasma/shells/org.kde.plasma.desktop/contents/lockscreen/MainBlock.qml \
  usr/share/plasma/shells/org.kde.plasma.desktop/contents/lockscreen/LockScreenUi.qml \
  etc/calamares/modules/shellprocess.conf \
  etc/calamares/modules/users.conf \
  etc/calamares/modules/locale.conf \
  etc/calamares/modules/partition.conf \
  etc/calamares/settings.conf \
  etc/systemd/user/ezhou-ai-server.service \
  etc/systemd/user/ezhou-ai-idle.service \
  etc/systemd/user/ezhou-ai-idle.timer \
  etc/systemd/user/timers.target.wants/ezhou-ai-idle.timer \
  usr/share/applications/ezhou-ai.desktop \
  usr/local/libexec/ezhou-fcitx-hotkeys \
  etc/systemd/user/ezhou-app-favorites.path \
  etc/systemd/user/ezhou-app-favorites.service \
  usr/share/ezhou/known-applications.txt \
  etc/xdg/autostart/ezhou-file-associations.desktop \
  etc/polkit-1/rules.d/49-ezhou-live-software.rules \
  etc/default/locale \
  etc/localtime \
  etc/timezone \
  etc/locale.conf \
  etc/environment \
  etc/sddm.conf.d/10-ezhou.conf \
  usr/share/applications/ezhou-app-center.desktop \
  usr/share/applications/ezhou-browser.desktop \
  usr/share/applications/ezhou-portal.desktop \
  usr/local/share/applications/chromium.desktop \
  usr/share/chromium/initial_bookmarks.html \
  usr/share/applications/ezhou-deb-install.desktop \
  usr/share/applications/ezhou-file-associations.desktop \
  usr/local/share/applications/ezhou-windows-app.desktop \
  usr/local/bin/ezhou-windows-open \
  usr/share/applications/kcm_fcitx5.desktop \
  usr/share/applications/fcitx5-configtool.desktop \
  usr/local/share/applications/ezhou-pinyin.desktop \
  usr/local/share/ezhou/file-associations.json \
  usr/share/icons/breeze_cursors/index.theme \
  usr/share/locale/zh_CN/LC_MESSAGES/fcitx5.mo \
  usr/share/locale/zh_CN/LC_MESSAGES/fcitx5-configtool.mo \
  usr/share/locale/zh_CN/LC_MESSAGES/kcm_fcitx5.mo \
  usr/share/locale/zh_CN/LC_MESSAGES/kcm_about-distro.mo \
  usr/share/locale/zh_CN/LC_MESSAGES/plasma-discover.mo \
  usr/local/share/ezhou/app-center-catalog.txt \
  etc/fonts/conf.d/69-ezhou-wps-fonts.conf \
  usr/share/fonts/truetype/wqy/wqy-microhei.ttc \
  usr/share/fonts/truetype/wqy/wqy-zenhei.ttc \
  usr/share/fonts/truetype/arphic/uming.ttc \
  usr/share/fonts/truetype/arphic/ukai.ttc \
  usr/share/pixmaps/ezhou-logo.png \
  usr/share/pixmaps/ezhou-avatar.png \
  etc/skel/.face.icon \
  usr/share/icons/hicolor/256x256/apps/ezhou-logo.png \
  usr/local/share/ezhou/brand-icon.png \
  etc/calamares/branding/debian/brand-icon.png \
  etc/calamares/branding/debian/branding.desc \
  etc/calamares/branding/debian/calamares-sidebar.qml \
  usr/share/plasma/wallpapers/org.kde.slideshow/metadata.json \
  usr/share/plasma/wallpapers/org.kde.potd/metadata.json \
  usr/local/bin/ezhou-installer \
  usr/share/backgrounds/ezhou/login-background.png \
  usr/share/backgrounds/ezhou/wallpaper.png 2>/dev/null || true

if [ ! -e "$TMP/root/etc/apt/apt.conf.d/99-ezhou-no-dep11-icons" ] \
  && grep -q 'squashfs-root/var/lib/swcatalog/icons/.*\.png$' "$TMP/fs.list"; then
  echo "  OK: AppStream icon catalog is installed"
else
  echo "  FAIL: AppStream icons are missing; Discover cannot show app artwork" >&2
  fail=1
fi

for f in usr/local/bin/ezhou-about usr/local/bin/ezhou-kde-defaults; do
  if [ -x "$TMP/root/$f" ]; then
    echo "  OK: $f executable"
  else
    echo "  FAIL: $f missing or not executable" >&2
    fail=1
  fi
done
if grep -q 'exec konsole' "$TMP/root/usr/local/bin/ezhou-desktop-terminal" 2>/dev/null; then
  echo "  OK: desktop terminal uses Konsole"
else
  echo "  FAIL: desktop terminal is not using Konsole" >&2
  fail=1
fi
if grep -q '^Exec=/usr/local/bin/ezhou-app-center$' "$TMP/root/usr/share/applications/ezhou-app-center.desktop" 2>/dev/null \
  && [ -x "$TMP/root/usr/local/bin/ezhou-app-center" ] \
  && grep -q 'ezhou_store_catalog' "$TMP/root/usr/local/bin/ezhou-app-center" 2>/dev/null \
  && grep -q 'QProgressBar' "$TMP/root/usr/local/bin/ezhou-app-center" 2>/dev/null \
  && grep -q 'ezhou-live-memory' "$TMP/root/usr/local/bin/ezhou-app-center" 2>/dev/null \
  && grep -qF 'ezhou-apt-install' "$TMP/root/usr/local/bin/ezhou-app-center" 2>/dev/null \
  && grep -qF 'CommandWorker(command, self, fallback)' "$TMP/root/usr/local/bin/ezhou-app-center" 2>/dev/null \
  && ! grep -q 'plasma-discover' "$TMP/root/usr/local/bin/ezhou-app-center" 2>/dev/null \
  && grep -qE '^squashfs-root/usr/lib/python3/dist-packages/PyQt6/QtWidgets.*\.so$' "$TMP/fs.list"; then
  echo "  OK: App Center is the simplified category/install/progress store with a system-apt fallback (no Discover pages)"
else
  echo "  FAIL: simplified App Center or PyQt6 is missing" >&2
  fail=1
fi
if [ -f "$TMP/root/usr/local/libexec/ezhou_store_catalog.py" ] \
  && grep -q '^def load_apps' "$TMP/root/usr/local/libexec/ezhou_store_catalog.py" 2>/dev/null \
  && grep -q '^CATEGORY_LABELS' "$TMP/root/usr/local/libexec/ezhou_store_catalog.py" 2>/dev/null \
  && grep -q '^def flatpak_appstream_paths' "$TMP/root/usr/local/libexec/ezhou_store_catalog.py" 2>/dev/null \
  && grep -q 'store-catalog.json' "$TMP/root/usr/local/libexec/ezhou_store_catalog.py" 2>/dev/null \
  && [ -f "$TMP/root/usr/local/share/ezhou/store-catalog.json" ] \
  && grep -qE '^squashfs-root/var/cache/swcatalog/cache/.*\.xb$' "$TMP/fs.list" \
  && python3 - "$TMP/root/usr/local/share/ezhou/store-catalog.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
apps = data.get("apps") or []
counts = data.get("counts") or {}
if len(apps) < 20 or not counts.get("apt") or not counts.get("flatpak"):
    raise SystemExit(1)
labels = {
    "AudioVideo": "影音", "Audio": "影音", "Video": "影音",
    "Development": "开发", "Education": "教育", "Game": "游戏",
    "Graphics": "图形", "Network": "网络", "Office": "办公",
    "Science": "科学", "Settings": "设置", "System": "系统",
    "Utility": "工具",
}
cats = {labels.get(c, "其他") for app in apps for c in app.get("categories") or []}
if len(cats) < 4:
    raise SystemExit(1)
print(f"    store catalog: {len(apps)} apps, counts={counts}, categories={len(cats)}")
PY
  then
  echo "  OK: bundled store catalog is populated (Debian DEP-11 + Flatpak) with categories"
else
  echo "  FAIL: bundled store catalog is missing, empty or lacks categories" >&2
  fail=1
fi
if grep -q '^APT::Periodic::Unattended-Upgrade "1";' "$TMP/root/etc/apt/apt.conf.d/20auto-upgrades" 2>/dev/null \
  && grep -q '^Unattended-Upgrade::Automatic-Reboot "false";' "$TMP/root/etc/apt/apt.conf.d/51ezhou-unattended-upgrades" 2>/dev/null \
  && grep -q '^OnCalendar=weekly$' "$TMP/root/etc/systemd/system/ezhou-flatpak-update.timer" 2>/dev/null \
  && [ -L "$TMP/root/etc/systemd/system/timers.target.wants/ezhou-flatpak-update.timer" ]; then
  echo "  OK: system and Flatpak updates run automatically in the background"
else
  echo "  FAIL: background automatic update configuration is incomplete" >&2
  fail=1
fi
if [ -f "$TMP/root/usr/share/locale/zh_CN/LC_MESSAGES/plasma-discover.mo" ] \
  && grep -q '^squashfs-root/var/lib/swcatalog/icons/.*\.png$' "$TMP/fs.list" \
  && grep -qE '^squashfs-root/var/lib/flatpak/appstream2?/flathub/.*/appstream\.xml(\.gz)?$' "$TMP/fs.list"; then
  echo "  OK: Discover has Chinese translations and both Debian and Flathub artwork catalogs"
else
  echo "  FAIL: Discover translations or application artwork catalogs are missing" >&2
  fail=1
fi
if ! grep -q 'squashfs-root/var/lib/flatpak/app/com.wps.Office/' "$TMP/fs.list" \
  && grep -qx 'com.wps.Office' "$TMP/root/usr/local/share/ezhou/app-center-catalog.txt" \
  && grep -qx 'com.tencent.WeChat' "$TMP/root/usr/local/share/ezhou/app-center-catalog.txt" \
  && grep -qx 'com.visualstudio.code' "$TMP/root/usr/local/share/ezhou/app-center-catalog.txt" \
  && grep -qx 'ai.jan.Jan' "$TMP/root/usr/local/share/ezhou/app-center-catalog.txt"; then
  echo "  OK: WPS is offered in the app center and not preinstalled; WeChat, VS Code and AI apps are listed"
else
  echo "  FAIL: WPS preinstall state or the common-application catalog is wrong" >&2
  fail=1
fi
if [ -f "$TMP/root/etc/fonts/conf.d/69-ezhou-wps-fonts.conf" ] \
  && [ -f "$TMP/root/usr/share/fonts/truetype/wqy/wqy-microhei.ttc" ] \
  && [ -f "$TMP/root/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc" ] \
  && [ -f "$TMP/root/usr/share/fonts/truetype/arphic/uming.ttc" ] \
  && [ -f "$TMP/root/usr/share/fonts/truetype/arphic/ukai.ttc" ]; then
  echo "  OK: WPS uses the synced Chinese font set"
else
  echo "  FAIL: WPS Chinese font aliases or font files are missing" >&2
  fail=1
fi
if grep -q '^Exec=/usr/local/bin/ezhou-open-url %U' "$TMP/root/usr/share/applications/ezhou-browser.desktop" 2>/dev/null \
  && grep -q '^exec /usr/local/bin/ezhou-open-url' "$TMP/root/usr/local/bin/ezhou-portal" 2>/dev/null \
  && grep -q -- '--password-store=basic' "$TMP/root/usr/local/bin/ezhou-open-url" 2>/dev/null \
  && grep -q '^Enabled=false' "$TMP/root/etc/skel/.config/kwalletrc" 2>/dev/null; then
  echo "  OK: Chromium bypasses KWallet and uses local browser storage"
else
  echo "  FAIL: Chromium still requests KDE Wallet encryption" >&2
  fail=1
fi
if grep -q '^Hidden=true' "$TMP/root/usr/local/share/applications/chromium.desktop" 2>/dev/null \
  && grep -q '^NoDisplay=true' "$TMP/root/usr/share/applications/ezhou-portal.desktop" 2>/dev/null; then
  echo "  OK: duplicate Chromium and portal browser entries are hidden"
else
  echo "  FAIL: duplicate browser entries are still visible" >&2
  fail=1
fi
if grep -q '"ManagedBookmarks"' "$TMP/root/etc/chromium/policies/managed/ezhou.json" 2>/dev/null \
  && grep -q '"EditBookmarksEnabled": false' "$TMP/root/etc/chromium/policies/managed/ezhou.json" 2>/dev/null \
  && ! grep -q '<A ' "$TMP/root/usr/share/chromium/initial_bookmarks.html" 2>/dev/null; then
  echo "  OK: browser bookmarks are limited to the managed Ezhou entry"
else
  echo "  FAIL: browser bookmarks still include Debian or unmanaged entries" >&2
  fail=1
fi
if grep -q '^video/mp4=.*vlc' "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null \
  && grep -q '^image/jpeg=.*gwenview' "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null \
  && grep -q '^application/pdf=.*okular' "$TMP/root/etc/xdg/mimeapps.list" 2>/dev/null; then
  echo "  OK: system MIME defaults cover video, image and PDF"
else
  echo "  FAIL: system media MIME defaults are incomplete" >&2
  fail=1
fi
if grep -q '^Exec=/usr/local/bin/ezhou-deb-install --gui %F' "$TMP/root/usr/share/applications/ezhou-deb-install.desktop" 2>/dev/null \
  && grep -q '^MimeType=application/vnd.debian.binary-package;' "$TMP/root/usr/share/applications/ezhou-deb-install.desktop" 2>/dev/null \
  && grep -q 'DPkg::Post-Invoke' "$TMP/root/etc/apt/apt.conf.d/99ezhou-package-finalize" 2>/dev/null; then
  echo "  OK: local deb install and post-install integration are registered"
else
  echo "  FAIL: local deb install integration is incomplete" >&2
  fail=1
fi
if [ -x "$TMP/root/usr/local/bin/ezhou-deb-install" ] \
  && [ -x "$TMP/root/usr/local/libexec/ezhou-deb-progress" ] \
  && [ -x "$TMP/root/usr/local/libexec/ezhou-apt-install" ] \
  && grep -q 'class _Progress' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && grep -q 'def _run_streaming' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && grep -qF 'ezhou-apt-install' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && grep -qF 'system apt fallback succeeded' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && ! grep -q -- '--passivepopup' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && ! grep -qF '_notify(' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && grep -qF 'if not gui and not args.yes and not _confirm(' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && grep -qF 'def _desktop_entry_matches(' "$TMP/root/usr/local/bin/ezhou-deb-install" 2>/dev/null \
  && grep -qF 'setTextVisible(True)' "$TMP/root/usr/local/libexec/ezhou-deb-progress" 2>/dev/null \
  && grep -q 'QProgressBar' "$TMP/root/usr/local/libexec/ezhou-deb-progress" 2>/dev/null; then
  echo "  OK: deb installer shows only a progress window (no pre-confirm or success popup) and matches package-owned desktop entries"
else
  echo "  FAIL: deb installer r49 progress window / desktop entry matching is incomplete" >&2
  fail=1
fi
if [ -x "$TMP/root/usr/local/libexec/ezhou-installed-finalize" ] \
  && [ -x "$TMP/root/usr/local/libexec/ezhou-uefi-boot-first" ] \
  && grep -qF 'ezhou-installed-finalize' "$TMP/root/etc/calamares/modules/shellprocess.conf" 2>/dev/null \
  && grep -qF 'ezhou-uefi-boot-first' "$TMP/root/etc/calamares/modules/shellprocess.conf" 2>/dev/null \
  && grep -qF 'install-ezhou.desktop' "$TMP/root/usr/local/libexec/ezhou-installed-finalize" 2>/dev/null \
  && grep -qF 'install-debian.desktop' "$TMP/root/usr/local/libexec/ezhou-installed-finalize" 2>/dev/null \
  && grep -qF 'debian-live-media.list' "$TMP/root/usr/local/libexec/ezhou-installed-finalize" 2>/dev/null \
  && grep -qF 'trixie-security' "$TMP/root/usr/local/libexec/ezhou-installed-finalize" 2>/dev/null \
  && grep -qF 'efibootmgr -o' "$TMP/root/usr/local/libexec/ezhou-uefi-boot-first" 2>/dev/null \
  && grep -qF 'Ezhou_Linux' "$TMP/root/usr/local/libexec/ezhou-uefi-boot-first" 2>/dev/null \
  && awk '/^  - sources-final$/{s=NR} /^  - shellprocess$/{h=NR} /^  - umount$/{u=NR} END{exit !(s && h && u && s < h && h < u)}' "$TMP/root/etc/calamares/settings.conf" 2>/dev/null; then
  echo "  OK: installed cleanup runs after sources-final, removes live installer icons and guarantees Debian apt sources"
else
  echo "  FAIL: installed cleanup/apt-source finalization is missing or misordered" >&2
  fail=1
fi
if grep -q -- '--groups' "$TMP/root/usr/lib/live/config/0030-user-setup" 2>/dev/null \
  && grep -q 'useradd' "$TMP/root/usr/lib/live/config/0030-user-setup" \
  && ! grep -q 'user-setup-apply' "$TMP/root/usr/lib/live/config/0030-user-setup"; then
  echo "  OK: Live user setup uses one useradd call"
else
  echo "  FAIL: slow live-config user setup is still active" >&2
  fail=1
fi
locale_files="$(grep -Ei 'squashfs-root/usr/lib/locale/.*(zh_CN|locale-archive)' "$TMP/fs.list" | head -8 || true)"
if grep -q '^LANG=zh_CN.UTF-8' "$TMP/root/etc/locale.conf" 2>/dev/null \
  && grep -q '^GTK_IM_MODULE=fcitx' "$TMP/root/etc/environment" 2>/dev/null \
  && [ -n "$locale_files" ]; then
  echo "  OK: Chinese locale and fcitx5 environment"
else
  echo "  FAIL: Chinese locale / fcitx5 environment missing" >&2
  echo "    locale files: ${locale_files:-none}" >&2
  echo "    /etc/locale.conf: $(tr '\n' ' ' < "$TMP/root/etc/locale.conf" 2>/dev/null || true)" >&2
  echo "    /etc/environment: $(tr '\n' ' ' < "$TMP/root/etc/environment" 2>/dev/null || true)" >&2
  fail=1
fi
FCITX_PROFILE="$TMP/root/etc/skel/.config/fcitx5/profile"
FCITX_CLASSICUI="$TMP/root/etc/skel/.config/fcitx5/conf/classicui.conf"
FCITX_CONFIG="$TMP/root/etc/skel/.config/fcitx5/config"
FCITX_AUTOSTART="$TMP/root/etc/xdg/autostart/ezhou-fcitx5.desktop"
if grep -q '^DefaultIM=pinyin$' "$FCITX_PROFILE" 2>/dev/null \
  && grep -q '^Name=keyboard-us$' "$FCITX_PROFILE" 2>/dev/null \
  && grep -q '^Name=pinyin$' "$FCITX_PROFILE" 2>/dev/null \
  && grep -q '^PreferTextIcon=True$' "$FCITX_CLASSICUI" 2>/dev/null \
  && grep -q '^UseInputMethodLanguageToDisplayText=True$' "$FCITX_CLASSICUI" 2>/dev/null \
  && grep -q '^Exec=/usr/local/bin/ezhou-fcitx5-start$' "$FCITX_AUTOSTART" 2>/dev/null \
  && grep -q '^1=Super+space$' "$FCITX_CONFIG" 2>/dev/null \
  && grep -q '^1=Shift_R$' "$FCITX_CONFIG" 2>/dev/null \
  && grep -q '^ActiveByDefault=True$' "$FCITX_CONFIG" 2>/dev/null \
  && [ -x "$TMP/root/usr/local/bin/ezhou-fcitx5-start" ] \
  && [ -x "$TMP/root/usr/local/libexec/ezhou-fcitx-hotkeys" ] \
  && grep -q '^OnlyShowIn=KDE;$' "$FCITX_AUTOSTART" 2>/dev/null \
  && grep -Fqx 'Name[zh_CN]=鄂州拼音' "$FCITX_AUTOSTART" 2>/dev/null \
  && ! grep -Eq '^(Name|Comment)(\[zh_CN\])?=.*Fcitx' "$FCITX_AUTOSTART" 2>/dev/null; then
  echo "  OK: Ezhou Pinyin defaults, autostart and bilingual text tray indicator are complete"
else
  echo "  FAIL: Ezhou Pinyin profile, autostart or text tray icon is incomplete" >&2
  fail=1
fi
FCITX_KCM="$TMP/root/usr/share/applications/kcm_fcitx5.desktop"
FCITX_SETTINGS="$TMP/root/usr/local/share/applications/ezhou-pinyin.desktop"
FCITX_CURSOR="$TMP/root/usr/share/icons/breeze_cursors/index.theme"
if [ -f "$FCITX_KCM" ] \
  && grep -Fqx 'Name=Ezhou Pinyin' "$FCITX_KCM" \
  && grep -Fqx 'Name[zh_CN]=鄂州拼音' "$FCITX_KCM" \
  && ! grep -Eq '^(Name|GenericName|Comment)(\[zh_CN\])?=.*(Fcitx|KDE|Plasma)' "$FCITX_KCM" \
  && grep -Fqx 'Name[zh_CN]=鄂州拼音' "$FCITX_SETTINGS" \
  && grep -Fqx 'Exec=/usr/bin/fcitx5-configtool' "$FCITX_SETTINGS" \
  && grep -Fqx 'Name[zh_CN]=鄂州指针' "$FCITX_CURSOR"; then
  echo "  OK: visible Pinyin and pointer-theme labels are Ezhou-branded"
else
  echo "  FAIL: visible Pinyin configuration entry or pointer label still exposes upstream branding" >&2
  fail=1
fi
FCITX_DOMAIN="$TMP/root/usr/share/locale/zh_CN/LC_MESSAGES/fcitx5.mo"
FCITX_TOOL_DOMAIN="$TMP/root/usr/share/locale/zh_CN/LC_MESSAGES/fcitx5-configtool.mo"
FCITX_KCM_DOMAIN="$TMP/root/usr/share/locale/zh_CN/LC_MESSAGES/kcm_fcitx5.mo"
ABOUT_DOMAIN="$TMP/root/usr/share/locale/zh_CN/LC_MESSAGES/kcm_about-distro.mo"
if grep -aq '输入法面板' "$FCITX_DOMAIN" 2>/dev/null \
  && ! grep -aq 'KDE 输入法面板' "$FCITX_DOMAIN" 2>/dev/null \
  && grep -aq '鄂州拼音设置' "$FCITX_TOOL_DOMAIN" 2>/dev/null \
  && ! grep -aq 'Fcitx 5 配置' "$FCITX_TOOL_DOMAIN" 2>/dev/null \
  && grep -aq '配置鄂州拼音' "$FCITX_KCM_DOMAIN" 2>/dev/null \
  && ! grep -aq '配置 Fcitx 5' "$FCITX_KCM_DOMAIN" 2>/dev/null \
  && grep -aq '桌面环境版本：' "$ABOUT_DOMAIN" 2>/dev/null \
  && ! grep -aq 'KDE Plasma 版本：' "$ABOUT_DOMAIN" 2>/dev/null; then
  echo "  OK: Pinyin and About-system UI catalogs use Ezhou wording"
else
  echo "  FAIL: branded Chinese catalogs for Pinyin or About-system were not applied" >&2
  fail=1
fi
if [ -s "$TMP/root/usr/share/ezhou/known-applications.txt" ] \
  && grep -qx 'ezhou-browser.desktop' "$TMP/root/usr/share/ezhou/known-applications.txt" 2>/dev/null \
  && [ -x "$TMP/root/usr/local/bin/ezhou-sync-favorites" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-favorite-apps-start" ] \
  && grep -q '^PathChanged=/usr/share/applications$' "$TMP/root/etc/systemd/user/ezhou-app-favorites.path" 2>/dev/null \
  && grep -q '^ExecStart=/usr/local/bin/ezhou-sync-favorites --quiet --restart$' "$TMP/root/etc/systemd/user/ezhou-app-favorites.service" 2>/dev/null \
  && grep -q '^Exec=/usr/local/bin/ezhou-favorite-apps-start$' "$TMP/root/etc/xdg/autostart/ezhou-new-app-favorites.desktop" 2>/dev/null; then
  echo "  OK: newly installed applications are added to Kickoff favorites"
else
  echo "  FAIL: automatic Kickoff favorites integration is incomplete" >&2
  fail=1
fi
if [ -x "$TMP/root/usr/local/bin/ezhou-wallpaper-style" ] \
  && grep -Fq 'd.writeConfig("Image", "file:///usr/share/backgrounds/ezhou/wallpaper.png")' "$TMP/root/usr/local/bin/ezhou-wallpaper-style" 2>/dev/null \
  && grep -q 'd.writeConfig("FillMode", 2)' "$TMP/root/usr/local/bin/ezhou-wallpaper-style" 2>/dev/null \
  && grep -q '^Exec=/usr/local/bin/ezhou-wallpaper-style$' "$TMP/root/etc/xdg/autostart/ezhou-wallpaper-style.desktop" 2>/dev/null; then
  echo "  OK: desktop wallpaper plugin and crop style migration is installed"
else
  echo "  FAIL: desktop wallpaper style migration is missing" >&2
  fail=1
fi
if ! grep -q 'DETAIL=' "$TMP/root/usr/local/bin/ezhou-installer" 2>/dev/null \
  && grep -q '暂时无法启动安装程序' "$TMP/root/usr/local/bin/ezhou-installer" 2>/dev/null; then
  echo "  OK: installer failure dialog does not echo raw Qt/KDE/Calamares logs"
else
  echo "  FAIL: installer failure dialog can still expose raw upstream diagnostics" >&2
  fail=1
fi
WINDOWS_MENU="$TMP/root/usr/local/share/applications/ezhou-windows-app.desktop"
WINDOWS_OPEN="$TMP/root/usr/local/bin/ezhou-windows-open"
if grep -Fqx 'Name[zh_CN]=打开 Windows 程序' "$WINDOWS_MENU" 2>/dev/null \
  && ! grep -Eq '^(Name|Comment|Keywords)(\[zh_CN\])?=.*(Bottles|Wine|Flatpak)' "$WINDOWS_MENU" 2>/dev/null \
  && ! grep -q 'DETAIL=' "$WINDOWS_OPEN" 2>/dev/null \
  && grep -q 'Windows 兼容运行环境尚未就绪' "$WINDOWS_OPEN" 2>/dev/null; then
  echo "  OK: Windows compatibility launcher and error dialogs are branded"
else
  echo "  FAIL: Windows compatibility entry or error dialog exposes upstream internals" >&2
  fail=1
fi
if grep -q '^\[Theme\]' "$TMP/root/etc/sddm.conf.d/10-ezhou.conf" 2>/dev/null \
  && grep -q '^Current=ezhou' "$TMP/root/etc/sddm.conf.d/10-ezhou.conf" 2>/dev/null; then
  echo "  OK: SDDM branded theme configured"
else
  echo "  FAIL: SDDM theme configuration missing" >&2
  fail=1
fi
live_x11_ok=0
main_x11_ok=0
wayland_disabled_ok=0
grep -A2 '/usr/bin/startplasma-x11)' "$TMP/root/usr/lib/live/config/0085-sddm" 2>/dev/null \
  | grep -q 'LIVE_SESSION="plasmax11.desktop"' && live_x11_ok=1
grep -q '^Session=plasmax11.desktop$' "$TMP/root/etc/sddm.conf" 2>/dev/null \
  && main_x11_ok=1
if ! grep -q '^squashfs-root/usr/share/wayland-sessions/plasma.desktop$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/share/wayland-sessions/plasma.desktop.disabled$' "$TMP/fs.list"; then
  wayland_disabled_ok=1
fi
if [ "$live_x11_ok" = 1 ] && [ "$main_x11_ok" = 1 ] && [ "$wayland_disabled_ok" = 1 ]; then
  echo "  OK: live-config and SDDM select the real Plasma X11 session"
else
  echo "  FAIL: live boot can still fall through to the Wayland Plasma session" >&2
  echo "    live-config patched=$live_x11_ok, /etc/sddm.conf X11=$main_x11_ok, Wayland disabled=$wayland_disabled_ok" >&2
  grep -n -A2 '/usr/bin/startplasma-x11)' "$TMP/root/usr/lib/live/config/0085-sddm" 2>/dev/null | sed 's/^/    live-config: /' >&2 || true
  grep -n '^Session=' "$TMP/root/etc/sddm.conf" 2>/dev/null | sed 's/^/    sddm.conf: /' >&2 || true
  grep -E 'squashfs-root/usr/(local/)?share/wayland-sessions/plasma\.desktop' "$TMP/fs.list" | sed 's/^/    fs: /' >&2 || true
  fail=1
fi

echo "--- desktop shell polish ---"
# Extracted separately: a partial match here must never disturb the block above.
mkdir -p "$TMP/theme"
unsquashfs -f -d "$TMP/theme" "$SQUASHFS" \
  usr/share/plasma/desktoptheme/Fluent-light/plasmarc \
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/metadata.json \
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/layouts/org.kde.plasma.desktop-layout.js \
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/defaults \
  usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/splash/Splash.qml \
  usr/share/sddm/themes/ezhou/theme.conf \
  usr/share/xsessions/plasmax11.desktop \
  usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/main.qml \
  usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/FolderViewLayer.qml \
  usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/FolderView.qml \
  usr/share/plasma/plasmoids/org.kde.plasma.kickoff/contents/ui/main.qml \
  usr/share/plasma/plasmoids/org.kde.plasma.showdesktop/contents/ui/main.qml \
  usr/share/icons/Fluent/index.theme \
  usr/local/bin/ezhou-kde-defaults \
  usr/local/bin/ezhou-portal \
  >/dev/null 2>&1 || true

THEME_RC="$TMP/theme/usr/share/plasma/desktoptheme/Fluent-light/plasmarc"
LNF_META="$TMP/theme/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/metadata.json"
LAYOUT_JS="$TMP/theme/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/layouts/org.kde.plasma.desktop-layout.js"
LNF_DEFAULTS="$TMP/theme/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/defaults"
SPLASH_QML="$TMP/theme/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/splash/Splash.qml"
SDDM_CONF="$TMP/theme/usr/share/sddm/themes/ezhou/theme.conf"
XSESSION_DESKTOP="$TMP/theme/usr/share/xsessions/plasmax11.desktop"
CONTAINMENT_QML="$TMP/theme/usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/main.qml"
FOLDER_VIEW_LAYER_QML="$TMP/theme/usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/FolderViewLayer.qml"
FOLDER_VIEW_QML="$TMP/theme/usr/share/plasma/plasmoids/org.kde.desktopcontainment/contents/ui/FolderView.qml"
KICKOFF_QML="$TMP/theme/usr/share/plasma/plasmoids/org.kde.plasma.kickoff/contents/ui/main.qml"
SHOWDESKTOP_QML="$TMP/theme/usr/share/plasma/plasmoids/org.kde.plasma.showdesktop/contents/ui/main.qml"
PRELAYOUT_JS="$TMP/root/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/layouts/org.kde.plasma.desktop-prelayout.js"
RUNTIME_DEFAULTS="$TMP/theme/usr/local/bin/ezhou-kde-defaults"
FLUENT_INDEX="$TMP/theme/usr/share/icons/Fluent/index.theme"

# One awk per key: reading the value of the next line inside a section avoids
# the SIGPIPE that `grep -A1 ... | grep -q` can trigger under pipefail.
adaptive_enabled="$(awk -F= '/^\[AdaptiveTransparency\]/{f=1;next} /^\[/{f=0} f&&$1=="enabled"{print $2;exit}' "$THEME_RC" 2>/dev/null || true)"
contrast_enabled="$(awk -F= '/^\[ContrastEffect\]/{f=1;next} /^\[/{f=0} f&&$1=="enabled"{print $2;exit}' "$THEME_RC" 2>/dev/null || true)"
if [ "$adaptive_enabled" = "false" ] && [ "$contrast_enabled" = "true" ]; then
  echo "  OK: panel stays translucent and requests background contrast"
else
  echo "  FAIL: glass theme plasmarc lacks ContrastEffect/AdaptiveTransparency settings" >&2
  fail=1
fi

if [ -f "$LNF_META" ] \
  && grep -q '"Id": *"org.ezhou.windows11.desktop"' "$LNF_META" \
  && grep -q '"Name\[zh_CN\]": *"Windows 11 风格"' "$LNF_META"; then
  echo "  OK: the only branded global theme is Windows 11 Fluent"
else
  echo "  FAIL: Windows 11 Fluent Look-and-Feel metadata is missing or misnamed" >&2
  fail=1
fi

windows11_theme_count="$(
  # Identify packages by their required metadata rather than assuming that
  # unsquashfs -l emits a directory entry with a trailing slash.
  grep -E '^squashfs-root/usr/share/plasma/look-and-feel/[^/]+/metadata\.json$' "$TMP/fs.list" \
    | sed -E 's#^squashfs-root/usr/share/plasma/look-and-feel/([^/]+)/metadata\.json$#\1#' \
    | sort -u || true
)"
if [ "$windows11_theme_count" = "org.ezhou.windows11.desktop" ]; then
  echo "  OK: System Settings exposes no competing global themes"
else
  echo "  FAIL: competing global themes remain: ${windows11_theme_count:-none}" >&2
  fail=1
fi

plasma_theme_count="$(
  grep -E '^squashfs-root/usr/share/plasma/desktoptheme/[^/]+/metadata\.(json|desktop)$' "$TMP/fs.list" \
    | sed -E 's#^squashfs-root/usr/share/plasma/desktoptheme/([^/]+)/metadata\.(json|desktop)$#\1#' \
    | sort -u || true
)"
if [ "$plasma_theme_count" = "Fluent-light" ]; then
  echo "  OK: Fluent-light is the only Plasma visual style"
else
  echo "  FAIL: competing Plasma visual styles remain: ${plasma_theme_count:-none}" >&2
  fail=1
fi

if [ -f "$FLUENT_INDEX" ] \
  && [ "$(head -c 3 "$FLUENT_INDEX" | od -An -tx1 | tr -d ' \n')" != "efbbbf" ] \
  && grep -q '^\[Icon Theme\]$' "$FLUENT_INDEX" \
  && grep -q '^Name=Fluent$' "$FLUENT_INDEX" \
  && grep -q '^Directories=16x16/actions,' "$FLUENT_INDEX"; then
  echo "  OK: Fluent icon index is BOM-free and readable by KConfig"
else
  echo "  FAIL: Fluent icon index is malformed or still contains a UTF-8 BOM" >&2
  fail=1
fi

missing_icon_aliases=""
for icon in \
  system-file-manager.svg org.kde.dolphin.svg \
  utilities-terminal.svg konsole.svg org.kde.konsole.svg \
  spectacle.svg org.kde.spectacle.svg \
  plasma-discover.svg discover.svg org.kde.discover.svg \
  kcalc.svg kdeconnect.svg org.kde.kdeconnect.svg \
  org.kde.kate.svg org.kde.ark.svg org.kde.gwenview.svg org.kde.okular.svg \
  org.kde.kwrite.svg org.kde.elisa.svg org.kde.kwalletmanager5.svg \
  org.kde.systemsettings.svg chromium-browser.svg; do
  if ! grep -q "squashfs-root/usr/share/icons/Fluent/scalable/apps/$icon\$" "$TMP/fs.list"; then
    missing_icon_aliases="$missing_icon_aliases $icon"
  fi
done
if [ -z "$missing_icon_aliases" ]; then
  echo "  OK: installed KDE applications have Fluent-native icon aliases"
else
  echo "  FAIL: Fluent aliases missing:$missing_icon_aliases" >&2
  fail=1
fi

missing_password_icons=""
for size in 16x16 22x22 24x24; do
  for icon in password-show-on.svg password-show-off.svg; do
    if ! grep -q "squashfs-root/usr/share/icons/Fluent/$size/actions/$icon\$" "$TMP/fs.list"; then
      missing_password_icons="$missing_password_icons $size/$icon"
    fi
  done
done
if [ -z "$missing_password_icons" ]; then
  echo "  OK: password visibility buttons use Fluent eye artwork (no fallback '?')"
else
  echo "  FAIL: Fluent password visibility icons missing:$missing_password_icons" >&2
  fail=1
fi

color_scheme_count="$(
  grep '^squashfs-root/usr/share/color-schemes/[^/]*\.colors$' "$TMP/fs.list" \
    | sed 's#squashfs-root/usr/share/color-schemes/##' \
    | sort -u || true
)"
if [ "$color_scheme_count" = "FluentLight.colors" ]; then
  echo "  OK: FluentLight is the only selectable color scheme"
else
  echo "  FAIL: competing color schemes remain: ${color_scheme_count:-none}" >&2
  fail=1
fi

if grep -q 'squashfs-root/usr/share/plasma/desktoptheme/ezhou-glass/' "$TMP/fs.list" \
  || grep -q 'squashfs-root/usr/share/plasma/look-and-feel/org.ezhou.desktop/' "$TMP/fs.list"; then
  echo "  FAIL: legacy Breeze-derived Ezhou Glass theme is still present" >&2
  fail=1
else
  echo "  OK: no legacy Breeze-derived Ezhou Glass theme"
fi

if [ -f "$LAYOUT_JS" ] \
  && grep -q 'panel.alignment = "center"' "$LAYOUT_JS" \
  && grep -Fq 'panel.floating = false' "$LAYOUT_JS" \
  && grep -Fq 'panel.lengthMode = "fill"' "$LAYOUT_JS" \
  && ! grep -q 'panel.minimumLength = desiredLength' "$LAYOUT_JS" \
  && ! grep -q 'panel.maximumLength = desiredLength' "$LAYOUT_JS" \
  && ! grep -q 'panel.length = desiredLength' "$LAYOUT_JS" \
  && ! grep -q 'width \* 0.82' "$LAYOUT_JS" \
  && grep -q 'var panel = new Panel;' "$LAYOUT_JS" \
  && grep -q 'panel.addWidget("org.kde.plasma.panelspacer")' "$LAYOUT_JS" \
  && grep -q 'panel.addWidget("org.kde.plasma.kickoff")' "$LAYOUT_JS" \
  && grep -q 'panel.addWidget("org.kde.plasma.icontasks")' "$LAYOUT_JS" \
  && grep -q 'managers\[t\].writeConfig("launchers", "")' "$LAYOUT_JS" \
  && grep -q 'org.kde.plasma.pager' "$LAYOUT_JS" \
  && grep -q 'org.kde.plasma.icontasks' "$LAYOUT_JS" \
  && grep -q 'org.kde.plasma.kimpanel' "$LAYOUT_JS" \
  && grep -q 'panel.addWidget("org.kde.plasma.minimizeall")' "$LAYOUT_JS" \
  && grep -q 'writeConfig("icon", "user-desktop-symbolic")' "$LAYOUT_JS" \
  && ! grep -q 'panel.addWidget("org.ezhou.power")' "$LAYOUT_JS" \
  && grep -q 'org.kde.plasma.devicenotifier' "$LAYOUT_JS" \
  && grep -q 'notificationsTrayId = "org.kde.plasma.notifications"' "$LAYOUT_JS" \
  && grep -q 'shownItems' "$LAYOUT_JS" \
  && grep -q 'fcitxTrayId = "Fcitx"' "$LAYOUT_JS" \
  && grep -q 'disabledStatusNotifiers' "$LAYOUT_JS" \
  && grep -q 'arrangement", 1' "$LAYOUT_JS" \
  && grep -q 'sortMode", -1' "$LAYOUT_JS" \
  && grep -q 'desktop:/my-computer.desktop", "0", "0"' "$LAYOUT_JS" \
  && grep -q 'desktop:/trash.desktop", "0", "1"' "$LAYOUT_JS" \
  && grep -q 'desktop.writeConfig("positions"' "$LAYOUT_JS" \
  && grep -Fq 'desktop.writeConfig("Image", "file:///usr/share/backgrounds/ezhou/wallpaper.png")' "$LAYOUT_JS" \
  && grep -q 'desktop.writeConfig("FillMode", 2)' "$LAYOUT_JS" \
  && grep -q 'dateDisplayFormat", 2' "$LAYOUT_JS" \
  && grep -q 'use24hFormat", 2' "$LAYOUT_JS" \
  && grep -q 'writeConfig("icon", "ezhou-win11-start")' "$LAYOUT_JS" \
  && grep -q 'preferred://browser,applications:ezhou-ai.desktop' "$LAYOUT_JS"; then
  echo "  OK: first-login layout keeps Start, hides the empty device notifier, and preserves the tray/clock"
else
  echo "  FAIL: default layout script lacks Windows-style panel/icon/clock settings" >&2
  fail=1
fi

if grep -Fq 'org.kde.PlasmaShell.evaluateScript' "$RUNTIME_DEFAULTS" 2>/dev/null \
  && grep -Fq 'p.floating = false' "$RUNTIME_DEFAULTS" 2>/dev/null \
  && grep -Fq 'p.lengthMode = "fill"' "$RUNTIME_DEFAULTS" 2>/dev/null; then
  echo "  OK: existing profiles migrate to the fixed, adaptive-width bottom bar"
else
  echo "  FAIL: runtime panel-stability migration is missing" >&2
  fail=1
fi

if [ -f "$TMP/root/etc/xdg/kicker-extra-favoritesrc" ] \
  && grep -Fqx 'Prepend=preferred://browser;applications:ezhou-ai.desktop' "$TMP/root/etc/xdg/kicker-extra-favoritesrc" \
  && grep -Fqx 'IgnoreDefaults=true' "$TMP/root/etc/xdg/kicker-extra-favoritesrc"; then
  echo "  OK: system-wide Kickoff favorites seed the browser and local AI assistant"
else
  echo "  FAIL: Kickoff default favorites must be forced to browser + local AI only" >&2
  fail=1
fi

if [ -f "$TMP/root/usr/share/applications/systemsettings.desktop" ] \
  && grep -q '^NoDisplay=true$' "$TMP/root/usr/share/applications/systemsettings.desktop" 2>/dev/null \
  && grep -q '^NoDisplay=true$' "$TMP/root/usr/share/applications/org.kde.plasma-systemmonitor.desktop" 2>/dev/null \
  && ! grep -q '^NoDisplay=true$' "$TMP/root/usr/share/applications/ezhou-browser.desktop" 2>/dev/null \
  && ! grep -q '^NoDisplay=true$' "$TMP/root/usr/share/applications/ezhou-ai.desktop" 2>/dev/null \
  && grep -q '^Categories=Network;WebBrowser;$' "$TMP/root/usr/share/applications/ezhou-browser.desktop" 2>/dev/null \
  && grep -q '^Categories=Utility;Office;$' "$TMP/root/usr/share/applications/ezhou-ai.desktop" 2>/dev/null; then
  echo "  OK: only browser and local AI stay visible in the Start menu; categories are preserved"
else
  echo "  FAIL: Start-menu visibility is not restricted to browser + local AI" >&2
  fail=1
fi

if [ -x "$TMP/root/usr/local/bin/ezhou-kwin-software-guard" ] \
  && grep -Fq 'llvmpipe' "$TMP/root/usr/local/bin/ezhou-kwin-software-guard" \
  && grep -Fq 'Exec=/usr/local/bin/ezhou-kwin-software-guard' "$TMP/root/etc/xdg/autostart/ezhou-kwin-software-guard.desktop" \
  && grep -q '^Hidden=true$' "$TMP/root/etc/xdg/autostart/org.kde.discover.notifier.desktop" 2>/dev/null; then
  echo "  OK: software-rendered KWin disables heavy effects and the update notifier is off"
else
  echo "  FAIL: software-renderer guard or Discover notifier override is missing" >&2
  fail=1
fi

if [ -x "$TMP/root/usr/local/bin/ezhou-ai" ] \
  && [ -x "$TMP/root/usr/local/bin/ezhou-ai-desktop" ] \
  && grep -Fq 'llama-server' "$TMP/root/usr/local/bin/ezhou-ai" \
  && grep -Fq 'ExecStart=/usr/local/bin/ezhou-ai serve' "$TMP/root/etc/systemd/user/ezhou-ai-server.service" \
  && grep -Fq 'OOMScoreAdjust=500' "$TMP/root/etc/systemd/user/ezhou-ai-server.service" \
  && grep -Fq 'ExecStart=/usr/local/bin/ezhou-ai idle-stop' "$TMP/root/etc/systemd/user/ezhou-ai-idle.service" \
  && grep -Fq 'OnUnitActiveSec=10min' "$TMP/root/etc/systemd/user/ezhou-ai-idle.timer" \
  && [ -L "$TMP/root/etc/systemd/user/timers.target.wants/ezhou-ai-idle.timer" ] \
  && grep -Fq 'Exec=/usr/local/bin/ezhou-ai-desktop' "$TMP/root/usr/share/applications/ezhou-ai.desktop" \
  && grep -Fq 'Icon=/usr/share/pixmaps/ezhou-logo.png' "$TMP/root/usr/share/applications/ezhou-ai.desktop" \
  && grep -Fq 'Terminal=false' "$TMP/root/usr/share/applications/ezhou-ai.desktop" \
  && grep -q '^squashfs-root/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc$' "$TMP/fs.list" \
  && [ -x "$TMP/root/etc/skel/Desktop/ezhou-ai.desktop" ] \
  && grep -q '^squashfs-root/usr/local/lib/ezhou-ai/llama/llama-server$' "$TMP/fs.list" \
  && grep -Fq 'detect_hardware' "$TMP/root/usr/local/bin/ezhou-ai" \
  && grep -Fq '_sync_catalog' "$TMP/root/usr/local/bin/ezhou-ai" \
  && grep -Fq 'detect_image_engine' "$TMP/root/usr/local/bin/ezhou-ai" \
  && grep -Fq '_load_seed_catalog' "$TMP/root/usr/local/bin/ezhou-ai" \
  && grep -q '^squashfs-root/usr/share/ezhou-ai/catalog.json$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/local/lib/ezhou-ai/sd/sd-cli$' "$TMP/fs.list"; then
  echo "  OK: native AI desktop application, llama-server service, idle-stop timer, CPU llama.cpp runtime and hardware detection are installed"
  if grep -q '^squashfs-root/usr/local/lib/ezhou-ai/llama-vulkan/llama-server$' "$TMP/fs.list"; then
    echo "  OK: Vulkan GPU llama.cpp runtime is installed (auto-selected on real GPUs)"
  else
    echo "  WARN: Vulkan GPU runtime missing; image falls back to CPU inference" >&2
  fi
  if grep -q '^squashfs-root/usr/local/lib/ezhou-ai/sd-vulkan/sd-cli$' "$TMP/fs.list"; then
    echo "  OK: stable-diffusion.cpp image engine installed (CPU + Vulkan builds)"
  else
    echo "  WARN: Vulkan stable-diffusion.cpp build missing; image generation falls back to CPU" >&2
  fi
else
  echo "  FAIL: local AI assistant integration is incomplete" >&2
  fail=1
fi
if [ -f "$TMP/pkgdb/var/lib/dpkg/status" ]; then
  missing_ai_libs=""
  for pkg in libxkbcommon0 libxkbcommon-x11-0 libwayland-client0 \
             libwayland-egl1 libgl1 libegl1; do
    if ! grep -q "^Package: ${pkg}$" "$TMP/pkgdb/var/lib/dpkg/status"; then
      missing_ai_libs="${missing_ai_libs} ${pkg}"
    fi
  done
  if [ -n "$missing_ai_libs" ]; then
    echo "  FAIL: desktop app runtime libraries are missing:${missing_ai_libs}" >&2
    fail=1
  else
    echo "  OK: desktop app X11/Wayland/OpenGL runtime libraries are installed"
  fi
fi

echo "--- live session memory and lock screen ---"
if [ -x "$TMP/root/usr/local/libexec/ezhou-live-memory" ] \
  && [ -x "$TMP/root/usr/local/libexec/ezhou-live-lockscreen" ] \
  && [ -L "$TMP/root/etc/systemd/system/multi-user.target.wants/ezhou-live-memory.service" ] \
  && [ -L "$TMP/root/etc/systemd/system/multi-user.target.wants/ezhou-live-lockscreen.service" ] \
  && grep -q '^ConditionPathExists=/run/live/overlay$' "$TMP/root/etc/systemd/system/ezhou-live-memory.service" \
  && grep -q '^ConditionPathExists=/run/live/overlay$' "$TMP/root/etc/systemd/system/ezhou-live-lockscreen.service" \
  && grep -q 'zramctl --find' "$TMP/root/usr/local/libexec/ezhou-live-memory" \
  && grep -q 'remount,size=' "$TMP/root/usr/local/libexec/ezhou-live-memory" \
  && grep -q 'ezhou-live-prefilled-password' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && grep -q 'PasswordSync.password' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && ! grep -q 'text = "ezhou"' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && grep -q '请输入密码' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && grep -q 'Live 默认密码' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && grep -q '输入后按 Enter' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && grep -q 'root.notification = ""' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && ! grep -q 'if (lockScreenUiVisible)' "$TMP/root/usr/share/ezhou/live/MainBlock-prefilled.qml" \
  && grep -q 'ezhou-live-single-user' "$TMP/root/usr/share/ezhou/live/LockScreenUi-live.qml" \
  && grep -q 'visible: false' "$TMP/root/usr/share/ezhou/live/LockScreenUi-live.qml"; then
  echo "  OK: live sessions get zram swap + larger overlay and a password-prefilled lock screen"
else
  echo "  FAIL: live memory or lock screen integration is incomplete" >&2
  fail=1
fi
if ! grep -q 'ezhou-live-prefilled-password' "$TMP/root/usr/share/plasma/shells/org.kde.plasma.desktop/contents/lockscreen/MainBlock.qml" 2>/dev/null \
  && ! grep -q 'ezhou-live-single-user' "$TMP/root/usr/share/plasma/shells/org.kde.plasma.desktop/contents/lockscreen/LockScreenUi.qml" 2>/dev/null \
  && grep -q '/etc/ezhou/live-lock-password' "$TMP/root/etc/calamares/modules/shellprocess.conf" 2>/dev/null; then
  echo "  OK: stock lock screen is untouched and Calamares removes the live-only prefill"
else
  echo "  FAIL: lock-screen prefill must be live-only" >&2
  fail=1
fi

skel_color_scheme="$(
  awk -F= '/^\[General\]/{f=1;next} /^\[/{f=0} f&&$1=="ColorScheme"{print $2;exit}' \
    "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null || true
)"
legacy_kde_color_scheme="$(
  awk -F= '/^\[KDE\]/{f=1;next} /^\[/{f=0} f&&$1=="ColorScheme"{print $2;exit}' \
    "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null || true
)"
ui_font_spec="Inter,10,-1,5,50,0,0,0,0,0"
if grep -q '^LookAndFeelPackage=org.ezhou.windows11.desktop' "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && grep -q '^BrowserApplication=ezhou-browser.desktop' "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && [ "$skel_color_scheme" = "FluentLight" ] \
  && [ -z "$legacy_kde_color_scheme" ] \
  && grep -q '^Theme=Fluent' "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && grep -q '^widgetStyle=kvantum' "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && grep -q '^name=Fluent-light' "$TMP/root/etc/skel/.config/plasmarc" 2>/dev/null \
  && grep -q '^Theme=org.ezhou.windows11.desktop' "$TMP/root/etc/skel/.config/ksplashrc" 2>/dev/null \
  && grep -q '^theme=Fluent-light' "$TMP/root/etc/skel/.config/kwinrc" 2>/dev/null \
  && grep -q '^library=org.kde.kwin.aurorae' "$TMP/root/etc/xdg/kwinrc" 2>/dev/null \
  && grep -q '^theme=Fluent-light' "$TMP/root/etc/xdg/kwinrc" 2>/dev/null \
  && grep -q '^blurEnabled=true' "$TMP/root/etc/skel/.config/kwinrc" 2>/dev/null \
  && grep -q '^backgroundcontrastEnabled=true' "$TMP/root/etc/skel/.config/kwinrc" 2>/dev/null \
  && grep -q '^ButtonsOnRight=IAX' "$TMP/root/etc/skel/.config/kwinrc" 2>/dev/null \
  && grep -q "^font=$ui_font_spec\$" "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && grep -q "^menuFont=$ui_font_spec\$" "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && grep -q "^toolBarFont=$ui_font_spec\$" "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null \
  && grep -q "^activeFont=$ui_font_spec\$" "$TMP/root/etc/skel/.config/kdeglobals" 2>/dev/null; then
  echo "  OK: skel defaults to Windows 11 Fluent, Kvantum, splash, layout, blur and window buttons"
else
  echo "  FAIL: /etc/skel does not default to Windows 11 Fluent/splash/layout/blur" >&2
  fail=1
fi

if grep -q '^min_width=220' "$TMP/root/usr/share/Kvantum/Fluent/Fluent.kvconfig" 2>/dev/null \
  && grep -q '^min_width=204' "$TMP/root/usr/share/Kvantum/Fluent/Fluent.kvconfig" 2>/dev/null \
  && grep -q '^text.margin.left=12' "$TMP/root/usr/share/Kvantum/Fluent/Fluent.kvconfig" 2>/dev/null \
  && grep -q '^min_width=204' "$TMP/root/usr/share/Kvantum/Fluent/FluentDark.kvconfig" 2>/dev/null; then
  echo "  OK: Qt/Kvantum menus use wider items and a 220px minimum width"
else
  echo "  FAIL: Qt/Kvantum context menus are still cramped" >&2
  fail=1
fi
if grep -q '^LogoPath=ezhou-logo' "$TMP/root/etc/xdg/kcm-about-distrorc" 2>/dev/null \
  && ! grep -q 'emblem-debian' "$TMP/root/etc/xdg/kcm-about-distrorc" 2>/dev/null; then
  echo "  OK: About System uses the Ezhou logo instead of emblem-debian"
else
  echo "  FAIL: About System still shows the Debian logo" >&2
  fail=1
fi
png_is_square() {
  python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); w,h=struct.unpack(">II",d[16:24]); sys.exit(0 if w == h else 1)' "$1"
}
if [ -f "$TMP/root/usr/share/pixmaps/ezhou-avatar.png" ] \
  && [ -f "$TMP/root/etc/skel/.face.icon" ] \
  && cmp -s "$TMP/root/usr/share/pixmaps/ezhou-avatar.png" "$TMP/root/etc/skel/.face.icon" \
  && png_is_square "$TMP/root/usr/share/pixmaps/ezhou-avatar.png" \
  && png_is_square "$TMP/root/usr/share/icons/hicolor/256x256/apps/ezhou-logo.png" \
  && png_is_square "$TMP/root/usr/local/share/ezhou/brand-icon.png" \
  && png_is_square "$TMP/root/etc/calamares/branding/debian/brand-icon.png" \
  && grep -q '^ *productLogo: *"brand-icon.png"' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && grep -q '^ *productIcon: *"brand-icon.png"' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null; then
  echo "  OK: login/lock-screen avatar and icon assets are square and show the whole seal"
else
  echo "  FAIL: login avatar or icon assets can still crop the Ezhou seal" >&2
  fail=1
fi

echo "--- installer (Calamares) ---"
if [ -f "$TMP/root/etc/calamares/branding/debian/branding.desc" ] \
  && grep -q '^sidebar: qml' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && grep -q '^ *SidebarBackground:.*#0F6CBD' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && grep -q '^ *SidebarBackgroundCurrent:.*#FFFFFF' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && grep -q '^ *SidebarText:.*#E8F1FB' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && grep -q '^ *SidebarTextCurrent:.*#0F6CBD' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && ! grep -qE '^ *(sidebarBackground|sidebarText|sidebarTextSelect):' "$TMP/root/etc/calamares/branding/debian/branding.desc" 2>/dev/null \
  && [ -f "$TMP/root/etc/calamares/branding/debian/calamares-sidebar.qml" ] \
  && grep -q 'ViewManager' "$TMP/root/etc/calamares/branding/debian/calamares-sidebar.qml" 2>/dev/null \
  && grep -q '#0F6CBD' "$TMP/root/etc/calamares/branding/debian/calamares-sidebar.qml" 2>/dev/null \
  && ! grep -qE 'metaArea|aboutArea|debugArea|qsTr\("About"\)|qsTr\("Debug"\)|debug\.about|debug\.toggle' "$TMP/root/etc/calamares/branding/debian/calamares-sidebar.qml" 2>/dev/null; then
  echo "  OK: installer sidebar uses the calibrated QML palette and has no About/Debug buttons"
else
  echo "  FAIL: installer sidebar branding/colors or clean QML sidebar is wrong" >&2
  fail=1
fi
if [ -x "$TMP/root/usr/local/bin/ezhou-installer" ] \
  && ! grep -q 'calamares --debug' "$TMP/root/usr/local/bin/ezhou-installer" 2>/dev/null; then
  echo "  OK: installer launcher does not enable Calamares debug sidebar"
else
  echo "  FAIL: installer launcher still passes --debug to Calamares" >&2
  fail=1
fi
if grep -q '^squashfs-root/etc/cracklib/cracklib.conf$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/share/dict/cracklib-small$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/var/cache/cracklib/cracklib_dict\.pwd$' "$TMP/fs.list"; then
  echo "  OK: cracklib dictionary is installed so Calamares password checks work"
else
  echo "  FAIL: cracklib dictionary is missing; installer password validation will fail" >&2
  fail=1
fi
if [ -f "$TMP/root/etc/calamares/modules/users.conf" ] \
  && grep -q '^passwordRequirements:' "$TMP/root/etc/calamares/modules/users.conf" 2>/dev/null \
  && grep -q '^    nonempty: true$' "$TMP/root/etc/calamares/modules/users.conf" 2>/dev/null \
  && grep -q '^    minLength: 1$' "$TMP/root/etc/calamares/modules/users.conf" 2>/dev/null \
  && ! grep -q '^ *libpwquality:' "$TMP/root/etc/calamares/modules/users.conf" 2>/dev/null \
  && grep -q '^ *- sudo$' "$TMP/root/etc/calamares/modules/users.conf" 2>/dev/null \
  && grep -q '^sudoersGroup: *sudo$' "$TMP/root/etc/calamares/modules/users.conf" 2>/dev/null; then
  echo "  OK: installer accepts any non-empty user password (no pwquality dictionary/complexity rejection)"
else
  echo "  FAIL: installer password requirements would reject ordinary passwords" >&2
  fail=1
fi
if [ -f "$TMP/root/etc/calamares/modules/locale.conf" ] \
  && grep -q '^region: *"Asia"$' "$TMP/root/etc/calamares/modules/locale.conf" 2>/dev/null \
  && grep -q '^zone: *"Shanghai"$' "$TMP/root/etc/calamares/modules/locale.conf" 2>/dev/null \
  && ! grep -q '^ *geoip:' "$TMP/root/etc/calamares/modules/locale.conf" 2>/dev/null \
  && grep -q '^useSystemTimezone: false$' "$TMP/root/etc/calamares/modules/locale.conf" 2>/dev/null; then
  echo "  OK: installer location defaults to China/Shanghai without GeoIP override"
else
  echo "  FAIL: installer default country/timezone is not fixed to China/Shanghai" >&2
  fail=1
fi
if grep -q '^squashfs-root/usr/lib/grub/x86_64-efi/modinfo.sh$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/lib/grub/i386-pc/modinfo.sh$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/sbin/grub-install$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/bin/os-prober$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/sbin/ntfsresize$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/lib/shim/shimx64.efi.signed$' "$TMP/fs.list" \
  && grep -q '^squashfs-root/usr/lib/grub/x86_64-efi-signed/grubx64.efi.signed$' "$TMP/fs.list"; then
  echo "  OK: live rootfs contains GRUB UEFI/BIOS modules, signed shim, os-prober and NTFS resize support"
else
  echo "  FAIL: live rootfs lacks GRUB modules/NTFS tools; installing to disk will fail at the bootloader step" >&2
  fail=1
fi
if [ -f "$TMP/root/etc/calamares/modules/partition.conf" ] \
  && grep -q '^initialPartitioningChoice: alongside$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^allowManualPartitioning: false$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^enableLuksAutomatedPartitioning: false$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^    - small$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && ! grep -qE '^ +- (none|suspend|file)$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^initialSwapChoice: small$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^defaultFileSystemType: "ext4"$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^availableFileSystemTypes: \["ext4"\]$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null \
  && grep -q '^    enable: false$' "$TMP/root/etc/calamares/modules/partition.conf" 2>/dev/null; then
  echo "  OK: installer preselects alongside-Windows mode, hides manual/LUKS/LVM and uses ext4 with automatic small swap"
else
  echo "  FAIL: installer partitioning defaults are not the simple alongside-Windows flow" >&2
  fail=1
fi
if [ -f "$TMP/root/usr/local/bin/ezhou-installer" ] \
  && grep -q 'has_windows_partition' "$TMP/root/usr/local/bin/ezhou-installer" 2>/dev/null \
  && grep -q '并存安装' "$TMP/root/usr/local/bin/ezhou-installer" 2>/dev/null \
  && grep -q 'BitLocker' "$TMP/root/usr/local/bin/ezhou-installer" 2>/dev/null; then
  echo "  OK: installer shows the dual-boot guide when a Windows NTFS/BitLocker partition is present"
else
  echo "  FAIL: installer dual-boot guide for Windows users is missing" >&2
  fail=1
fi
if [ -f "$TMP/root/usr/share/plasma/wallpapers/org.kde.slideshow/metadata.json" ] \
  && [ -f "$TMP/root/usr/share/plasma/wallpapers/org.kde.potd/metadata.json" ]; then
  echo "  OK: built-in Slideshow and Picture of the Day wallpapers are available"
else
  echo "  FAIL: dynamic wallpaper plugins are missing" >&2
  fail=1
fi
if [ -L "$TMP/root/etc/localtime" ] \
  && [ "$(readlink "$TMP/root/etc/localtime")" = "/usr/share/zoneinfo/Asia/Shanghai" ] \
  && grep -qx 'Asia/Shanghai' "$TMP/root/etc/timezone" 2>/dev/null; then
  echo "  OK: system timezone is Beijing time (Asia/Shanghai)"
else
  echo "  FAIL: system timezone is not Asia/Shanghai" >&2
  fail=1
fi
if grep -q 'ezhou-taskmanager-v1' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'plasma-systemmonitor' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'ezhou-taskmanager-only-menu-v1' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'ezhouTaskbarMenuAnchorOne' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'ezhouContainmentTaskManagerAction' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'containment.contextualActions = \[' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'Plasmoid.internalAction("configure")' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'Plasmoid.internalAction("alternatives")' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null \
  && grep -q 'onInternalActionsChanged' "$TMP/root/usr/share/plasma/plasmoids/org.kde.plasma.taskmanager/contents/ui/main.qml" 2>/dev/null; then
  echo "  OK: taskbar context menu exposes only the Task Manager"
else
  echo "  FAIL: taskbar context menu still exposes stock configuration actions" >&2
  fail=1
fi

if [ -f "$LNF_DEFAULTS" ] \
  && grep -q '^library=org.kde.kwin.aurorae' "$LNF_DEFAULTS" \
  && grep -q '^theme=Fluent-light' "$LNF_DEFAULTS" \
  && grep -q "^font=$ui_font_spec\$" "$LNF_DEFAULTS" \
  && grep -q "^menuFont=$ui_font_spec\$" "$LNF_DEFAULTS" \
  && grep -q "^toolBarFont=$ui_font_spec\$" "$LNF_DEFAULTS" \
  && grep -q 'plasma-apply-lookandfeel --apply' "$RUNTIME_DEFAULTS" 2>/dev/null \
  && grep -q 'org.ezhou.windows11.desktop' "$RUNTIME_DEFAULTS" 2>/dev/null; then
  echo "  OK: global Look-and-Feel defaults keep the Fluent-light window decoration"
else
  echo "  FAIL: Look-and-Feel is not explicitly applied with Fluent-light decoration" >&2
  fail=1
fi

# KDE branding: launcher icon, ksplash artwork, SDDM greeter logo, session name.
if [ -f "$LAYOUT_JS" ] && grep -q 'icon", "ezhou-win11-start"' "$LAYOUT_JS"; then
  echo "  OK: Application Launcher uses the Fluent-blue four-pane Start icon"
else
  echo "  FAIL: layout does not use the Windows 11-style Start icon" >&2
  fail=1
fi
if grep -q 'squashfs-root/usr/share/icons/hicolor/scalable/apps/ezhou-win11-start.svg$' "$TMP/fs.list"; then
  echo "  OK: Windows 11-style vector Start icon installed"
else
  echo "  FAIL: ezhou-win11-start.svg missing from hicolor" >&2
  fail=1
fi

if [ -f "$SPLASH_QML" ] \
  && grep -q 'images/ezhou-logo.png' "$SPLASH_QML" \
  && grep -q 'anchors.left: parent.left' "$SPLASH_QML" \
  && grep -q 'anchors.top: parent.top' "$SPLASH_QML" \
  && ! grep -q 'anchors.centerIn: parent' "$SPLASH_QML" \
  && ! grep -q 'Plasma made by KDE' "$SPLASH_QML"; then
  echo "  OK: ksplash is the branded Ezhou splash"
else
  echo "  FAIL: ksplash is not the branded Ezhou splash" >&2
  fail=1
fi
if grep -q 'squashfs-root/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/splash/images/kde.svgz$' "$TMP/fs.list" \
  || grep -q 'squashfs-root/usr/share/plasma/look-and-feel/org.ezhou.windows11.desktop/contents/splash/images/plasma.svgz$' "$TMP/fs.list"; then
  echo "  FAIL: KDE/Plasma splash artwork is still shipped in the Windows 11 Fluent theme" >&2
  fail=1
else
  echo "  OK: no KDE/Plasma splash artwork in the branded look-and-feel"
fi

if [ -f "$SDDM_CONF" ] \
  && grep -q '^showlogo=shown' "$SDDM_CONF" \
  && grep -q '^logo=/usr/share/pixmaps/ezhou-logo.png' "$SDDM_CONF"; then
  echo "  OK: SDDM greeter shows the Ezhou logo"
else
  echo "  FAIL: SDDM greeter logo is not the Ezhou mark" >&2
  fail=1
fi
if grep -q 'squashfs-root/usr/share/sddm/themes/ezhou/default-logo.svg$' "$TMP/fs.list"; then
  echo "  FAIL: KDE greeter logo (default-logo.svg) is still installed" >&2
  fail=1
else
  echo "  OK: KDE greeter logo removed"
fi

if [ -f "$XSESSION_DESKTOP" ] \
  && grep -q '^Name=Ezhou Desktop' "$XSESSION_DESKTOP" \
  && grep -q '^Name\[zh_CN\]=鄂州桌面' "$XSESSION_DESKTOP"; then
  echo "  OK: SDDM session name is branded"
else
  echo "  FAIL: session name still exposes Plasma/KDE branding" >&2
  fail=1
fi

if [ -f "$CONTAINMENT_QML" ] \
  && grep -q 'Plasmoid.contextualActions: \[' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("刷新桌面")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("新建文件夹")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("自动对齐图标")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("打开终端")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("显示设置")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("应用中心")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("系统设置")' "$CONTAINMENT_QML" \
  && grep -q 'text: i18n("关于鄂州品牌网")' "$CONTAINMENT_QML"; then
  about_line="$(grep -n 'text: i18n("关于鄂州品牌网")' "$CONTAINMENT_QML" | head -n 1 | cut -d: -f1)"
  settings_line="$(grep -n 'text: i18n("系统设置")' "$CONTAINMENT_QML" | head -n 1 | cut -d: -f1)"
  if [ -n "$about_line" ] && [ -n "$settings_line" ] && [ "$about_line" -gt "$settings_line" ]; then
    echo "  OK: containment actions are ordered with About Ezhou last"
  else
    echo "  FAIL: About Ezhou is no longer the final desktop context-menu action" >&2
    fail=1
  fi
else
  echo "  FAIL: desktop context-menu actions are incomplete" >&2
  fail=1
fi

if [ -f "$KICKOFF_QML" ] \
  && grep -q 'ezhou-kickoff-menu-v1' "$KICKOFF_QML" \
  && grep -q '设置开始图标的方向' "$KICKOFF_QML" \
  && grep -q '/usr/local/bin/ezhou-start-position' "$KICKOFF_QML" \
  && grep -q 'ezhouHideInternalMenuItem("configure")' "$KICKOFF_QML" \
  && grep -q 'ezhouHideInternalMenuItem("remove")' "$KICKOFF_QML" \
  && ! grep -q 'Edit Applications' "$KICKOFF_QML" \
  && [ -x "$TMP/root/usr/local/bin/ezhou-start-position" ] \
  && grep -q 'org.kde.plasma.panelspacer' "$TMP/root/usr/local/bin/ezhou-start-position" \
  && grep -q 'readConfig("expanding", true)' "$TMP/root/usr/local/bin/ezhou-start-position" \
  && grep -q 'writeConfig("expanding"' "$TMP/root/usr/local/bin/ezhou-start-position"; then
  echo "  OK: Start context menu keeps only alternatives and the center/left position toggle"
else
  echo "  FAIL: Start context-menu cleanup or Start-position helper is missing" >&2
  fail=1
fi

if [ -f "$SHOWDESKTOP_QML" ] \
  && grep -q 'ezhou-showdesktop-icon-only-v1' "$SHOWDESKTOP_QML" \
  && grep -q 'toolTipMainText: ""' "$SHOWDESKTOP_QML" \
  && grep -q 'toolTipSubText: ""' "$SHOWDESKTOP_QML" \
  && grep -q 'Plasmoid.title: ""' "$SHOWDESKTOP_QML" \
  && ! grep -q 'toolTipSubText: activeController.description' "$SHOWDESKTOP_QML" \
  && ! grep -q 'Plasmoid.title: activeController.title' "$SHOWDESKTOP_QML"; then
  echo "  OK: Show Desktop taskbar button is icon-only with no tooltip/title text"
else
  echo "  FAIL: Show Desktop button still carries visible text" >&2
  fail=1
fi

if grep -q 'ezhou-live-power-menu' "$TMP/root/usr/share/ezhou/live/LockScreenUi-live.qml" \
  && grep -q 'sessionManagement.requestReboot()' "$TMP/root/usr/share/ezhou/live/LockScreenUi-live.qml" \
  && grep -q 'sessionManagement.requestShutdown()' "$TMP/root/usr/share/ezhou/live/LockScreenUi-live.qml" \
  && grep -q 'ezhouLockPowerButton' "$TMP/root/usr/share/ezhou/live/LockScreenUi-live.qml"; then
  echo "  OK: lock screen has the bottom-right restart/shutdown power menu; taskbar has no power button"
else
  echo "  FAIL: lock-screen power menu is missing" >&2
  fail=1
fi

if [ -f "$PRELAYOUT_JS" ] \
  && grep -q 'ConfigFile("plasma-org.kde.plasma.desktop-appletsrc", "ActionPlugins")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("configure", "false")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("_display_settings", "false")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("add widgets", "false")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("_add panel", "false")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("edit mode", "false")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("desktop edit mode", "false")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("_context", "true")' "$PRELAYOUT_JS" \
  && grep -q 'writeEntry("_wallpaper", "false")' "$PRELAYOUT_JS"; then
  echo "  OK: Plasma pre-layout configures C++ context-menu actions before startup"
else
  echo "  FAIL: Plasma context-menu action policy is missing" >&2
  fail=1
fi
if grep -q 'ConfigFile(actionPlugins, "1")' "$PRELAYOUT_JS" 2>/dev/null \
  && grep -q 'panelActions.writeEntry("RightButton;NoModifier", "org.kde.contextmenu")' "$PRELAYOUT_JS" 2>/dev/null \
  && grep -q 'panelMenu.writeEntry("add widgets", "false")' "$PRELAYOUT_JS" 2>/dev/null \
  && grep -q 'panelMenu.writeEntry("_context", "true")' "$PRELAYOUT_JS" 2>/dev/null \
  && grep -q 'panelMenu.writeEntry("configure", "false")' "$PRELAYOUT_JS" 2>/dev/null \
  && grep -q 'panelMenu.writeEntry("remove", "false")' "$PRELAYOUT_JS" 2>/dev/null; then
  echo "  OK: panel context-menu actions are suppressed before startup"
else
  echo "  FAIL: panel context-menu actions are still enabled" >&2
  fail=1
fi

if grep -q 'property var sharedActions: \[\]' "$FOLDER_VIEW_LAYER_QML" 2>/dev/null \
  && ! grep -q 'Plasmoid.contextualActions.push(actionSeparator)' "$FOLDER_VIEW_LAYER_QML"; then
  echo "  OK: stock shared actions and their extra separator are omitted"
else
  echo "  FAIL: Plasma 6 shared-action selection is not empty" >&2
  fail=1
fi

if [ -f "$FOLDER_VIEW_QML" ] \
  && grep -q 'ezhou-align-icons-v1' "$FOLDER_VIEW_QML" \
  && grep -q 'function ezhouAlignIconsToGrid()' "$FOLDER_VIEW_QML" \
  && grep -q 'function ezhouRestoreSystemIconPriority()' "$FOLDER_VIEW_QML" \
  && grep -q 'property var ezhouSystemIconUrls: \[' "$FOLDER_VIEW_QML" \
  && grep -q 'desktop:/my-computer.desktop' "$FOLDER_VIEW_QML" \
  && grep -q 'desktop:/trash.desktop' "$FOLDER_VIEW_QML" \
  && grep -q 'positioner.indexForUrl(ezhouSystemIconUrls\[u\])' "$FOLDER_VIEW_QML" \
  && grep -q 'positioner.move(\[from, gridView.count\])' "$FOLDER_VIEW_QML" \
  && grep -q 'ezhouRestoreSystemIconPriority();' "$FOLDER_VIEW_QML" \
  && grep -q 'positioner\.reset();' "$FOLDER_VIEW_QML" \
  && grep -q 'folderViewLayer\.view\.ezhouAlignIconsToGrid()' "$CONTAINMENT_QML"; then
  echo "  OK: desktop context menu aligns icons and keeps system icons on top"
else
  echo "  FAIL: desktop 'align icons' context-menu action is missing" >&2
  fail=1
fi

echo "--- boot splash / display-manager handoff ---"
# The previous theme was written in Lua syntax and called a Plymouth API that
# does not exist in Plymouth 24, so the parser rejected the file and Plymouth
# showed nothing.  Check the generated script (comments stripped) for the
# C-like dialect and the real function names, and reject the old defects.
PLYMOUTH_SCRIPT="$TMP/root/usr/share/plymouth/themes/ezhou/ezhou.script"
plymouth_code=""
if [ -f "$PLYMOUTH_SCRIPT" ]; then
  plymouth_code="$(grep -vE '^[[:space:]]*#' "$PLYMOUTH_SCRIPT" || true)"
fi
if [ -n "$plymouth_code" ] \
  && grep -q '^fun layout()' <<<"$plymouth_code" \
  && grep -q '^fun refresh()' <<<"$plymouth_code" \
  && grep -q '^fun progress(' <<<"$plymouth_code" \
  && grep -q 'Plymouth\.SetDisplayHotplugFunction(layout)' <<<"$plymouth_code" \
  && grep -q 'Plymouth\.SetRefreshFunction(refresh)' <<<"$plymouth_code" \
  && grep -q 'Plymouth\.SetBootProgressFunction(progress)' <<<"$plymouth_code" \
  && grep -q 'Math\.Max' <<<"$plymouth_code" \
  && grep -q 'Math\.Sin' <<<"$plymouth_code" \
  && ! grep -q 'SetDisplayModeFunction' <<<"$plymouth_code" \
  && ! grep -qE '(^|[^A-Za-z])function[[:space:]]' <<<"$plymouth_code" \
  && ! grep -q 'math\.' <<<"$plymouth_code" \
  && ! grep -q '~=' <<<"$plymouth_code" \
  && ! grep -qE '\bnil\b' <<<"$plymouth_code" \
  && ! grep -qE '(^|[[:space:]])then([[:space:]]|$)' <<<"$plymouth_code"; then
  echo "  OK: Plymouth theme uses the Plymouth 24 script dialect and real APIs"
else
  echo "  FAIL: Plymouth theme is not valid Plymouth 24 script" >&2
  fail=1
fi

PLYMOUTH_CONF="$TMP/root/etc/plymouth/plymouthd.conf"
if [ -f "$PLYMOUTH_CONF" ] \
  && grep -q '^Theme=ezhou$' "$PLYMOUTH_CONF" \
  && grep -q 'squashfs-root/usr/share/plymouth/themes/ezhou/ezhou.script$' "$TMP/fs.list" \
  && grep -q 'squashfs-root/usr/lib/x86_64-linux-gnu/plymouth/script.so$' "$TMP/fs.list"; then
  echo "  OK: Ezhou Plymouth theme is selected and the script plugin is installed"
else
  echo "  FAIL: Ezhou Plymouth theme selection or script plugin is missing" >&2
  fail=1
fi

XSETUP="$TMP/root/usr/share/sddm/scripts/Xsetup"
if [ -f "$XSETUP" ] \
  && grep -q 'ezhou-root-wallpaper' "$XSETUP" \
  && grep -q 'hsetroot -fill /usr/share/backgrounds/ezhou/wallpaper.png' "$XSETUP" \
  && grep -q 'squashfs-root/usr/bin/hsetroot$' "$TMP/fs.list" \
  && grep -q 'squashfs-root/usr/share/backgrounds/ezhou/wallpaper.png$' "$TMP/fs.list"; then
  echo "  OK: SDDM paints the brand wallpaper on the X root window"
else
  echo "  FAIL: SDDM root-window wallpaper handoff is missing" >&2
  fail=1
fi

echo "--- Fluent GTK theme ---"
if grep -q 'squashfs-root/usr/share/themes/Fluent[^/]*/gtk-3.0/gtk.css' "$TMP/fs.list"; then
  echo "  OK: Fluent GTK3 theme installed"
else
  echo "  FAIL: Fluent GTK theme was not generated" >&2
  fail=1
fi
if [ -f "$TMP/root/etc/skel/.config/gtk-3.0/settings.ini" ] \
  && grep -q '^gtk-theme-name=Fluent' "$TMP/root/etc/skel/.config/gtk-3.0/settings.ini" \
  && grep -q '^gtk-icon-theme-name=Fluent' "$TMP/root/etc/skel/.config/gtk-3.0/settings.ini" \
  && grep -q '^gtk-font-name=Inter 10' "$TMP/root/etc/skel/.config/gtk-3.0/settings.ini"; then
  echo "  OK: GTK apps default to the Fluent theme and icons"
else
  echo "  FAIL: skel GTK settings do not select Fluent" >&2
  fail=1
fi

echo "--- desktop icons and live software install ---"
if grep -q 'squashfs-root/etc/skel/Desktop/ezhou-about.desktop$' "$TMP/fs.list"; then
  echo "  FAIL: About Ezhou is duplicated as a desktop icon" >&2
  fail=1
else
  echo "  OK: About Ezhou is not duplicated on the desktop"
fi
if grep -q 'squashfs-root/usr/share/applications/ezhou-about\.desktop$' "$TMP/fs.list"; then
  echo "  FAIL: the About Ezhou application entry is still in the Start menu" >&2
  fail=1
else
  echo "  OK: no About Ezhou entry in the Start menu (desktop right-click About remains)"
fi
COMPUTER_DESKTOP="$TMP/root/etc/skel/Desktop/my-computer.desktop"
TRASH_DESKTOP="$TMP/root/etc/skel/Desktop/trash.desktop"
if [ -f "$COMPUTER_DESKTOP" ] \
  && grep -q '^Exec=dolphin$' "$COMPUTER_DESKTOP" \
  && ! grep -q 'computer:/' "$COMPUTER_DESKTOP" \
  && grep -q '^Name\[zh_CN\]=此电脑' "$COMPUTER_DESKTOP" \
  && grep -q '^Icon=ezhou-computer' "$COMPUTER_DESKTOP"; then
  echo "  OK: This PC uses the Fluent computer icon and opens a valid Dolphin location"
else
  echo "  FAIL: This PC desktop icon missing or invalid" >&2
  fail=1
fi
if [ -f "$TRASH_DESKTOP" ] \
  && grep -q '^Exec=dolphin trash:/' "$TRASH_DESKTOP" \
  && grep -q '^Name\[zh_CN\]=回收站' "$TRASH_DESKTOP" \
  && grep -q '^Icon=ezhou-recycle-bin' "$TRASH_DESKTOP"; then
  echo "  OK: Recycle Bin uses the Fluent trash icon and opens trash:/"
else
  echo "  FAIL: Recycle Bin desktop icon missing or invalid" >&2
  fail=1
fi
AI_DESKTOP="$TMP/root/etc/skel/Desktop/ezhou-ai.desktop"
if [ -x "$AI_DESKTOP" ] \
  && grep -q '^Exec=/usr/local/bin/ezhou-ai-desktop' "$AI_DESKTOP" \
  && grep -q '^Icon=/usr/share/pixmaps/ezhou-logo.png' "$AI_DESKTOP" \
  && grep -q '^Terminal=false' "$AI_DESKTOP" \
  && grep -q 'desktop:/ezhou-ai\.desktop' "$LAYOUT_JS"; then
  echo "  OK: local AI desktop launcher is installed for new users and has a fixed Plasma grid slot"
else
  echo "  FAIL: local AI desktop launcher is missing from /etc/skel/Desktop or the Plasma layout" >&2
  fail=1
fi
POLKIT_RULE="$TMP/root/etc/polkit-1/rules.d/49-ezhou-live-software.rules"
if [ -f "$POLKIT_RULE" ] \
  && grep -q 'org.freedesktop.packagekit.' "$POLKIT_RULE" \
  && grep -q 'subject.user == "user"' "$POLKIT_RULE"; then
  echo "  OK: live user can install software without a password"
else
  echo "  FAIL: live PackageKit polkit rule is missing" >&2
  fail=1
fi

echo "--- Windows compatibility (optional) ---"
if grep -q 'squashfs-root/etc/ezhou/windows-compat-enabled$' "$TMP/fs.list"; then
  if grep -q 'squashfs-root/var/lib/flatpak/app/com.usebottles.bottles' "$TMP/fs.list" \
    && grep -q 'squashfs-root/etc/skel/.var/app/com.usebottles.bottles/data/bottles/runners/soda-11.0-10/bin/wine' "$TMP/fs.list"; then
    echo "  OK: full build includes Bottles + Wine Runner"
  else
    echo "  FAIL: full build is missing Bottles/Runner" >&2
    fail=1
  fi
else
  echo "  OK: Lite build (Bottles installable from App Center)"
fi

echo "--- boot branding ---"
ISO_CFG=""
for candidate in binary/isolinux/isolinux.cfg binary/ISOLINUX/ISOLINUX.CFG; do
  if [ -f "$candidate" ]; then ISO_CFG="$candidate"; break; fi
done
if [ -z "$ISO_CFG" ]; then
  mkdir -p "$TMP/boot"
  for p in /isolinux /ISOLINUX; do
    if xorriso -osirrox on -indev "$ISO" -extract "$p" "$TMP/boot" >/dev/null 2>&1; then
      ISO_CFG="$(find "$TMP/boot" -type f -name 'isolinux.cfg' | head -n 1)"
      [ -n "$ISO_CFG" ] && break
    fi
  done
fi
if [ -n "$ISO_CFG" ] && [ -f "$ISO_CFG" ]; then
  BIOS_LIVE_CFG="$(dirname "$ISO_CFG")/live.cfg"
  if grep -q '^menu hidden' "$ISO_CFG" \
    && grep -q '^timeout 1$' "$ISO_CFG" \
    && grep -q '^[[:space:]]*append .*timezone=Asia/Shanghai' "$BIOS_LIVE_CFG" 2>/dev/null \
    && grep -q '^[[:space:]]*append .*systemd.mask=ldconfig.service' "$BIOS_LIVE_CFG" 2>/dev/null; then
    echo "  OK: BIOS menu hidden, 0.1-second timeout, Beijing timezone and boot-time ldconfig rebuild masked"
  else
    echo "  FAIL: BIOS menu is not hidden with the 0.1-second timeout" >&2
    fail=1
  fi
else
  echo "  WARN: no isolinux.cfg (UEFI-only image?)"
fi
GRUB_CONFIGS=""
for candidate in binary/boot/grub/grub.cfg binary/boot/grub/grub-efi.cfg; do
  if [ -f "$candidate" ]; then GRUB_CONFIGS="$candidate"; break; fi
done
if [ -z "$GRUB_CONFIGS" ]; then
  mkdir -p "$TMP/grubdir"
  if xorriso -osirrox on -indev "$ISO" -extract /boot/grub "$TMP/grubdir" >/dev/null 2>&1; then
    # Platform directories contain wrapper configs that may have the timeout
    # settings but no kernel entries. Check every GRUB config and accept the
    # real menu configuration, wherever live-build placed it.
    GRUB_CONFIGS="$(find "$TMP/grubdir" -type f \( -name 'grub.cfg' -o -name 'grub-efi.cfg' \))"
  fi
fi
if [ -n "$GRUB_CONFIGS" ]; then
  GRUB_CFG=""
  for candidate in $GRUB_CONFIGS; do
    if grep -q 'timeout_style=hidden' "$candidate" \
      && grep -q '^set timeout=0$' "$candidate" \
      && grep -q 'quiet splash' "$candidate" \
      && grep -q 'timezone=Asia/Shanghai' "$candidate" \
      && grep -q 'systemd.mask=ldconfig.service' "$candidate"; then
      GRUB_CFG="$candidate"
      break
    fi
  done
  if [ -n "$GRUB_CFG" ]; then
    echo "  OK: GRUB hidden, quiet splash and Beijing timezone in kernel lines"
  else
    echo "  FAIL: GRUB boot menu/quiet-splash configuration incomplete" >&2
    for candidate in $GRUB_CONFIGS; do
      echo "  --- GRUB config diagnostics: $candidate ---" >&2
      grep -nE 'timeout_style|(^|[[:space:]])(linux|linuxefi|linux16)([[:space:]]|$)' "$candidate" \
        | head -10 >&2 || true
    done
    fail=1
  fi
else
  echo "  WARN: no GRUB config found"
fi

if grep -q '^GRUB_DEFAULT=0$' "$TMP/root/etc/default/grub" 2>/dev/null \
  && grep -q '^GRUB_TIMEOUT=3$' "$TMP/root/etc/default/grub" 2>/dev/null \
  && grep -q '^GRUB_TIMEOUT_STYLE=hidden$' "$TMP/root/etc/default/grub" 2>/dev/null \
  && grep -q '^GRUB_DISABLE_OS_PROBER=false$' "$TMP/root/etc/default/grub" 2>/dev/null \
  && grep -q '^GRUB_DISABLE_RECOVERY=true$' "$TMP/root/etc/default/grub" 2>/dev/null; then
  echo "  OK: installed GRUB auto-boots Ezhou Linux after a hidden 3-second timeout; Esc reveals the Windows/Linux menu"
else
  echo "  FAIL: installed GRUB auto-boot timeout or Windows os-prober settings are wrong" >&2
  fail=1
fi
if grep -q '^squashfs-root/etc/grub.d/30_uefi-firmware$' "$TMP/fs.list"; then
  echo "  FAIL: UEFI Firmware Settings GRUB entry script is still installed" >&2
  fail=1
else
  echo "  OK: the English UEFI Firmware Settings GRUB entry is removed from the installed system"
fi

if [ -f "$TMP/root/etc/xdg/baloofilerc" ] \
  && grep -q '^Indexing-Enabled=false$' "$TMP/root/etc/xdg/baloofilerc" 2>/dev/null \
  && grep -q '^Hidden=true$' "$TMP/root/etc/xdg/autostart/baloo_file.desktop" 2>/dev/null \
  && [ -L "$TMP/root/etc/systemd/user/kde-baloo.service" ] \
  && [ "$(readlink "$TMP/root/etc/systemd/user/kde-baloo.service")" = "/dev/null" ] \
  && [ -L "$TMP/root/etc/systemd/system/NetworkManager-wait-online.service" ] \
  && [ "$(readlink "$TMP/root/etc/systemd/system/NetworkManager-wait-online.service")" = "/dev/null" ] \
  && [ -f "$TMP/root/etc/systemd/system/ezhou-memory-tune.service" ] \
  && grep -q '^ExecStart=/usr/local/libexec/ezhou-memory-tune$' "$TMP/root/etc/systemd/system/ezhou-memory-tune.service" 2>/dev/null \
  && grep -q '^vm.vfs_cache_pressure = 50$' "$TMP/root/etc/sysctl.d/90-ezhou-performance.conf" 2>/dev/null; then
  echo "  OK: Baloo indexing and network-online wait are disabled; memory tuning is installed"
else
  echo "  FAIL: desktop performance tuning is incomplete" >&2
  fail=1
fi

if [ -x "$TMP/root/usr/local/bin/ezhou-browser-preload" ] \
  && grep -q '^Exec=/usr/local/bin/ezhou-browser-preload$' "$TMP/root/etc/xdg/autostart/ezhou-browser-preload.desktop" 2>/dev/null \
  && grep -q '^X-KDE-autostart-after=panel$' "$TMP/root/etc/xdg/autostart/ezhou-browser-preload.desktop" 2>/dev/null \
  && grep -q -- '--no-startup-window' "$TMP/root/usr/local/bin/ezhou-browser-preload" 2>/dev/null \
  && grep -q 'min_mem_kb=3300000' "$TMP/root/usr/local/bin/ezhou-browser-preload" 2>/dev/null; then
  echo "  OK: browser login preload is enabled and memory-gated"
else
  echo "  FAIL: browser login preload is missing or not memory-gated" >&2
  fail=1
fi

if [ -f "$TMP/root/usr/lib/systemd/system/systemd-timesyncd.service" ] \
  && grep -qx 'NTP=ntp.aliyun.com ntp.tencent.com ntp.ntsc.ac.cn' "$TMP/root/etc/systemd/timesyncd.conf.d/10-ezhou-ntp.conf" 2>/dev/null \
  && [ -L "$TMP/root/etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service" ] \
  && [ "$(readlink "$TMP/root/etc/systemd/system/sysinit.target.wants/systemd-timesyncd.service")" = "/usr/lib/systemd/system/systemd-timesyncd.service" ] \
  && [ "$(sed -n '3p' "$TMP/root/etc/adjtime" 2>/dev/null | tr -d '\r')" = "UTC" ]; then
  echo "  OK: time sync daemon is enabled with Chinese NTP servers and the RTC is UTC"
else
  echo "  FAIL: time synchronization configuration is incomplete" >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  echo "KDE ISO verification failed." >&2
  exit 1
fi
echo "KDE ISO verification passed."
