/* The steps at the left (Calamares' own sidebar takes the font's size in
 * points; NEXTSPACE's Qt style gives it in pixels: too small to read) */
import io.calamares.ui 1.0
import io.calamares.core 1.0
import QtQuick 2.3
import QtQuick.Layouts 1.3

Rectangle {
    color: Branding.styleString(Branding.SidebarBackground)
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        Image {
            Layout.topMargin: 12
            Layout.bottomMargin: 12
            Layout.alignment: Qt.AlignHCenter | Qt.AlignTop
            source: "file:/" + Branding.imagePath(Branding.ProductLogo)
            sourceSize.width: 64
            sourceSize.height: 64
        }
        Repeater {
            model: ViewManager
            Rectangle {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                height: 32
                color: index == ViewManager.currentStepIndex
                    ? Branding.styleString(Branding.SidebarBackgroundCurrent)
                    : Branding.styleString(Branding.SidebarBackground)
                Text {
                    anchors.centerIn: parent
                    text: display
                    font.pixelSize: 13
                    color: index == ViewManager.currentStepIndex
                        ? Branding.styleString(Branding.SidebarTextCurrent)
                        : Branding.styleString(Branding.SidebarText)
                }
            }
        }
        Item { Layout.fillHeight: true }
    }
}
