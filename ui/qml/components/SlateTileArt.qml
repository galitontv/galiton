import QtQuick
import NoNameOS

// Original tile illustration, not a live infobar: four cards explain the style at a glance.
// Also rendered to the store PNG on the PC. No channel logos, polling or animation.
Item {
    id: tile
    property color base: Tokens.surface2
    property color accent: Tokens.accentHi
    property string title: ""
    clip: true

    Rectangle {
        anchors.fill: parent
        color: tile.base
    }
    Item {
        width: 480
        height: 300
        scale: tile.width / width
        transformOrigin: Item.TopLeft
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: true

        Rectangle {
            anchors.fill: parent
            radius: 22
            gradient: Gradient {
                GradientStop { position: 0; color: Qt.lighter(tile.base, 1.3) }
                GradientStop { position: 1; color: Qt.darker(tile.base, 1.25) }
            }
            border.width: 2
            border.color: Tokens.withAlpha(tile.accent, 0.6)
        }
        Canvas {
            id: waves
            anchors.fill: parent
            onAvailableChanged: requestPaint()
            Connections {
                target: tile
                function onAccentChanged() { waves.requestPaint() }
                function onBaseChanged() { waves.requestPaint() }
            }
            onPaint: {
                const c = getContext("2d")
                c.reset()
                c.beginPath()
                c.moveTo(190, 185)
                c.bezierCurveTo(320, 175, 315, 20, 478, 28)
                c.lineTo(478, 278)
                c.quadraticCurveTo(478, 298, 458, 298)
                c.lineTo(22, 298)
                c.quadraticCurveTo(2, 298, 2, 278)
                c.closePath()
                const g = c.createLinearGradient(380, 20, 280, 300)
                g.addColorStop(0, Tokens.withAlpha(tile.accent, 0.65))
                g.addColorStop(1, Tokens.withAlpha(tile.accent, 0.12))
                c.fillStyle = g
                c.fill()
                c.beginPath()
                c.moveTo(190, 220)
                c.bezierCurveTo(330, 225, 355, 88, 478, 90)
                c.lineTo(478, 278)
                c.lineTo(22, 278)
                c.closePath()
                c.fillStyle = Tokens.withAlpha(tile.base, 0.2)
                c.fill()
            }
        }
        Text {
            x: 28; y: 20
            width: 210
            text: tile.title
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: 60
            font.weight: Tokens.weightSemibold
            color: Tokens.textPrimary
        }
        Rectangle {
            x: 20; y: 200; width: 440; height: 80
            radius: 14
            color: Qt.darker(tile.base, 1.5)
            border.width: 1
            border.color: Tokens.withAlpha(Tokens.sheen, 0.1)
            Row {
                x: 8; y: 8; spacing: 5
                Repeater {
                    model: [92, 175, 75, 67]
                    Rectangle {
                        required property int index
                        required property int modelData
                        width: modelData; height: 64; radius: 8
                        color: index === 1 ? Qt.lighter(tile.base, 1.4) : Qt.lighter(tile.base, 1.15)
                        // The channel's abstract mark, programme lines, and clock are illustrations.
                        Rectangle {
                            visible: index === 0
                            anchors.centerIn: parent
                            width: 36; height: 36; radius: 8
                            color: Tokens.withAlpha(tile.accent, 0.85)
                            Rectangle {
                                anchors.centerIn: parent
                                width: 16; height: 16; radius: 4
                                color: Tokens.textPrimary
                            }
                        }
                        Rectangle {
                            visible: index === 1 || index === 2
                            x: 12; y: 14; width: parent.width * 0.65; height: 8; radius: 4
                            color: Tokens.withAlpha(Tokens.textPrimary, 0.9)
                        }
                        Rectangle {
                            visible: index === 1 || index === 2
                            x: 12; y: 32; width: parent.width * 0.48; height: 6; radius: 3
                            color: Tokens.withAlpha(Tokens.textPrimary, 0.3)
                        }
                        Rectangle {
                            visible: index === 1
                            x: 12; y: 50; width: parent.width - 24; height: 6; radius: 3
                            color: Tokens.withAlpha(Tokens.sheen, 0.2)
                            Rectangle {
                                width: parent.width * 0.62; height: parent.height; radius: parent.radius
                                color: tile.accent
                            }
                        }
                        Rectangle {
                            visible: index === 3
                            anchors.centerIn: parent
                            width: 38; height: 38; radius: 19
                            color: "transparent"
                            border.width: 3; border.color: Tokens.textPrimary
                            Rectangle { x: 18; y: 8; width: 3; height: 13; radius: 1; color: Tokens.textPrimary }
                            Rectangle { x: 18; y: 18; width: 11; height: 3; radius: 1; color: Tokens.textPrimary }
                        }
                    }
                }
            }
        }
        Rectangle {
            x: 22; y: 294; width: 436; height: 4; radius: 2
            color: tile.accent
        }
    }
}
