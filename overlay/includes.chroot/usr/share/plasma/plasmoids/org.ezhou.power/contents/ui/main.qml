/*
    Ezhou Linux power entry for the right end of the taskbar.

    One click opens Plasma's standard logout prompt (KDE's session manager
    dialog), which offers restart, shutdown, logout and cancel.  This is the
    same SessionManagement API used by the stock org.kde.plasma.lock_logout
    applet, so it works on both the Live ISO and installed systems, and it
    respects Plasma's normal confirmation/session handling.
*/
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.private.sessions
import org.kde.kirigami as Kirigami

PlasmoidItem {
    id: root

    preferredRepresentation: fullRepresentation

    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.minimumHeight: Kirigami.Units.iconSizes.smallMedium
        Layout.preferredWidth: Layout.minimumWidth
        Layout.preferredHeight: Layout.minimumHeight

        SessionManagement {
            id: session
        }

        PlasmaCore.ToolTipArea {
            anchors.fill: parent
            mainText: i18n("电源")
            subText: i18n("关机、重启、注销或锁定会话")

            TapHandler {
                onTapped: session.requestLogoutPrompt()
            }

            Kirigami.Icon {
                anchors.fill: parent
                source: "system-shutdown"
                active: parent.containsMouse
            }
        }
    }
}
