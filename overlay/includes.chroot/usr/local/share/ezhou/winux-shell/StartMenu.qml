import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

ApplicationWindow {
    id: shell
    width: 420
    height: 560
    visible: true
    title: qsTr("鄂州 Winux")
    color: "#f5f5f5"

    property var apps: []
    property var windows: []
    property string query: ""
    property bool menuOpen: false

    Connections {
        target: shellBridge
        function onCatalogChanged(items) {
            shell.apps = items
        }
    }

    Rectangle {
        anchors.fill: parent
        color: "#f5f5f5"

        Rectangle {
            id: startPanel
            visible: shell.menuOpen
            anchors.left: parent.left
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 48
            width: parent.width - 16
            height: parent.height - 58
            radius: 10
            color: "#ffffff"
            border.color: "#d0d0d0"

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 14
                spacing: 8

                TextField {
                    Layout.fillWidth: true
                    placeholderText: qsTr("搜索应用")
                    onTextChanged: {
                        shell.query = text
                        shellBridge.search(text)
                    }
                }

                Text {
                    text: qsTr("所有应用")
                    font.bold: true
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    model: shell.apps
                    delegate: Rectangle {
                        width: ListView.view.width
                        height: 44
                        radius: 6
                        color: "#ffffff"
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            x: 12
                            text: modelData.label || modelData.id || ""
                            color: "#202020"
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: {
                                var resource = modelData.resource || modelData.id || ""
                                if (mouse.button === Qt.RightButton) {
                                    if (modelData.pinned)
                                        shellBridge.unpin(resource)
                                    else
                                        shellBridge.pin(resource)
                                } else if (mouse.button === Qt.LeftButton) {
                                    shellBridge.launch(resource)
                                    shell.menuOpen = false
                                }
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            id: taskbar
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 48
            color: "#e8e8e8"

            Button {
                id: startButton
                anchors.left: parent.left
                anchors.leftMargin: 6
                anchors.verticalCenter: parent.verticalCenter
                text: qsTr("开始")
                onClicked: shell.menuOpen = !shell.menuOpen
            }
            Row {
                id: runningTasks
                anchors.left: startButton.right
                anchors.leftMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Repeater {
                    model: shell.windows
                    delegate: Button {
                        text: modelData.title || qsTr("窗口")
                        onClicked: shellBridge.activateWindow(modelData.id)
                    }
                }
            }
            Text {
                anchors.right: parent.right
                anchors.rightMargin: 12
                anchors.verticalCenter: parent.verticalCenter
                text: Qt.formatTime(new Date(), "HH:mm")
                color: "#202020"
                font.pixelSize: 14
            }
        }
    }
}
