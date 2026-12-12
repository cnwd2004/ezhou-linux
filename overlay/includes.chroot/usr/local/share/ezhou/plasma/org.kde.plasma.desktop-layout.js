/*
    Ezhou Linux default Plasma layout (Plasma 5.27 / KDE Frameworks 5.103).

    This script is installed into the "org.ezhou.desktop" look-and-feel package
    as contents/layouts/org.kde.plasma.desktop-layout.js. ShellCorona evaluates
    it once, on the first login of a fresh profile (i.e. when there is no
    plasma-org.kde.plasma.desktop-appletsrc yet), and the result is then saved
    as the user's own layout.

    It keeps the stock panel widgets but fixes five things that made the VM
    look like a conventional left-aligned KDE desktop instead of Windows 11:

      1. the bottom panel is shortened and centered like the Windows 11
         taskbar instead of spanning the whole screen edge;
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

loadTemplate("org.kde.plasma.desktop.defaultPanel");

/* ------------------------------------------------------------------ panel */

var panelList = panels();
if (panelList.length > 0) {
    var panel = panelList[0];

    /* A full-width Plasma panel still reads as KDE even with a Fluent palette.
       Use a compact centered taskbar like Windows 11. */
    var panelScreenRect = screenGeometry(panel.screen >= 0 ? panel.screen : 0);
    var desiredLength = (panelScreenRect && panelScreenRect.width > 0)
        ? Math.round(panelScreenRect.width * 0.82)
        : Math.round(gridUnit * 64);
    panel.alignment = "center";
    panel.minimumLength = desiredLength;
    panel.maximumLength = desiredLength;
    panel.length = desiredLength;

    /* Stock height is 2 * floor(gridUnit * 2.5 / 2) (~42 px with Inter 10).
       A two-line clock needs a bit more breathing room. */
    if (typeof gridUnit !== "undefined") {
        panel.height = 2 * Math.floor(gridUnit * 2.75 / 2);
    }

    var clocks = panel.widgets("org.kde.plasma.digitalclock");
    for (var c = 0; c < clocks.length; c++) {
        var clock = clocks[c];
        clock.currentConfigGroup = ["Appearance"];

        /* Two lines, always: time on top, date below. */
        clock.writeConfig("showDate", true);
        clock.writeConfig("dateDisplayFormat", 2); /* 2 = BelowTime */
        clock.writeConfig("dateFormat", "custom");
        clock.writeConfig("customDateFormat", "M月d日 ddd");

        /* 24-hour clock (2 = Qt.Checked). "default" would follow the zh_CN
           locale and produce "下午2:29". */
        clock.writeConfig("use24hFormat", 2);
        clock.writeConfig("showSeconds", false);
        clock.writeConfig("showLocalTimezone", false);

        /* Inter DemiBold instead of the automatic size/weight. */
        clock.writeConfig("autoFontAndSize", false);
        clock.writeConfig("fontFamily", "Inter");
        clock.writeConfig("fontWeight", 63); /* QFont::DemiBold */
        clock.writeConfig("fontSize", 12);   /* points; 16 px at 96 dpi */
    }

    /* The Application Launcher's stock icon is KDE's start-here-kde family
       (the gear, drawn as start-here-kde-symbolic inside a panel). Replace it
       with the Ezhou brand mark shipped in hicolor as ezhou-start.png. */
    var launchers = panel.widgets("org.kde.plasma.kickoff");
    for (var l = 0; l < launchers.length; l++) {
        launchers[l].currentConfigGroup = ["General"];
        launchers[l].writeConfig("icon", "ezhou-start");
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
