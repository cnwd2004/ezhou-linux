/* Ezhou Fluent installer slideshow.
 *
 * The source string is bilingual on purpose: Calamares branding is a proper
 * noun/short marketing surface, and this guarantees both Chinese and English
 * users see a readable message even before a translation catalogue exists.
 */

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
            text: qsTr("欢迎使用鄂州品牌网 Linux。<br/>安装向导将引导您完成分区、用户和系统设置。<br/><br/>Welcome to Ezhou Linux. The installer will guide you through partitioning, users and system settings.")
            color: "#ffffff"
            font.pixelSize: 14
            wrapMode: Text.WordWrap
            width: 640
            horizontalAlignment: Text.Center
        }
    }
}
