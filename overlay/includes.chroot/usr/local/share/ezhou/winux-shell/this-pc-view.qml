import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window

ApplicationWindow {
    id: root
    width: 1180
    height: 752
    minimumWidth: 800
    minimumHeight: 520
    visible: true
    title: "此电脑"
    color: "#f3f3f3"

    readonly property string fontFamily: "Inter, Noto Sans CJK SC, sans-serif"
    readonly property color ink: "#202020"
    readonly property color quiet: "#5a5a5a"
    readonly property color divider: "#e5e5e5"
    readonly property color pebble: "#f0f0f0"
    readonly property color hovered: "#f5f5f5"
    readonly property color selected: "#e9f2fb"
    readonly property var letters: { "主文件夹": "a", "此电脑 (Ezhou)": "b", "桌面": "b", "文档": "d", "下载": "d", "所有文件夹": "a", "设置": "s" }
    readonly property var sections: [
        {target: "root", label: "主文件夹", icon: "user-home"},
        {target: "home", label: "此电脑 (Ezhou)", icon: "drive-harddisk"},
        {gap: 16},
        {target: "desktop", label: "桌面", icon: "user-desktop"},
        {target: "documents", label: "文档", icon: "folder-documents"},
        {target: "downloads", label: "下载", icon: "folder-download"},
        {target: "media", label: "所有文件夹", icon: "folder"},
        {gap: 16},
        {target: "settings", label: "设置", icon: "preferences-system"}
    ]
    readonly property var tabs: [
        {action: "new-folder", label: "新建文件夹", icon: "folder-new"},
        {action: "cut", label: "剪切", icon: "edit-cut"},
        {action: "copy", label: "复制", icon: "edit-copy"},
        {action: "rename", label: "重命名", icon: "edit-rename"},
        {action: "share", label: "共享", icon: "network-share"},
        {action: "delete", label: "删除", icon: "edit-delete"},
        {action: "sort", label: "排序", icon: "view-sort-ascending"},
        {action: "view", label: "查看", icon: "view-grid"},
        {action: "more", label: "查看更多", icon: "overflow-menu"}
    ]
    property string activeTab: "home"
    property string here: "root"
    property int cardWidth: Math.max(226, width - 256)
    property int cardHeight: 190
    property int cardColumns: Math.max(1, Math.floor((width - 264) / 260))
    property int selectedIndex: -1
    property var selected: null
    property string menuNotice: ""
    property bool atHome: here === "root"
    property bool wide: width >= 720
    property bool ribbonHidden: true
    property string addressValue: ""

    onCardColumnsChanged: arrange()
    onWidthChanged: arrange()
    onHeightChanged: arrange()
    function arrange() {
        let n = atHome ? cardColumns : 1
        grid.columns = n
        cardWidth = Math.max(150, Math.floor((viewport.width - 10 - 19 * (n + 1)) / n))
    }
    function follow(page) {
        if (page === "root" || page === "home" || page === "desktop" || page === "documents"
            || page === "downloads" || page === "media") here = page
    }
    function activate(target) {
        if (target) thisPcBridge.activate(target)
    }
    function selectRow(index) {
        if (index < 0 || index >= rows.count) {
            selectedIndex = -1
            selected = null
            return
        }
        selectedIndex = index
        selected = rows.itemAt(index)
        thisPcBridge.select(index)
    }
    function selectLetter(letter) {
        var index = -1
        for (var i = 0; i < thisPcBridge.listing.items.length; i++) {
            var row = thisPcBridge.listing.items[i]
            if (!row.separator && !row.empty && letters[row.label] === letter) {
                index = i
                break
            }
        }
        if (index >= 0) {
            root.selectRow(index)
            navList.positionViewAtIndex(index, ListView.Contain)
        }
    }
    function showAction(action) {
        switch (action) {
        case "new-folder":
            thisPcBridge.activate(["ezhou-desktop-new-folder"])
            break
        case "copy":
            if (selected) thisPcBridge.copyText(selected.label)
            menuNotice = selected ? "已复制名称" : "先选择一个项目"
            break
        case "cut":
        case "rename":
        case "share":
        case "delete":
            menuNotice = "请到文件资源管理器中执行此操作"
            break
        default:
            moreMenu.open()
        }
    }


    Shortcut { sequences: ["Alt+Left", "Backspace"]; enabled: !searchField.activeFocus; onActivated: thisPcBridge.back() }
    Shortcut { sequences: ["Alt+Right"]; onActivated: thisPcBridge.forward() }
    Shortcut { sequences: ["Alt+Up"]; enabled: !searchField.activeFocus; onActivated: thisPcBridge.up() }
    Shortcut { sequences: ["F5"]; onActivated: thisPcBridge.refresh() }
    Shortcut { sequences: ["Ctrl+F", "Ctrl+E"]; onActivated: searchField.forceActiveFocus() }
    Shortcut { sequences: ["Ctrl+L"]; onActivated: addressField.forceActiveFocus() }
    Shortcut { sequences: ["Escape"]; onActivated: { searchField.focus = false; addressField.focus = false } }
    Shortcut { sequences: ["Ctrl+Shift+N"]; onActivated: root.showAction("new-folder") }
    Shortcut { sequences: ["Alt+D"]; onActivated: addressField.forceActiveFocus() }
    Shortcut { sequences: ["Home", "End", "PageUp", "PageDown"]; enabled: !searchField.activeFocus && !addressField.activeFocus && !root.atHome; onActivated: {
        let count = thisPcBridge.listing.items.length
        let next = root.selectedIndex < 0 ? 0 : (sequence === "Home" ? 0 : sequence === "End" ? count - 1 :
            sequence === "PageUp" ? Math.max(0, root.selectedIndex - 6) : Math.min(count - 1, root.selectedIndex + 6))
        root.selectRow(next); navList.positionViewAtIndex(next, ListView.Contain); focusScope.forceActiveFocus()
    } }
    Shortcut { sequences: ["A", "B", "D", "S"]; enabled: !searchField.activeFocus && !addressField.activeFocus; onActivated: { root.selectLetter(sequence.toLowerCase()); focusScope.forceActiveFocus() } }

    Connections {
        target: thisPcBridge
        function onListingChanged() {
            root.follow(thisPcBridge.listing.page)
            root.selectedIndex = -1
            root.selected = null
            menuNotice = ""
            focusScope.forceActiveFocus()
        }
    }

    Item {
        id: focusScope
        anchors.fill: parent
        focus: true

        Rectangle {
            id: frame
            anchors.fill: parent
            color: "#f3f3f3"
            radius: 8
            border.width: 1
            border.color: "#d9d9d9"
            clip: true

            Column {
                id: tabBar
                x: 0
                y: 0
                width: parent.width
                height: 43

                Rectangle { width: parent.width; height: 1; color: "#ebecee" }
                Rectangle {
                    width: parent.width
                    height: 41
                    color: "#f3f3f3"
                    Row {
                        x: 12
                        height: 41
                        spacing: 3
                        Repeater {
                            model: ["首页", "共享", "查看"]
                            delegate: Rectangle {
                                width: 70
                                height: 30
                                y: 6
                                radius: 5
                                color: activeTab === modelData ? "#ffffff" : (tabMouse.hovered ? "#eaeaea" : "transparent")
                                border.width: activeTab === modelData ? 1 : 0
                                border.color: "#e2e2e2"
                                Text {
                                    anchors.centerIn: parent
                                    text: modelData
                                    color: root.ink
                                    font.family: root.fontFamily
                                    font.pixelSize: 13
                                    font.weight: activeTab === modelData ? Font.DemiBold : Font.Normal
                                }
                                MouseArea {
                                    id: tabMouse
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: { root.activeTab = modelData; root.ribbonHidden = !root.ribbonHidden }
                                }
                            }
                        }
                    }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.rightMargin: 16
                        anchors.verticalCenter: parent.verticalCenter
                        width: 58; height: 23; radius: 6
                        color: closeMouse.pressed ? "#dedede" : closeMouse.hovered ? "#ececec" : "transparent"
                        Canvas {
                            anchors.centerIn: parent
                            width: 12; height: 12
                            onPaint: { var c = getContext("2d"); c.reset(); c.strokeStyle = "#303030"; c.lineWidth = 1; c.beginPath(); c.moveTo(1, 1); c.lineTo(11, 11); c.moveTo(11, 1); c.lineTo(1, 11); c.stroke() }
                        }
                        MouseArea { id: closeMouse; anchors.fill: parent; cursorShape: Qt.PointingHandCursor; hoverEnabled: true; onClicked: root.close() }
                    }
                }
                Rectangle { width: parent.width; height: 1; color: "#dfdfdf" }
            }

            // Start with compact tabs; clicking a tab reveals its ribbon.
            Rectangle {
                id: ribbon
                visible: !root.ribbonHidden
                x: 1
                y: tabBar.y + tabBar.height
                width: parent.width - 2
                height: 76
                color: "#fbfbfb"
                Rectangle { width: parent.width; height: 1; anchors.bottom: parent.bottom; color: root.divider }
                Row {
                    x: 15
                    y: 8
                    height: 58
                    spacing: 3
                    Repeater {
                        model: root.tabs
                        delegate: Rectangle {
                            width: modelData.action === "more" ? 35 : modelData.label.length > 5 ? 91 : 62
                            height: 56
                            radius: 5
                            color: actionMouse.pressed ? "#e2e2e2" : actionMouse.hovered ? "#efefef" : "transparent"
                            enabled: root.activeTab !== "查看" || ["view", "sort"].indexOf(modelData.action) >= 0
                            opacity: enabled ? 1 : 0.34
                            ToolTip.visible: actionMouse.containsMouse
                            ToolTip.text: modelData.label
                            ToolTip.delay: 550
                            Canvas {
                                anchors.horizontalCenter: parent.horizontalCenter
                                y: 8
                                width: 24; height: 23
                                visible: modelData.label.length > 5 || modelData.action === "more"
                                onPaint: root.paintGlyph(getContext("2d"), width, height, modelData.icon, root.ink)
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottom: parent.bottom
                                anchors.bottomMargin: 6
                                text: modelData.label
                                color: root.ink
                                font.family: root.fontFamily
                                font.pixelSize: 11
                            }
                            MouseArea { id: actionMouse; anchors.fill: parent; hoverEnabled: true; enabled: parent.enabled; cursorShape: Qt.PointingHandCursor; onClicked: root.showAction(modelData.action) }
                        }
                    }
                }
            }

            ColumnLayout {
                id: addressArea
                x: 1
                y: tabBar.y + tabBar.height + (ribbon.visible ? ribbon.height : 0)
                width: parent.width - 2
                spacing: 0

                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 49
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 5
                        ToolButton {
                            Layout.preferredWidth: 33
                            Layout.preferredHeight: 32
                            enabled: thisPcBridge.history.length > 0
                            opacity: enabled ? 1 : 0.34
                            hoverEnabled: true
                            background: Rectangle { radius: 5; color: parent.pressed ? "#e0e0e0" : parent.hovered ? "#e8e8e8" : "transparent" }
                            contentItem: Canvas { implicitWidth: 19; implicitHeight: 19; onPaint: root.paintArrow(getContext("2d"), false) }
                            ToolTip.visible: hovered
                            ToolTip.text: "后退 (Alt+左箭头)"
                            onClicked: thisPcBridge.back()
                        }
                        ToolButton {
                            Layout.preferredWidth: 33
                            Layout.preferredHeight: 32
                            enabled: thisPcBridge.future.length > 0
                            opacity: enabled ? 1 : 0.34
                            hoverEnabled: true
                            background: Rectangle { radius: 5; color: parent.pressed ? "#e0e0e0" : parent.hovered ? "#e8e8e8" : "transparent" }
                            contentItem: Canvas { implicitWidth: 19; implicitHeight: 19; onPaint: root.paintArrow(getContext("2d"), true) }
                            ToolTip.visible: hovered
                            ToolTip.text: "前进 (Alt+右箭头)"
                            onClicked: thisPcBridge.forward()
                        }
                        ToolButton {
                            Layout.preferredWidth: 33
                            Layout.preferredHeight: 32
                            enabled: !root.atHome
                            opacity: enabled ? 1 : 0.34
                            hoverEnabled: true
                            background: Rectangle { radius: 5; color: parent.pressed ? "#e0e0e0" : parent.hovered ? "#e8e8e8" : "transparent" }
                            contentItem: Canvas { implicitWidth: 19; implicitHeight: 19; onPaint: root.paintArrow(getContext("2d"), false, true) }
                            ToolTip.visible: hovered
                            ToolTip.text: "上一级 (Alt+上箭头)"
                            onClicked: thisPcBridge.up()
                        }
                        ToolButton {
                            Layout.preferredWidth: 33
                            Layout.preferredHeight: 32
                            hoverEnabled: true
                            background: Rectangle { radius: 5; color: parent.pressed ? "#e0e0e0" : parent.hovered ? "#e8e8e8" : "transparent" }
                            contentItem: Canvas { implicitWidth: 19; implicitHeight: 19; onPaint: root.paintGlyph(getContext("2d"), width, height, "view-refresh", root.ink) }
                            ToolTip.visible: hovered
                            ToolTip.text: "刷新 (F5)"
                            onClicked: thisPcBridge.refresh()
                        }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            Layout.minimumWidth: 180
                            radius: 5
                            color: addressField.activeFocus ? "#ffffff" : "#fafafa"
                            border.width: 1
                            border.color: addressField.activeFocus ? "#5290cf" : "#d9d9d9"
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 9
                                anchors.rightMargin: 7
                                spacing: 2
                                Canvas {
                                    Layout.preferredWidth: 17; Layout.preferredHeight: 17
                                    onPaint: root.paintGlyph(getContext("2d"), 17, 17, "folder", "#e6a341")
                                }
                                TextField {
                                    id: addressField
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    padding: 0
                                    leftPadding: 6
                                    color: root.ink
                                    font.family: root.fontFamily
                                    font.pixelSize: 13
                                    placeholderText: "输入文件夹路径"
                                    placeholderTextColor: root.quiet
                                    selectByMouse: true
                                    text: root.addressValue
                                    background: Item {}
                                    onActiveFocusChanged: if (!activeFocus && text !== (thisPcBridge.listing.query || "")) thisPcBridge.search(text)
                                    onAccepted: thisPcBridge.search(text)
                                }
                                Canvas {
                                    Layout.preferredWidth: 13; Layout.preferredHeight: 30
                                    onPaint: { var c = getContext("2d"); c.reset(); c.strokeStyle = "#606060"; c.lineWidth = 1.1; c.beginPath(); c.moveTo(3, 12); c.lineTo(6.5, 15.5); c.lineTo(10, 12); c.stroke() }
                                }
                                MouseArea {

                                }
                            }
                            MouseArea {
                                anchors.fill: parent
                                z: -1
                                onClicked: addressField.forceActiveFocus()
                            }
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            Layout.minimumWidth: 120
                            radius: 5
                            color: searchField.activeFocus ? "#ffffff" : "#fafafa"
                            border.width: 1
                            border.color: searchField.activeFocus ? "#5290cf" : "#d9d9d9"
                            ReaderGlyph { anchors.left: parent.left; anchors.leftMargin: 9; anchors.verticalCenter: parent.verticalCenter; art: "search"; width: 16; height: 16 }
                            TextField {
                                id: searchField
                                anchors.fill: parent
                                leftPadding: 31
                                rightPadding: 8
                                padding: 0
                                color: root.ink
                                font.family: root.fontFamily
                                font.pixelSize: 13
                                placeholderText: "搜索"
                                placeholderTextColor: root.quiet
                                selectByMouse: true
                                background: Item {}
                                onAccepted: if (text.trim()) thisPcBridge.search(text.trim())

                            }
                        }
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 1
                    color: root.divider
                }
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: visible ? 42 : 0
                    visible: !root.atHome && thisPcBridge.listing.page !== "search" && thisPcBridge.listing.page !== "home"
                    RowLayout {
                        anchors.fill: parent
                                        anchors.leftMargin: 12; anchors.rightMargin: 12
                        spacing: 2
                        Repeater {
                            model: thisPcBridge.listing.path
                            delegate: Control {
                                Layout.preferredHeight: 27
                                Layout.minimumWidth: 30
                                implicitWidth: crumbText.implicitWidth + 18
                                enabled: modelData.target !== null
                                background: Rectangle { radius: 4; color: parent.hovered ? "#e7e7e7" : "transparent" }
                                contentItem: Text {
                                    id: crumbText
                                    text: modelData.label
                                    color: root.ink
                                    font.family: root.fontFamily
                                    font.pixelSize: 13
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                                ToolTip.visible: hovered
                                ToolTip.text: modelData.label
                                onClicked: root.activate([modelData.target.startsWith("path:") ?
                                    "path" : "scope", modelData.target.replace(/^(path|scope):/, "")])
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.divider }
                }
            }

            // Windows 11 navigation pane: roomy items, visual grouping and no terminal.
            Rectangle {
                id: sideBar
                visible: width > 0
                x: 0
                y: addressArea.y + addressArea.height
                width: root.atHome ? (frame.height > 550 ? 216 : 56) : (frame.height > 550 ? 182 : 0)
                height: frame.height - y
                color: "#f3f3f3"
                clip: true
                ListView {
                    id: navList
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.topMargin: 8
                    anchors.bottomMargin: 5
                    anchors.leftMargin: width > 80 ? 5 : 3
                    anchors.rightMargin: width > 80 ? 5 : 3
                    spacing: 1
                    model: root.sections
                    delegate: Item {
                        id: navRow
                        readonly property bool active: modelData.target && root.here === modelData.target
                        width: navList.width
                        height: modelData.gap || 36
                        Rectangle {
                            visible: !!modelData.gap
                            anchors.verticalCenter: parent.verticalCenter
                            x: 12
                            width: parent.width - 24
                            height: 1
                            color: "#dedede"
                        }
                        Rectangle {
                            visible: !modelData.gap
                            width: parent.width
                            height: 34
                            y: 1
                            radius: 5
                            color: navRow.active ? "#e2e2e2" : navMouse.pressed ? "#e7e7e7" : navMouse.hovered ? "#eaeaea" : "transparent"
                            ReaderGlyph {
                                x: sideBar.width > 80 ? 9 : (navRow.width - width) / 2
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !!modelData.icon
                                width: 21; height: 21
                                art: modelData.icon || ""
                                tint: root.ink
                            }
                            Text {
                                x: 39
                                anchors.verticalCenter: parent.verticalCenter
                                visible: sideBar.width > 80
                                width: parent.width - 45
                                elide: Text.ElideRight
                                text: modelData.label || ""
                                color: navRow.active ? "#131313" : root.ink
                                font.family: root.fontFamily
                                font.pixelSize: 13
                                font.weight: navRow.active ? Font.DemiBold : Font.Normal
                            }
                        }
                        MouseArea {
                            id: navMouse
                            visible: !!modelData.target
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            ToolTip.visible: hovered && sideBar.width <= 80
                            ToolTip.text: modelData.label || ""
                            onClicked: modelData.target === "settings" ?
                                thisPcBridge.activate(["ezhou-settings"]) : thisPcBridge.go(modelData.target)
                        }
                    }
                }
                Rectangle { anchors.right: parent.right; width: 1; height: parent.height; color: "#e3e3e3"; visible: sideBar.width > 80 }
            }

            Rectangle {
                id: contentPane
                x: sideBar.x + sideBar.width + 1
                y: addressArea.y + addressArea.height
                width: frame.width - x - 1
                height: frame.height - y
                color: "#ffffff"
                clip: true

                Flickable {
                    id: viewport
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    contentWidth: width
                    contentHeight: content.height + 30
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true
                    ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
                    onHeightChanged: {
                        let n = 1
                        if (root.atHome) {
                            n = root.cardColumns
                        }
                        grid.columns = n
                        root.cardWidth = Math.floor((viewport.width - 10 - 19 * (n + 1)) / n)
                    }
                    onWidthChanged: {
                        let n = 1
                        if (root.atHome) n = root.cardColumns
                        grid.columns = n
                        root.cardWidth = Math.floor((viewport.width - 10 - 19 * (n + 1)) / n)
                    }
                    contentItem: Item {
                        width: viewport.width
                        height: viewport.contentHeight

                        Column {
                            id: content
                            x: 11
                            y: 9
                            width: viewport.width - 22
                            spacing: 7

                            Item {
                                width: parent.width
                                height: visible ? 37 : 0
                                visible: root.atHome
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 7
                                    Text {
                                        text: "快速访问"
                                        color: root.ink
                                        font.family: root.fontFamily
                                        font.pixelSize: 14
                                        font.weight: Font.DemiBold
                                    }
                                    Item { Layout.fillWidth: true }
                                    Text {
                                        text: "Collections"
                                        color: "#235687"
                                        font.family: root.fontFamily
                                        font.pixelSize: 13
                                    }
                                    Text { text: "  ›    "; color: root.quiet; font.family: root.fontFamily; font.pixelSize: 15 }
                                }
                            }

                            Grid {
                                id: grid
                                width: parent.width
                                columns: 2
                                columnSpacing: 19
                                rowSpacing: 9
                                Repeater {
                                    model: thisPcBridge.listing.items
                                    delegate: Item {
                                        id: cardSlot
                                        readonly property bool isCard: root.atHome
                                        readonly property bool isRow: !isCard
                                        readonly property bool isVisited: modelData.icon === "user-desktop" && root.atHome
                                        width: isCard ? root.cardWidth : grid.width
                                        height: isCard ? 77 : 43
                                        // Group the folders and storage drives as two real rows in the list.
                                        visible: true
                                        Text {
                                            id: separatorHeading
                                            x: 8; y: -20
                                            visible: isRow && modelData.separator
                                            text: modelData.icon === "folder" ? "文件夹" : "设备和驱动器"
                                            color: root.ink
                                            font.family: root.fontFamily
                                            font.pixelSize: 13
                                            font.weight: Font.DemiBold
                                        }
                                        Rectangle {
                                            id: tile
                                            visible: !modelData.separator
                                            width: isCard ? 164 : (modelData.icon === "go-up" ? 46 : grid.width)
                                            height: isCard ? 70 : 41
                                            radius: 5
                                            color: root.selectedIndex === index ? root.selected :
                                                rowMouse.pressed ? "#ebebeb" : rowMouse.hovered ? "#f3f3f3" : "transparent"
                                            border.width: root.selectedIndex === index ? 1 : 0
                                            border.color: "#cee0ef"
                                            ReaderGlyph {
                                                id: iconSlot
                                                x: isCard ? 9 : (modelData.icon === "go-up" ? 11 : (modelData.indent || 0) + 11)
                                                y: isCard ? 4 : (modelData.icon === "go-up" ? 11 : 5)
                                                width: isCard ? 55 : 30
                                                height: width
                                                art: modelData.icon || ""
                                                tint: modelData.icon === "go-up" ? root.ink : ""
                                            }
                                            Text {
                                                id: nameLabel
                                                visible: isCard && !modelData.empty
                                                x: 74
                                                width: tile.width - 79
                                                height: 62
                                                text: modelData.label
                                                wrapMode: Text.NoWrap
                                                elide: Text.ElideRight
                                                maximumLineCount: 2
                                                verticalAlignment: Text.AlignVCenter
                                                color: "#171717"
                                                font.family: root.fontFamily
                                                font.pixelSize: 13
                                                font.weight: Font.Normal
                                            }
                                        }
                                        RowLayout {
                                            anchors.fill: parent
                                            visible: isRow && !modelData.separator && modelData.icon !== "go-up"
                                            anchors.leftMargin: 11 + (modelData.indent || 0)
                                            anchors.rightMargin: 10
                                            spacing: 15
                                            Text {
                                                Layout.fillWidth: true
                                                text: modelData.label
                                                color: modelData.available ? root.ink : "#686868"
                                                font.family: root.fontFamily
                                                font.pixelSize: 13
                                                elide: Text.ElideRight
                                            }
                                            Text { visible: !!modelData.count; text: modelData.count || ""; color: "#666666"; font.family: root.fontFamily; font.pixelSize: 12 }
                                            Text { visible: modelData.icon === "folder" || modelData.empty; text: "›"; color: root.quiet; font.family: root.fontFamily; font.pixelSize: 18 }
                                        }
                                        MouseArea {
                                            id: rowMouse
                                            visible: !modelData.separator
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onPressed: root.selectRow(index)
                                            onDoubleClicked: root.activate(modelData.target)
                                            onClicked: {
                                                root.selectRow(index)
                                                root.activate(modelData.target)
                                            }
                                        }
                                    }
                                }
                            }

                            Item {
                                width: parent.width
                                height: visible ? 320 : 0
                                visible: root.atHome && !thisPcBridge.listing.query
                                Rectangle {
                                    x: 4; y: 18
                                    width: parent.width - 8; height: 43; radius: 6
                                    color: "#f6f7f8"
                                    ReaderGlyph { x: 12; y: 11; width: 19; height: 19; art: "drive-harddisk" }
                                    Text { x: 43; anchors.verticalCenter: parent.verticalCenter; text: "本地文件夹与存储设备"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 13 }
                                }
                            }
                        }

                        Item {
                            x: 20; y: 9
                            width: viewport.width - 40
                            height: 37
                            visible: !root.atHome
                            RowLayout {
                                anchors.fill: parent
                                spacing: 8
                                Canvas {
                                    visible: thisPcBridge.listing.query !== ""
                                    width: 17; height: 17
                                    onPaint: root.paintGlyph(getContext("2d"), 17, 17, "system-search", root.ink)
                                }
                                Text {
                                    text: thisPcBridge.listing.query ? "「" + thisPcBridge.listing.query + "」的搜索结果" : thisPcBridge.listing.title
                                    color: root.ink; font.family: root.fontFamily; font.pixelSize: 14; font.weight: Font.DemiBold
                                }
                                Text { text: !thisPcBridge.listing.query && thisPcBridge.listing.found > 0 ? "·  " + thisPcBridge.listing.found + " 个项目" : ""; color: root.quiet; font.family: root.fontFamily; font.pixelSize: 12 }
                                Item { Layout.fillWidth: true }
                                Text { text: "在文件夹中搜索，或双击结果打开"; color: root.quiet; font.family: root.fontFamily; font.pixelSize: 12 }
                            }
                        }
                        Item { height: !root.atHome ? 39 : 0; width: 1 }
                    }
                }
            }

            Rectangle {
                id: statusBar
                x: 0
                y: frame.height - height
                width: frame.width
                height: 31
                color: "#f6f6f6"
                Rectangle { anchors.top: parent.top; width: parent.width; height: 1; color: root.divider }
                Rectangle { x: 15; y: 10; width: 11; height: 11; radius: 2; color: "#e3e5e7"; border.color: "#c8cdd1"; border.width: 1 }
                Text {
                    x: 34; anchors.verticalCenter: parent.verticalCenter
                    text: thisPcBridge.listing.found + " 个项目"
                    color: root.quiet; font.family: root.fontFamily; font.pixelSize: 12
                }
                Row {
                    anchors.right: parent.right; anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 7
                    Rectangle { visible: selected; width: 12; height: 12; radius: 2; border.color: "#5590c5"; border.width: 1; color: "transparent" }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 220; visible: !!selected
                        text: selected ? selected.label : ""
                        color: root.quiet; font.family: root.fontFamily; font.pixelSize: 12; elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                visible: text !== ""
                onVisibleChanged: if (visible) dismiss.restart()
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: statusBar.top
                anchors.bottomMargin: 14
                width: notice.implicitWidth + 35
                height: 35
                radius: 7
                color: "#333333"
                Text {
                    id: notice
                    anchors.centerIn: parent
                    text: root.menuNotice
                    color: "#ffffff"; font.family: root.fontFamily; font.pixelSize: 12
                }
                Timer { id: dismiss; interval: 6000; onTriggered: root.menuNotice = "" }
            }
        }
    }

    Menu {
        id: sortMenu
        background: Rectangle { color: "#ffffff"; border.color: "#d6d6d6"; radius: 7 }
        MenuItem { text: "名称  ↑"; onTriggered: menuNotice = "当前已按名称排序" }
        MenuItem { text: "类型"; onTriggered: menuNotice = "当前已按类型分组" }
    }
    Menu {
        id: viewMenu
        background: Rectangle { color: "#ffffff"; border.color: "#d6d6d6"; radius: 7 }
        MenuItem { text: "✓    图标与详细信息"; enabled: false }
        MenuItem { text: "      详细信息"; enabled: false }
    }
    function paintArrow(c, forward, upward) {
        c.reset()
        c.strokeStyle = ink
        c.lineWidth = 1.15
        c.lineCap = "round"
        c.lineJoin = "round"
        if (upward) {
            c.beginPath(); c.moveTo(9.5, 16); c.lineTo(9.5, 4); c.moveTo(4.8, 8.7); c.lineTo(9.5, 4); c.lineTo(14.2, 8.7); c.stroke()
        } else {
            c.beginPath()
            c.moveTo(16, forward ? 15 : 4)
            c.lineTo(forward ? 6 : 16, forward ? 15 : 4)
            c.moveTo(forward ? 10 : 12, forward ? 11 : 8)
            c.lineTo(forward ? 6 : 16, forward ? 15 : 4)
            c.lineTo(forward ? 10 : 12, forward ? 19 : 0)
            c.stroke()
        }
    }
    function paintGlyph(c, w, h, art, color) {
        c.reset()
        c.strokeStyle = color
        c.lineWidth = 1.25
        c.lineJoin = "round"
        c.lineCap = "round"
        c.scale(w / 24, h / 24)
        if (art === "user-home") {
            let roof = 18.5 / 24
            c.beginPath()
            c.moveTo(2, 11)
            c.lineTo(12, 3)
            c.lineTo(22, 11)
            c.lineTo(22, 20)
            c.lineTo(15.4, 20)
            c.lineTo(15.4, 12)
            c.lineTo(8.6, 12)
            c.lineTo(8.6, 20)
            c.lineTo(2, 20)
            c.closePath()
            c.fillStyle = "#e5a340"
            c.fill()
            c.strokeStyle = "#b67622"
            c.stroke()
        } else if (art === "folder" || art === "folder-pictures" || art === "folder-documents"
                   || art === "folder-download" || art === "folder-music" || art === "folder-video"
                   || art === "user-desktop") {
            c.beginPath()
            c.moveTo(2, 7)
            c.quadraticCurveTo(2, 5, 4, 5)
            c.lineTo(9.1, 5)
            c.lineTo(11.2, 7.2)
            c.lineTo(20, 7.2)
            c.quadraticCurveTo(22, 7.2, 22, 9.2)
            c.lineTo(22, 19)
            c.quadraticCurveTo(22, 21, 20, 21)
            c.lineTo(4, 21)
            c.quadraticCurveTo(2, 21, 2, 19)
            c.closePath()
            c.fillStyle = "#f2b653"
            c.fill()
            c.strokeStyle = "#c08526"
            c.stroke()
        } else if (art === "drive-harddisk") {
            c.strokeRect(2, 7, 20, 10)
            c.beginPath()
            c.moveTo(2, 14)
            c.lineTo(22, 14)
            c.moveTo(16.8, 17.3)
            c.lineTo(19.2, 17.3)
            c.moveTo(5, 10)
            c.lineTo(9, 10)
            c.strokeStyle = "#3879b4"
            c.stroke()
        } else if (art === "preferences-system") {
            c.strokeRect(3, 3, 18, 18)
            c.beginPath()
            c.moveTo(12, 8); c.lineTo(12, 16); c.moveTo(8, 12); c.lineTo(16, 12); c.stroke()
        } else if (art === "system-search") {
            c.beginPath()
            c.arc(10, 10, 6.4, 0, Math.PI * 2)
            c.moveTo(15, 15)
            c.lineTo(21, 21)
            c.strokeStyle = "#4b4b4b"
            c.stroke()
        } else if (art === "folder-new") {
            c.strokeRect(3, 5, 18, 15)
            c.beginPath()
            c.moveTo(12, 8); c.lineTo(12, 16); c.moveTo(8, 12); c.lineTo(16, 12); c.strokeStyle = "#2379bd"; c.stroke()
        } else if (art === "edit-cut") {
            c.beginPath()
            c.arc(7, 18, 3, 0, Math.PI * 2)
            c.moveTo(10, 18); c.arc(10, 18, 3, 0, Math.PI * 2)
            c.moveTo(9, 15); c.lineTo(19, 3); c.moveTo(10, 15); c.lineTo(17, 6); c.stroke()
        } else if (art === "edit-copy") {
            c.strokeRect(8, 3, 12, 14)
            c.beginPath(); c.moveTo(8, 7); c.lineTo(4, 7); c.lineTo(4, 20); c.lineTo(15, 20); c.lineTo(15, 17); c.stroke()
        } else if (art === "edit-rename") {
            c.beginPath(); c.moveTo(4, 19); c.lineTo(6, 14); c.lineTo(16, 4); c.lineTo(20, 8); c.lineTo(10, 18); c.closePath(); c.stroke()
        } else if (art === "network-share") {
            c.beginPath(); c.arc(18, 5, 2.5, 0, Math.PI * 2); c.moveTo(14, 8); c.lineTo(5, 17); c.moveTo(5, 7); c.lineTo(15, 16); c.stroke()
        } else if (art === "edit-delete") {
            c.beginPath(); c.moveTo(5, 7); c.lineTo(19, 7); c.moveTo(9, 7); c.lineTo(10, 4); c.lineTo(14, 4); c.lineTo(15, 7); c.moveTo(7, 7); c.lineTo(8, 20); c.lineTo(16, 20); c.lineTo(17, 7); c.stroke()
        } else if (art === "view-sort-ascending") {
            c.beginPath(); c.moveTo(6, 4); c.lineTo(6, 20); c.moveTo(2, 16); c.lineTo(6, 20); c.lineTo(10, 16); c.moveTo(12, 6); c.lineTo(21, 6); c.moveTo(12, 12); c.lineTo(19, 12); c.moveTo(12, 18); c.lineTo(16, 18); c.stroke()
        } else if (art === "view-refresh") {
            c.beginPath(); c.arc(12, 12, 7, 0, Math.PI * 2); c.moveTo(12, 5); c.lineTo(16, 5); c.moveTo(12, 19); c.lineTo(8, 19); c.stroke()
        } else if (art === "view-grid") {
            c.strokeRect(4, 4, 6, 6); c.strokeRect(14, 4, 6, 6); c.strokeRect(4, 14, 6, 6); c.strokeRect(14, 14, 6, 6)
        } else if (art === "overflow-menu") {
            c.fillStyle = color; c.beginPath(); c.arc(5, 12, 1.3, 0, 7); c.arc(12, 12, 1.3, 0, 7); c.arc(19, 12, 1.3, 0, 7); c.fill()
        } else {
            c.strokeRect(4, 3, 16, 18)
            c.beginPath(); c.moveTo(8, 8); c.lineTo(16, 8); c.moveTo(8, 12); c.lineTo(16, 12); c.moveTo(8, 16); c.lineTo(13, 16); c.stroke()
        }
    }
}

component ReaderGlyph: Canvas {
    property string art: ""
    property string tint: ""
    onPaint: root.paintGlyph(getContext("2d"), width, height, art, tint || root.ink)
    onArtChanged: requestPaint()
    onTintChanged: requestPaint()
}
