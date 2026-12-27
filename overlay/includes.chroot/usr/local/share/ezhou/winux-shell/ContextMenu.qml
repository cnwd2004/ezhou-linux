import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Window {
    id: menu
    width: 300
    height: 420
    flags: Qt.Window | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
    visible: false
    title: qsTr("桌面菜单")
    color: "#ffffff"

    property var actions: [
        {"id": "refresh", "label": "刷新桌面", "children": []},
        {"id": "new-folder", "label": "新建文件夹", "children": []},
        {"id": "terminal", "label": "打开终端", "children": []},
        {"id": "display", "label": "显示设置", "children": []},
        {"id": "desktop-icons", "label": "桌面图标", "children": [
            {"id": "align", "label": "自动对齐图标"},
            {"id": "sort-name", "label": "按名称排序"},
            {"id": "sort-date", "label": "按日期排序"},
            {"id": "sort-type", "label": "按类型排序"},
            {"id": "sort-size", "label": "按大小排序"}
        ]},
        {"id": "settings", "label": "系统设置", "children": []},
        {"id": "about", "label": "关于鄂州品牌网", "children": []}
    ]

    Rectangle {
        anchors.fill: parent
        color: "#ffffff"
        border.color: "#d0d0d0"
        radius: 8

        ListView {
            anchors.fill: parent
            anchors.margins: 8
            model: menu.actions
            delegate: Rectangle {
                width: ListView.view.width
                height: 42
                radius: 5
                color: "#ffffff"

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.label || ""
                    color: "#202020"
                }
                Text {
                    anchors.right: parent.right
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    visible: modelData.children && modelData.children.length > 0
                    text: "›"
                    color: "#555555"
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (modelData.children && modelData.children.length > 0)
                            return
                        shellBridge.contextAction(modelData.id)
                        menu.close()
                    }
                }
            }
        }
    }
}
