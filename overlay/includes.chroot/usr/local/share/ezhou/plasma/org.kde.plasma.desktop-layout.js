/*
    Ezhou Linux default Plasma layout (Plasma 6 / KDE Frameworks 6).

    This script is installed into the "org.ezhou.windows11.desktop" package
    as contents/layouts/org.kde.plasma.desktop-layout.js. ShellCorona evaluates
    it once, on the first login of a fresh profile (i.e. when there is no
    plasma-org.kde.plasma.desktop-appletsrc yet), and the result is then saved
    as the user's own layout.

    The taskbar is built explicitly so the first login already looks like
    Windows 11 instead of the stock KDE bar:

      1. one fixed, full-width bottom panel (never floating, so it cannot
         jump between docked and floating states);
      2. Start and the icon-only task manager sit in the CENTRE.  Two
         expanding "Panel Spacer" applets are placed around them: Plasma's
         spacer computes equal halves, so the group between the spacers is
         centred while the last spacer pushes the tray group to the right
         edge, exactly like the Windows 11 taskbar;
      3. no pinned task-manager launchers, pager, input-method panel or
         show-desktop button;
      4. desktop icons fill a column from top to bottom (Windows style)
         instead of running left to right, because Folder View's
         "arrangement" defaults to rows;
      5. the clock is a two-line 24h/dd block instead of the locale's one-line
         "2026/12/12 2:29 下午" string;
      6. the panel gets a little more height so the two-line clock has room;
      7. the Application Launcher button uses a Fluent-blue four-pane Start
         glyph instead of KDE's start-here-kde gear or an unrelated app icon;
      8. The notification bell and Fcitx's text indicator are pinned in the
          right system tray beside the clock, while the empty removable-device
          entry stays hidden.  Plasma only shows the bell while it is Active
          (unread notifications), so an explicit shownItems entry is required
          for it to be visible on a clean session too.

    Do not use ES6 arrows/let/const here: the Plasma script engine (Qt 5
    QJSEngine) is fine with them, but keeping this file ES5 makes it easy to
    lint with plain node --check and to run in older Plasma versions.
*/

function readTrayList(trayContainment, key) {
    var raw = String(trayContainment.readConfig(key, "") || "");
    var parts = raw.split(",");
    var result = [];
    for (var p = 0; p < parts.length; p++) {
        var item = parts[p].replace(/^\s+|\s+$/g, "");
        if (item.length > 0 && result.indexOf(item) === -1) {
            result.push(item);
        }
    }
    return result;
}

function removeTrayItem(list, item) {
    var at = list.indexOf(item);
    if (at !== -1) {
        list.splice(at, 1);
    }
}

function ensureTrayItem(list, item) {
    if (list.indexOf(item) === -1) {
        list.push(item);
    }
}

/* ------------------------------------------------------------------ panel */

/* Windows 11 taskbar: full width, Start + tasks centred, tray at the right.
   Two expanding panel spacers implement that layout with the stock Plasma
   applets; see the header comment.  The spacer's default configuration is
   "expanding", so no extra writeConfig is needed. */
var panel = new Panel;
panel.floating = false;
panel.lengthMode = "fill";
panel.alignment = "center";

if (typeof gridUnit !== "undefined") {
    panel.height = 2 * Math.floor(gridUnit * 2.75 / 2);
}

panel.addWidget("org.kde.plasma.panelspacer");
panel.addWidget("org.kde.plasma.kickoff");
panel.addWidget("org.kde.plasma.icontasks");
panel.addWidget("org.kde.plasma.panelspacer");
panel.addWidget("org.kde.plasma.marginsseparator");
panel.addWidget("org.kde.plasma.systemtray");
panel.addWidget("org.kde.plasma.digitalclock");
/* Windows 7/11-style Show Desktop button at the far right of the taskbar.
   Plasma's minimizeall applet uses the showdesktop implementation and
   minimizes all windows on the first click, restoring them on the next. */
panel.addWidget("org.kde.plasma.minimizeall");
var showDesktopButtons = panel.widgets("org.kde.plasma.minimizeall");
for (var sd = 0; sd < showDesktopButtons.length; sd++) {
    showDesktopButtons[sd].currentConfigGroup = ["General"];
    showDesktopButtons[sd].writeConfig("icon", "user-desktop-symbolic");
}

/* Keep task switching, but clear all pinned launch buttons. */
var managerTypes = [
    "org.kde.plasma.icontasks",
    "org.kde.plasma.taskmanager"
];
for (var mt = 0; mt < managerTypes.length; mt++) {
    var managers = panel.widgets(managerTypes[mt]);
    for (var t = 0; t < managers.length; t++) {
        managers[t].currentConfigGroup = ["General"];
        managers[t].writeConfig("launchers", "");
    }
}

/* Remove visual clutter that has no useful role on this desktop.  The panel
   is built above without these applets; the loop is kept so a layout that
   is re-applied over an older profile still drops them. */
var removeTypes = [
    "org.kde.plasma.pager",
    "org.kde.plasma.kimpanel"
];
for (var r = 0; r < removeTypes.length; r++) {
    var unwanted = panel.widgets(removeTypes[r]);
    for (var u = unwanted.length - 1; u >= 0; u--) {
        unwanted[u].remove();
    }
}

var clocks = panel.widgets("org.kde.plasma.digitalclock");
for (var c = 0; c < clocks.length; c++) {
    var clock = clocks[c];
    clock.currentConfigGroup = ["Appearance"];
    clock.writeConfig("showDate", true);
    clock.writeConfig("dateDisplayFormat", 2); /* 2 = BelowTime */
    clock.writeConfig("dateFormat", "custom");
    clock.writeConfig("customDateFormat", "M月d日 ddd");
    clock.writeConfig("use24hFormat", 2);
    clock.writeConfig("showSeconds", false);
    clock.writeConfig("showLocalTimezone", false);
    clock.writeConfig("autoFontAndSize", false);
    clock.writeConfig("fontFamily", "Inter");
    clock.writeConfig("fontWeight", 63); /* QFont::DemiBold */
    clock.writeConfig("fontSize", 12);
}

var launchers = panel.widgets("org.kde.plasma.kickoff");
for (var l = 0; l < launchers.length; l++) {
    launchers[l].currentConfigGroup = ["General"];
    launchers[l].writeConfig("icon", "ezhou-win11-start");
    /* r46: the first-login Favorites list contains exactly the browser and
       the local AI assistant.  System applications are hidden from the menu
       by ezhou-app-menu-visibility; the favorite-sync service still adds
       applications the user installs later. */
    launchers[l].writeConfig(
        "favorites",
        "preferred://browser,applications:ezhou-ai.desktop"
    );
    launchers[l].writeConfig("favoritesPortedToKAstats", false);
}

/* Pin Fcitx's StatusNotifier item (its SNI Id is exactly "Fcitx") in the
   right tray so its text label is always visible next to the clock.
   StatusNotifier services can appear after the panel layout runs, so
   write Plasma's forced-visibility lists rather than moving live widgets. */
var trays = panel.widgets("org.kde.plasma.systemtray");
for (var s = 0; s < trays.length; s++) {
    var trayContainmentId = trays[s].readConfig("SystrayContainmentId");
    if (!trayContainmentId) {
        continue;
    }
    var trayContainment = desktopById(trayContainmentId);
    if (!trayContainment) {
        continue;
    }
    trayContainment.currentConfigGroup = ["General"];

    var fcitxTrayId = "Fcitx";
    var shown = [];
    var hidden = [];
    var disabled = [];

    shown = readTrayList(trayContainment, "shownItems");
    hidden = readTrayList(trayContainment, "hiddenItems");
    disabled = readTrayList(trayContainment, "disabledStatusNotifiers");

    ensureTrayItem(shown, fcitxTrayId);
    removeTrayItem(hidden, fcitxTrayId);
    removeTrayItem(disabled, fcitxTrayId);

    /* r45: the Notifications applet reports PassiveStatus when there are no
       unread items, which makes Plasma collapse it into the overflow popup.
       Pin it (same mechanism as Fcitx) so the notification bell stays visible
       on the taskbar all the time, like the Windows 11 notification icon. */
    var notificationsTrayId = "org.kde.plasma.notifications";
    ensureTrayItem(shown, notificationsTrayId);
    removeTrayItem(hidden, notificationsTrayId);
    removeTrayItem(disabled, notificationsTrayId);

    /* Hide the empty removable-device entry in the tray. HiddenItems still
       works when device notifier is created later by status notifier. */
    ensureTrayItem(hidden, "org.kde.plasma.devicenotifier");

    trayContainment.writeConfig("shownItems", shown.join(","));
    trayContainment.writeConfig("hiddenItems", hidden.join(","));
    trayContainment.writeConfig(
        "disabledStatusNotifiers",
        disabled.join(",")
    );
}

/* ---------------------------------------------------------------- desktop */

var desktops = desktopsForActivity(currentActivity());
for (var i = 0; i < desktops.length; i++) {
    var desktop = desktops[i];

    desktop.wallpaperPlugin = "org.kde.image";
    desktop.currentConfigGroup = ["Wallpaper", "org.kde.image", "General"];
    desktop.writeConfig("Image", "file:///usr/share/backgrounds/ezhou/wallpaper.png");
    desktop.writeConfig("FillMode", 2); /* PreserveAspectCrop */

    /* Folder View containment settings live in [Containments][N][General]. */
    desktop.currentConfigGroup = ["General"];

    /* 1 = Columns: fill the left column from top to bottom, like Windows. */
    desktop.writeConfig("arrangement", 1);
    desktop.writeConfig("alignment", 0);     /* 0 = left */
    desktop.writeConfig("sortMode", -1);     /* -1 = manual, deterministic order */
    desktop.writeConfig("sortDirsFirst", true);
    desktop.writeConfig("sortDesc", false);
    desktop.writeConfig("labelMode", 0);     /* no "Desktop" caption above the icons */
    desktop.writeConfig("iconSize", 3);      /* 3 = 64 px, Plasma default */
    desktop.writeConfig("labelWidth", 1);    /* medium */
    desktop.writeConfig("textLines", 2);

    /* Replace visible-name sorting with fixed Windows-style grid positions.
       Entries after the grid header are (resource URL, row, stripe) triples. */
    var desktopRect = screenGeometry(desktop.screen >= 0 ? desktop.screen : 0);
    var desktopKey = Math.round(desktopRect.width) + "x" + Math.round(desktopRect.height);
    var iconPositions = {};
    iconPositions[desktopKey] = [
        "1", "7",
        "desktop:/my-computer.desktop", "0", "0",
        "desktop:/trash.desktop", "0", "1",
        "desktop:/ezhou-app-center.desktop", "0", "2",
        "desktop:/ezhou-browser.desktop", "0", "3",
        "desktop:/ezhou-ai.desktop", "0", "4",
        "desktop:/install-ezhou.desktop", "0", "5"
    ];
    desktop.writeConfig("positions", JSON.stringify(iconPositions));
}
