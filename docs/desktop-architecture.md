# Desktop configuration architecture

## Single source of truth

The visible KDE values are defined once in:

```text
overlay/includes.chroot/usr/local/share/ezhou/desktop-policy.sh
```

`ezhou-render-desktop-config` generates all derived files from that policy:

- `/etc/skel/.config/{kdeglobals,kwinrc,plasmarc,ksplashrc,kwalletrc}`
- `/etc/skel/.config/Kvantum/kvantum.kvconfig`
- `/etc/skel/.config/plasma-workspace/env/10-ezhou-qt-style.sh`
- `/etc/xdg/kwinrc`
- the Look-and-Feel package's `contents/defaults`
- the Look-and-Feel `org.kde.plasma.desktop-prelayout.js`
- `/etc/xdg/autostart/ezhou-kde-defaults.desktop`
- `/usr/local/bin/ezhou-kde-defaults`

Hooks call the renderer during the image build. They must not write the same
theme, decoration, icon, color or window-button values independently.

## First login

The first-login helper applies the selected global theme and wallpaper once.
It creates `~/.config/ezhou-theme-v7` only after every required apply command
succeeds. A failed attempt is logged in
`~/.cache/ezhou-lookandfeel.log` and retried on the next login. Later logins do
not reapply the theme or rewrite the user's configuration.

## Desktop context menu

Plasma's C++ context-menu plugin owns actions such as Add Panel, Configure
Display Settings and Edit Mode. The Look-and-Feel pre-layout script writes
their configuration through Plasma's `ConfigFile` API before containments are
loaded:

```text
[ActionPlugins][0][RightButton;NoModifier]
```

The Folder View patch keeps only Plasma's native `refresh` shared action.
A narrow Perl patcher then appends the project actions after that native
action. It fails the build when the Plasma source no longer matches instead of
silently producing a partially modified menu.

## Fast verification

Run:

```sh
./tests/run.sh
```

These tests execute the real renderer and patcher against temporary roots. They
cover generated KConfig consistency, one-time first-login behaviour, failure
retry, context-menu source selection, action ordering and Desktop Entry
escaping. They take seconds and run before the full ISO build.

## Runtime acceptance

Fast tests do not prove that Plasma rendered the result. A release still needs
a clean VM that checks:

1. Windows 11 Fluent global style, icons and window buttons after login.
2. Full-width panel; Start on the left; clock and tray on the right.
3. Desktop menu contains only the selected actions and every action opens.
4. Chromium opens without a KWallet prompt.
5. `systemd-analyze` and first-login logs contain no errors.
6. Installation to a fresh virtual disk completes.
