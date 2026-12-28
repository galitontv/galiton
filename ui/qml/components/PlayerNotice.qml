import QtQuick
import NoNameOS

// Message over every screen when something needs the viewer's attention:
// the box cannot be reached, or the live channel cannot be shown. It stays
// until the problem is gone. Sits on the empty side under the top bar.
Rectangle {
    id: notice

    property string text: ""

    visible: text !== ""
    width: Math.min(metrics.advanceWidth + 2 * Tokens.spaceL + 2, 760)
    height: message.implicitHeight + 2 * Tokens.spaceM
    radius: Tokens.radiusL
    color: Tokens.surfaceSolid
    border.color: Tokens.warn
    border.width: 2

    Text {
        id: message
        anchors.centerIn: parent
        width: notice.width - 2 * Tokens.spaceL
        text: metrics.text
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignLeft
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textLabel
    }
    TextMetrics {
        id: metrics
        text: notice.text   // no warning sign: our font has none (it showed as an empty box)
        font: message.font
    }
}
