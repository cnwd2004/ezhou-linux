/*
    Ezhou Linux default Plasma layout (Plasma 6 / KDE Frameworks 6).

    This script is installed into the "org.ezhou.windows11.desktop" package
    as contents/layouts/org.kde.plasma.desktop-layout.js. ShellCorona evaluates
    it once, on the first login of a fresh profile (i.e. when there is no
    plasma-org.kde.plasma.desktop-appletsrc yet), and the result is then saved
    as the user's own layout.

    It keeps the stock, tested Plasma panel and removes only the launchers
    the user does not want:

      1. pinned task-manager launchers, pager and input-method panel are
         removed; the show-desktop button is kept on the right of the
         taskbar, Start remains on the left and the tray and clock remain on
         the right;
      2. desktop icons fill a column from top to bottom (Windows style) instead
         of running left to right, because Folder View's "arrangement" defaults
         to rows;
      3. the clock is a two-line 24h/dd block instead of the locale's one-line
         "2026/12/12 2:29 下午" string;
      4. the panel gets a little more height so the two-line clock has room;
      5. the Application Launcher button uses a Fluent-blue four-pane Start
         glyph instead of KDE's start-here-kde gear or an unrelated app icon.
      6. Fcitx's text indicator is pinned in the right system tray beside the
         clock, while the empty removable-device entry stays hidden.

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

loadTemplate("org.kde.plasma.desktop.defaultPanel");

var panelList = panels();
if (panelList.length > 0) {
    var panel = panelList[0];

    /* Plasma 6 floating panels dock/undock as windows touch their edge, which
       makes the whole taskbar visibly jump on this desktop. Keep one fixed,
       edge-to-edge taskbar and let Plasma fill the current screen width;
       never pin a pixel width captured before KScreen finishes configuring
       the VirtualBox display. */
    panel.floating = false;
    panel.lengthMode = "fill";
    panel.alignment = "left";

    if (typeof gridUnit !== "undefined") {
        panel.height = 2 * Math.floor(gridUnit * 2.75 / 2);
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

    /* Remove visual clutter that has no useful role on this desktop, but
       keep the Windows-style "Show Desktop" button on the right of the
       taskbar. */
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

    /* Ensure the Show Desktop button exists (stock template keeps it; if a
       profile/template omitted it, add it explicitly). */
    var alreadyHasShowDesktop = panel.widgets("org.kde.plasma.showdesktop").length > 0;
    if (!alreadyHasShowDesktop && typeof panel.addWidget === "function") {
        panel.addWidget("org.kde.plasma.showdesktop");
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

    var notifications = panel.widgets("org.kde.plasma.notifications");
    for (var n = 0; n < notifications.length; n++) {
        notifications[n].currentConfigGroup = ["General"];
        notifications[n].writeConfig("icon", "notification-symbolic");
    }

    var launchers = panel.widgets("org.kde.plasma.kickoff");
    for (var l = 0; l < launchers.length; l++) {
        launchers[l].currentConfigGroup = ["General"];
        launchers[l].writeConfig("icon", "ezhou-win11-start");
        /* Windows-like Start menu: a pinned grid of common applications,
           categorized All Apps list sorted alphabetically, recent apps and a
           clear search field (Kickoff's stock search field). */
        launchers[l].writeConfig(
            "favorites",
            "preferred://browser,ezhou-explorer.desktop,org.kde.konsole.desktop,ezhou-ai.desktop,ezhou-app-center.desktop,ezhou-settings.desktop"
        );
        launchers[l].writeConfig("favoritesPortedToKAstats", false);
        launchers[l].writeConfig("favoritesDisplay", 0);   /* grid */
        launchers[l].writeConfig("applicationsDisplay", 1); /* list */
        launchers[l].writeConfig("alphaSort", true);
        launchers[l].writeConfig("compactMode", false);
        launchers[l].writeConfig("switchCategoryOnHover", false);
        launchers[l].writeConfig(
            "systemApplications",
            "ezhou-settings.desktop,ezhou-explorer.desktop,ezhou-app-center.desktop"
        );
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

        /* Keep the notification bell visible in the right tray. Plasma ships
           it as a nested tray applet in some versions, so only pin it when
           the applet is actually present or was hidden/disabled; this avoids
           adding a phantom entry to a profile that uses another notifier. */
        var notificationsTrayId = "org.kde.plasma.notifications";
        var notificationsPresent = false;
        if (typeof trays[s].widgets === "function") {
            notificationsPresent = trays[s].widgets(notificationsTrayId).length > 0;
        }
        if (typeof trayContainment.widgets === "function") {
            notificationsPresent = notificationsPresent
                || trayContainment.widgets(notificationsTrayId).length > 0;
        }
        if (notificationsPresent
            || hidden.indexOf(notificationsTrayId) !== -1
            || disabled.indexOf(notificationsTrayId) !== -1) {
            ensureTrayItem(shown, notificationsTrayId);
            removeTrayItem(hidden, notificationsTrayId);
            removeTrayItem(disabled, notificationsTrayId);
        }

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
