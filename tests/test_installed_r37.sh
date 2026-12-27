#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
sh tests/test_installed_boot.sh
# R37 desktop inputs must be in the actual build, not only in a branch name.
grep -q 'task-kde-desktop' overlay/hooks/normal/0001-ezhou-packages.hook.chroot
grep -q '^EZHOU_LOOK_AND_FEEL="org.ezhou.windows11.desktop"' overlay/includes.chroot/usr/local/share/ezhou/desktop-policy.sh
grep -q '^EZHOU_PLASMA_THEME="Fluent-light"' overlay/includes.chroot/usr/local/share/ezhou/desktop-policy.sh
! grep -q 'task-xfce-desktop' overlay/hooks/normal/0001-ezhou-packages.hook.chroot
! grep -RsEq 'startxfce4|lightdm|xfdesktop' overlay/includes.chroot/etc/skel/.config overlay/hooks/normal/0100-ezhou-brand.hook.chroot
[ -x overlay/hooks/normal/0080-ezhou-plymouth.hook.chroot ]
[ -x overlay/hooks/normal/0200-ezhou-splash.hook.binary ]
[ ! -e overlay/hooks/normal/0050-ezhou-win7theme.hook.chroot ]
[ -e overlay/includes.chroot/usr/share/icons/Fluent/index.theme ]
[ -e overlay/includes.chroot/usr/share/aurorae/themes/Fluent-light/metadata.desktop ]
[ -e overlay/includes.chroot/usr/share/ezhou/installed-boot.conf ]
[ -e overlay/includes.chroot/etc/calamares/modules/ezhou-installed-boot-default.conf ]
grep -q '/usr/local/libexec/ezhou-installed-plymouth' overlay/includes.chroot/etc/calamares/modules/ezhou-installed-boot-default.conf
grep -q 'initramfs' overlay/includes.chroot/etc/calamares/settings.conf
echo 'R37 Plasma build and installed boot policy tests passed'