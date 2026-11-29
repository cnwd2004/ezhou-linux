/* Ezhou Brand Network installer slideshow */

import QtQuick 2.0;
import calamares.slideshow 1.0;

Presentation
{
    id: presentation

    Timer {
        interval: 20000
        repeat: true
        onTriggered: presentation.goToNextSlide()
    }

    Slide {
        Image {
            id: background1
            source: "slide1.png"
            width: 560; height: 336
            fillMode: Image.PreserveAspectFit
            anchors.centerIn: parent
        }
        Text {
            anchors.horizontalCenter: background1.horizontalCenter
            anchors.top: background1.bottom
            anchors.topMargin: 12
            text: qsTr("欢迎使用鄂州品牌网 Linux。<br/>安装向导将引导您完成分区、用户和系统设置。")
            color: "#ffffff"
            font.pixelSize: 15
            wrapMode: Text.WordWrap
            width: 620
            horizontalAlignment: Text.Center
        }
    }
}
