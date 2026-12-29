/*
 * Ezhou Linux installer sidebar (r50).
 *
 * Replaces Calamares' stock widget sidebar.  The stock sidebar hard-codes
 * "About" and (with --debug) "Debug" buttons at the bottom; this clean QML
 * version only shows the brand logo and the installation progress steps with
 * a fixed blue/white palette so it can never fall back to a black panel.
 */
import io.calamares.ui 1.0
import io.calamares.core 1.0

import QtQuick 2.3
import QtQuick.Layouts 1.3

Rectangle {
    id: sideBar
    color: "#0F6CBD"
    anchors.fill: parent

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Image {
            Layout.topMargin: 12
            Layout.bottomMargin: 12
            Layout.alignment: Qt.AlignHCenter | Qt.AlignTop
            id: logo
            width: 80
            height: width
            source: "brand-icon.png"
            sourceSize.width: width
            sourceSize.height: height
            fillMode: Image.PreserveAspectFit
        }

        Repeater {
            model: ViewManager
            Rectangle {
                Layout.leftMargin: 6
                Layout.rightMargin: 6
                Layout.fillWidth: true
                height: 35
                radius: 6
                color: index === ViewManager.currentStepIndex ? "#FFFFFF" : "#0F6CBD"

                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: index === ViewManager.currentStepIndex ? "#0F6CBD" : "#E8F1FB"
                    font.pixelSize: 13
                    text: display
                }
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
