// Pony YT on the bar: the horse head. Left click opens the panel under it,
// right click grabs the link in the selection or clipboard, middle click
// opens the download folder. While a download runs the horse gives way to
// a spinning marker in the theme's accent.
import QtQuick

Rectangle {
    id: widget
    required property var bar
    property color ink: "transparent"
    readonly property var svc: PonyYtHost.svc
    readonly property bool wanted: !!svc
    readonly property bool active: svc ? svc.hasActive : false

    objectName: "aequalyn-pony-yt"
    Accessible.role: Accessible.Button
    Accessible.name: "Pony YT: " + (widget.active
        ? ("downloading " + (widget.svc ? widget.svc.activeCount : 0) + " item(s)")
        : "open the downloader")

    width: bar.vertical ? bar.chipAcross : 32
    height: bar.vertical ? 32 : 24
    radius: 8
    color: area.containsMouse ? bar.theme.bgSelected : bar.chipColor

    Text {
        id: horse
        visible: !widget.active
        anchors.centerIn: parent
        text: "\uEF51"
        color: widget.bar.inked(widget.ink, widget.bar.theme.textPrimary)
        font.family: widget.bar.iconFont
        font.pixelSize: 15
    }
    Text {
        id: spinner
        visible: widget.active
        anchors.centerIn: parent
        text: "󰝲"
        color: widget.bar.theme.accentPrimary
        font.family: widget.bar.iconFont
        font.pixelSize: 15

        RotationAnimation on rotation {
            running: widget.active
            from: 0
            to: 360
            duration: 1100
            loops: Animation.Infinite
            direction: RotationAnimation.Clockwise
            onRunningChanged: { if (!running) spinner.rotation = 0 }
        }
    }
    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: mouse => {
            if (!widget.svc) return
            if (mouse.button === Qt.RightButton) widget.svc.quickGrab()
            else if (mouse.button === Qt.MiddleButton) widget.svc.openFolder("")
            else widget.bar.call("toggle")
        }
    }
}
