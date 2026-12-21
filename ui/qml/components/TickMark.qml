import QtQuick
import NoNameOS

// A tick drawn with two bars: Readex Pro has no "✓", which showed as an empty box.
// Never mirrored (a tick reads the same in Arabic).
Item {
    id: tick
    property color color: Tokens.textPrimary
    property real size: 20
    width: size
    height: size
    LayoutMirroring.enabled: false
    LayoutMirroring.childrenInherit: true

    Rectangle {   // short arm
        x: tick.size * 0.12
        y: tick.size * 0.52
        width: tick.size * 0.38
        height: Math.max(2, tick.size * 0.14)
        radius: height / 2
        color: tick.color
        rotation: 45
        transformOrigin: Item.Left
    }
    Rectangle {   // long arm
        x: tick.size * 0.33
        y: tick.size * 0.78
        width: tick.size * 0.68
        height: Math.max(2, tick.size * 0.14)
        radius: height / 2
        color: tick.color
        rotation: -50
        transformOrigin: Item.Left
    }
}
