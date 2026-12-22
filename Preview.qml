// What the Store shows: the horse, a link field and a download in flight,
// with made-up rows. Draws, and does nothing else.
import QtQuick

Item {
    id: preview
    property var theme: null
    width: 360
    height: 220
    readonly property color accent: preview.theme ? preview.theme.accentPrimary : "#7aa2f7"
    readonly property color ink: preview.theme ? preview.theme.textPrimary : "#e6e6e6"
    readonly property color muted: preview.theme ? preview.theme.textMuted : "#9a9a9a"
    readonly property color card: preview.theme ? preview.theme.bgSurface : "#1e1e26"

    Rectangle {
        anchors.fill: parent
        radius: 12
        color: preview.theme ? preview.theme.bgBase : "#14141c"
        clip: true

        Column {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 16
            spacing: 10

            Row {
                spacing: 10
                Rectangle {
                    width: 38; height: 32; radius: 10
                    color: preview.card
                    Text {
                        anchors.centerIn: parent
                        text: "\uEF51"
                        color: preview.accent
                        font.family: "JetBrainsMono Nerd Font"
                        font.pixelSize: 16
                                    }
                }
                Column {
                    spacing: 1
                    Text {
                        text: "Pony YT"
                        color: preview.ink
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                    }
                    Text {
                        text: "Downloading 1 item…"
                        color: preview.muted
                        font.pixelSize: 11
                    }
                }
            }

            Rectangle {
                width: parent.width; height: 30; radius: 8
                color: preview.card
                Text {
                    anchors.left: parent.left; anchors.leftMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    text: "youtube.com/watch?v=…"
                    color: preview.muted
                    font.pixelSize: 11
                }
            }

            Rectangle {
                width: parent.width; height: 44; radius: 10
                color: preview.card
                Column {
                    anchors.fill: parent; anchors.margins: 10
                    spacing: 7
                    Row {
                        spacing: 6
                        Text { text: "󰗃"; color: "#FF0000"; font.pixelSize: 12 }
                        Text { text: "A short ride through the hills"; color: preview.ink; font.pixelSize: 12 }
                    }
                    Rectangle {
                        width: parent.width; height: 6; radius: 3
                        color: preview.theme ? preview.theme.bgBorder : "#333340"
                        Rectangle {
                            width: parent.width * 0.62; height: parent.height; radius: 3
                            color: preview.accent
                        }
                    }
                }
            }

            Row {
                spacing: 6
                Text { text: "󰎆"; color: preview.accent; font.pixelSize: 12 }
                Text { text: "Morning gallop (live).mp3 · 8.2 MB"; color: preview.muted; font.pixelSize: 11 }
                Text { text: "CC / Subs"; color: preview.accent; font.pixelSize: 10; font.weight: Font.DemiBold }
            }
        }
    }
}
