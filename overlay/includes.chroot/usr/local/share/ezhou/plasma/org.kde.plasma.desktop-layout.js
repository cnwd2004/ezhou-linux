/*
    Ezhou Linux default Plasma layout (Plasma 5.27 / KDE Frameworks 5.103).

    This script is installed into the "org.ezhou.windows11.desktop" package
    as contents/layouts/org.kde.plasma.desktop-layout.js. ShellCorona evaluates
    it once, on the first login of a fresh profile (i.e. when there is no
    plasma-org.kde.plasma.desktop-appletsrc yet), and the result is then saved
    as the user's own layout.

    It creates a focused Windows 11 taskbar and desktop:

      1. only the application menu is kept on the left, with an expanding
         spacer pushing the tray and clock to the right;
      2. desktop icons fill a column from top to bottom (Windows style) instead
         of running left to right, because Folder View's "arrangement" defaults
         to rows;
      3. the clock is a two-line 24h/dd block instead of the locale's one-line
         "2026/12/12 2:29 下午" string;
      4. the panel gets a little more height so the two-line clock has room;
      5. the Application Launcher button uses the Ezhou brand mark instead of
         KDE's start-here-kde gear.

    Do not use ES6 arrows/let/const here: the Plasma script engine (Qt 5
    QJSEngine) is fine with them, but keeping this file ES5 makes it easy to
    lint with plain node --check and to run in older Plasma versions.
*/

/* ------------------------------------------------------------------ panel */

/* Replace the stock launcher + task-manager panel with the requested minimal
   layout: Start on the left, tray and clock on the right. */
var oldPanels = panels();
for (var p = oldPanels.length - 1; p >= 0; p--) {
    oldPanels[p].remove();
}

var panel = new Panel("dock");
panel.location = "bottom";
panel.alignment = "left";
var panelScreenRect = screenGeometry(panel.screen >= 0 ? panel.screen : 0);
var desiredLength = (panelScreenRect && panelScreenRect.width > 0)
    ? panelScreenRect.width
    : Math.round(gridUnit * 64);
panel.minimumLength = desiredLength;
panel.maximumLength = desiredLength;
panel.length = desiredLength;
panel.height = 2 * Math.floor(gridUnit * 2.75 / 2);

var launcher = panel.addWidget("org.kde.plasma.kickoff");
launcher.currentConfigGroup = ["General"];
launcher.writeConfig("icon", "ezhou-start");

var spacer = panel.addWidget("org.kde.plasma.panelspacer");
spacer.currentConfigGroup = ["General"];
spacer.writeConfig("expanding", true);

var tray = panel.addWidget("org.kde.plasma.systemtray");
var clock = panel.addWidget("org.kde.plasma.digitalclock");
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

/* Hide the empty removable-device item in the tray. HiddenItems still works
   when a device notifier instance is created later by status notifier. */
var trayContainmentId = tray.readConfig("SystrayContainmentId");
if (trayContainmentId) {
    var trayContainment = desktopById(trayContainmentId);
    if (trayContainment) {
        trayContainment.currentConfigGroup = ["General"];
        var hiddenItems = trayContainment.readConfig("hiddenItems", "");
        if (hiddenItems.indexOf("org.kde.plasma.devicenotifier") === -1) {
            if (hiddenItems.length > 0 && hiddenItems.charAt(hiddenItems.length - 1) !== ",") {
                hiddenItems += ",";
            }
            trayContainment.writeConfig(
                "hiddenItems",
                hiddenItems + "org.kde.plasma.devicenotifier"
            );
        }
    }
}

/* ---------------------------------------------------------------- desktop */

var desktops = desktopsForActivity(currentActivity());
for (var i = 0; i < desktops.length; i++) {
    var desktop = desktops[i];

    desktop.wallpaperPlugin = "org.kde.image";

    /* Folder View containment settings live in [Containments][N][General]. */
    desktop.currentConfigGroup = ["General"];

    /* 1 = Columns: fill the left column from top to bottom, like Windows. */
    desktop.writeConfig("arrangement", 1);
    desktop.writeConfig("alignment", 0);     /* 0 = left */
    desktop.writeConfig("sortMode", 1);      /* 1 = by name, keeps the column order */
    desktop.writeConfig("sortDirsFirst", true);
    desktop.writeConfig("sortDesc", false);
    desktop.writeConfig("labelMode", 0);     /* no "Desktop" caption above the icons */
    desktop.writeConfig("iconSize", 3);      /* 3 = 64 px, Plasma default */
    desktop.writeConfig("labelWidth", 1);    /* medium */
    desktop.writeConfig("textLines", 2);
}
