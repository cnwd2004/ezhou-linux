#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/root/etc/ezhou" "$TMP/root/etc/default" "$TMP/root/boot/grub"
FILE=$TMP/root/etc/default/grub
cat >"$FILE" <<'EOF'
GRUB_DEFAULT=0
GRUB_CMDLINE_LINUX="rd.luks.uuid=1122 rootflags=subvol=@ security=selinux"
GRUB_CMDLINE_LINUX_DEFAULT="boot=live systemd.mask=ldconfig.service quiet"
GRUB_TIMEOUT=3
GRUB_ENABLE_CRYPTODISK=y
EOF
HELPER="$ROOT/overlay/includes.chroot/usr/local/libexec/ezhou-installed-grub"
POLICY="$ROOT/overlay/includes.chroot/usr/local/libexec/ezhou-installed-grub-policy"
for f in "$HELPER" "$POLICY" \
  "$ROOT/overlay/includes.chroot/usr/local/libexec/ezhou-installed-plymouth" \
  "$ROOT/overlay/hooks/normal/0080-ezhou-plymouth.hook.chroot"; do
  sh -n "$f"
done
( env TARGET_GRUB="$FILE" EZHOU_GRUB_CMDLINE_LINUX_DEFAULT="quiet splash loglevel=3 vt.global_cursor_default=0" sh "$HELPER" --profile )
. "$FILE"
test "$GRUB_CMDLINE_LINUX_DEFAULT" = "quiet splash loglevel=3 vt.global_cursor_default=0"
printf '%s\n' "$GRUB_CMDLINE_LINUX" | grep -F 'rd.luks.uuid=1122 rootflags=subvol=@ security=selinux'
grep -q '^GRUB_ENABLE_CRYPTODISK=y$' "$FILE"
! grep -q 'boot=live\|ldconfig' "$FILE"
cat >"$TMP/entry.cfg" <<'EOF'
menuentry "Ezhou" {
  linux /boot/vmlinuz-6.1 root=UUID=1234 ro quiet splash loglevel=3 vt.global_cursor_default=0
  initrd /boot/initrd.img-6.1
}
EOF
env TARGET_GRUB="$FILE" sh "$HELPER" --verify "$TMP/entry.cfg"
sed 's/ splash/ audit=1/' "$TMP/entry.cfg" >"$TMP/bad.cfg"
if env TARGET_GRUB="$FILE" sh "$HELPER" --verify "$TMP/bad.cfg"; then echo "unexpected pass $LINENO" >&2; exit 1; fi
sed 's/audit=1/systemd.mask=ldconfig.service/' "$TMP/bad.cfg" >"$TMP/masked.cfg"
if env TARGET_GRUB="$FILE" sh "$HELPER" --verify "$TMP/masked.cfg"; then echo "unexpected pass $LINENO" >&2; exit 1; fi
mkdir -p "$TMP/root/usr/share/plymouth/themes/ezhou"
printf 'ModuleName=script\n' >"$TMP/root/usr/share/plymouth/themes/ezhou/ezhou.plymouth"
echo '#!/bin/sh' >"$TMP/root/usr/share/plymouth/themes/ezhou/ezhou.script"
echo background >"$TMP/root/usr/share/plymouth/themes/ezhou/background.png"
echo EZ_BOOT_IMAGE=/boot/grub/ezhou-grub.bmp >"$TMP/root/etc/ezhou/grub-background"
echo image >"$TMP/root/boot/grub/ezhou-grub.bmp"
# The policy is in Debian GRUB generator; test its syntax and its selectable result on a scratch root.
mkdir -p "$TMP/root/etc/ezhou" "$TMP/root/boot/grub" "$TMP/root/usr/share/plymouth/themes/ezhou"
printf 'ModuleName=script\n' >"$TMP/root/usr/share/plymouth/themes/ezhou/ezhou.plymouth"
printf 'x\n' >"$TMP/root/usr/share/plymouth/themes/ezhou/ezhou.script"
printf 'x\n' >"$TMP/root/usr/share/plymouth/themes/ezhou/background.png"
printf 'EZ_BOOT_IMAGE=/boot/grub/ezhou-grub.bmp\n' >"$TMP/root/etc/ezhou/grub-background"
printf 'x\n' >"$TMP/root/boot/grub/ezhou-grub.bmp"
env EZHOU_BOOT_ROOT="$TMP/root" sh "$POLICY" >"$TMP/grub-root-policy"
if ! grep -q 'background_image /boot/grub/ezhou-grub.bmp' "$TMP/grub-root-policy"; then cat "$TMP/grub-root-policy" >&2; echo NOIMG >&2; exit 1; fi
echo "installed boot policy tests passed"
