import QtQuick
import NoNameOS

// A simple line icon in a round tinted plate, painted once per change (no animation, so it costs
// nothing while shown). kind: "ok" (tick), "update" (arrow down), "restart" (circle arrow),
// "warn" (exclamation), "shield" (tick in a shield, no plate), "" (plain ring).
Item {
    id: icon

    property string kind: "ok"
    property color tone: Tokens.ok
    property bool plate: kind !== "shield"

    implicitWidth: 120
    implicitHeight: 120

    Rectangle {
        anchors.fill: parent
        visible: icon.plate
        radius: width / 2
        color: Qt.rgba(icon.tone.r, icon.tone.g, icon.tone.b, 0.16)
    }

    Canvas {
        id: drawing
        anchors.centerIn: parent
        width: icon.plate ? parent.width * 0.54 : parent.width
        height: width
        onPaint: {
            const ctx = getContext("2d")
            ctx.reset()
            const s = width / 24   // drawn on a 24-unit grid
            ctx.scale(s, s)
            ctx.strokeStyle = icon.tone
            ctx.lineWidth = 2.4
            ctx.lineCap = "round"
            ctx.lineJoin = "round"
            ctx.beginPath()
            switch (icon.kind) {
            case "ok":
                ctx.moveTo(5, 12.5); ctx.lineTo(9.5, 17); ctx.lineTo(19, 7.5)
                break
            case "update":
                ctx.moveTo(12, 4); ctx.lineTo(12, 15)
                ctx.moveTo(7, 10.5); ctx.lineTo(12, 15.5); ctx.lineTo(17, 10.5)
                ctx.moveTo(5, 20); ctx.lineTo(19, 20)
                break
            case "restart":
                ctx.arc(12, 12, 8, 0, 1.75 * Math.PI, false)
                ctx.moveTo(20, 4); ctx.lineTo(20, 9); ctx.lineTo(15, 9)
                break
            case "warn":
                ctx.moveTo(12, 6); ctx.lineTo(12, 13.5)
                ctx.moveTo(12, 18); ctx.lineTo(12, 18.2)
                break
            case "shield":
                ctx.lineWidth = 2
                ctx.moveTo(12, 3); ctx.lineTo(20, 6); ctx.lineTo(20, 12)
                ctx.quadraticCurveTo(20, 19.5, 12, 21)
                ctx.quadraticCurveTo(4, 19.5, 4, 12)
                ctx.lineTo(4, 6); ctx.closePath()
                ctx.moveTo(8.5, 12); ctx.lineTo(11, 14.5); ctx.lineTo(15.5, 9.5)
                break
            default:
                ctx.arc(12, 12, 8, 0, 2 * Math.PI)
            }
            ctx.stroke()
        }
    }
    onKindChanged: drawing.requestPaint()
    onToneChanged: drawing.requestPaint()
}
