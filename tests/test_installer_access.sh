#!/bin/sh
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT INT TERM

ROOT="$TMP/root"
mkdir -p "$ROOT/usr/local/bin"
printf '#!/bin/bash\nexec /usr/bin/calamares\n' > "$ROOT/usr/local/bin/ezhou-installer"
chmod 0644 "$ROOT/usr/local/bin/ezhou-installer"

sh "$REPO_ROOT/overlay/hooks/normal/0105-ezhou-installer-access.hook.chroot" "$ROOT"

RULES="$ROOT/etc/polkit-1/rules.d/60-ezhou-calamares.rules"
SUDOERS="$ROOT/etc/sudoers.d/ezhou-installer"

# polkit: the Calamares action, granted to the sudo group without a dialog.
test -f "$RULES"
grep -q 'com.github.calamares.calamares.pkexec.run' "$RULES"
grep -q 'io.calamares.calamares.pkexec.run' "$RULES"
grep -q 'subject.isInGroup("sudo")' "$RULES"
grep -q 'return polkit.Result.YES;' "$RULES"

# sudoers: installer + the two fstab moves, no password, for the sudo group.
test -f "$SUDOERS"
grep -q '^%sudo ALL=(root) NOPASSWD: /usr/bin/calamares, /usr/bin/mv /etc/fstab /etc/fstab.orig.calamares, /usr/bin/mv /etc/fstab.orig.calamares /etc/fstab$' \
  "$SUDOERS"

# The launcher becomes executable and has both start paths plus the live check.
test -x "$ROOT/usr/local/bin/ezhou-installer"
LAUNCHER="$REPO_ROOT/overlay/includes.chroot/usr/local/bin/ezhou-installer"
grep -q 'pkexec /usr/bin/calamares' "$LAUNCHER"
grep -q 'sudo -n /usr/bin/calamares' "$LAUNCHER"
grep -q '/run/live/medium' "$LAUNCHER"
# v1.7.22 only retried sudo on 126/127; a plain exit 1 left a silent desktop
# icon.  Any pkexec failure must fall back, and any final failure must be
# shown on screen.
grep -q 'if \[ "$status" -ne 0 \]; then' "$LAUNCHER"
if grep -q 'status" -eq 126 \] || \[ "\$status" -eq 127' "$LAUNCHER"; then
  echo "launcher still only falls back on 126/127" >&2
  exit 1
fi
grep -q 'zenity' "$LAUNCHER"
bash -n "$LAUNCHER"
# No executable line may delegate to Debian's terminal-only install-debian.
if grep -v '^[[:space:]]*#' "$LAUNCHER" | grep -q 'install-debian'; then
  echo "launcher still delegates to Debian's terminal-only install-debian" >&2
  exit 1
fi

# The packages that make the above work must be installed by the image.
# Instead of grepping the file, run the hook against an apt-get stub and
# look at what it would really install. A "# ..." comment inside the
# backslash-continued package list silently swallows every package after
# it (v1.7.19 shipped "plymouth: not found" that way), and a text grep for
# the package name would still pass.
STUB="$TMP/stub"
mkdir -p "$STUB"
cat > "$STUB/apt-get" <<'STUB_EOF'
#!/bin/sh
printf '%s\n' "$@" | grep -v '^-' > "$APT_STUB_OUT.tmp" || true
if [ -f "$APT_STUB_OUT" ]; then cat "$APT_STUB_OUT" >> "$APT_STUB_OUT.tmp"; fi
mv "$APT_STUB_OUT.tmp" "$APT_STUB_OUT"
STUB_EOF
chmod +x "$STUB/apt-get"
APT_STUB_OUT="$TMP/apt-args" PATH="$STUB:$PATH" \
  sh "$REPO_ROOT/overlay/hooks/normal/0001-ezhou-packages.hook.chroot"
for pkg in plymouth policykit-1-gnome efibootmgr zenity x11-xserver-utils \
  xdg-desktop-portal xdg-desktop-portal-gtk squashfs-tools; do
  grep -qx "$pkg" "$TMP/apt-args" || {
    echo "package $pkg is not passed to apt-get by 0001-ezhou-packages.hook.chroot" >&2
    exit 1
  }
done

# Every hook and helper must at least parse.
for f in "$REPO_ROOT"/overlay/hooks/normal/* "$LAUNCHER"; do
  case "$f" in
    *.chroot) sh -n "$f" ;;
    *) bash -n "$f" ;;
  esac
done

# The Plymouth hook must refuse to build without plymouth instead of exiting 0.
PLYMOUTH_HOOK="$REPO_ROOT/overlay/hooks/normal/0080-ezhou-plymouth.hook.chroot"
grep -q 'ERROR: plymouth is not installed' "$PLYMOUTH_HOOK"
if grep -q 'plymouth-set-default-theme >/dev/null 2>&1 || exit 0' "$PLYMOUTH_HOOK"; then
  echo "Plymouth hook silently skips when plymouth is missing" >&2
  exit 1
fi

# Calamares installs grub from the installation medium: it needs an apt pool
# with both bootloaders on the ISO.
for list in ezhou-grub-efi.list.binary ezhou-grub-pc.list.binary; do
  test -s "$REPO_ROOT/overlay/package-lists/$list"
done
grep -qx 'grub-efi-amd64' "$REPO_ROOT/overlay/package-lists/ezhou-grub-efi.list.binary"
grep -qx 'grub-pc' "$REPO_ROOT/overlay/package-lists/ezhou-grub-pc.list.binary"

echo "installer access tests passed"
