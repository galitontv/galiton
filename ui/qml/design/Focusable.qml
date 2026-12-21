import QtQuick
import QtQuick.Effects
import NoNameOS

// Lift-and-glow focus from Design v2. Wrap any focusable piece in it and set
// `focused`; it lifts, grows, and shows a ring and a soft blue glow.
Item {
    id: root

    property bool focused: false
    property int radius: Tokens.radiusL
    property bool showRing: true
    property real focusScale: Tokens.focusScale
    property color ringColor: Tokens.focusRing
    default property alias content: body.data

    z: focused ? 1 : 0
    scale: focused ? focusScale : 1
    transform: Translate { y: root.focused ? -Tokens.focusLift : 0 }

    Behavior on scale { NumberAnimation { duration: Tokens.motionFast; easing.type: Easing.OutCubic } }

    // The glow exists only while it shows (focused, or fading out): lists hold many unfocused
    // pieces, and building a shadow for each one cost noticeable time on the box.
    property real glowOpacity: focused ? 1 : 0
    Behavior on glowOpacity { NumberAnimation { duration: Tokens.motionFast } }
    Loader {
        anchors.fill: parent
        active: root.glowOpacity > 0
        opacity: root.glowOpacity
        sourceComponent: RectangularShadow {
            radius: root.radius
            blur: Tokens.focusGlowSize
            spread: 0
            color: Tokens.focusGlow
        }
    }

    Item {
        id: body
        anchors.fill: parent
    }

    Rectangle {
        visible: root.showRing && root.focused
        anchors.fill: parent
        anchors.margins: -Tokens.focusRingWidth
        radius: root.radius + Tokens.focusRingWidth
        color: "transparent"
        border.color: root.ringColor
        border.width: Tokens.focusRingWidth
    }
}
