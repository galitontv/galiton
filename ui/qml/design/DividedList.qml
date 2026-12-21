import QtQuick
import NoNameOS

// A panel holding rows with a thin line between them (not focusable; for lists you move through
// use a ListView). Give it a model and a delegate whose root is a ListRow:
//
//   DividedList {
//       width: parent.width
//       model: page.packages
//       delegate: ListRow { required property var modelData; ...row content... }
//   }
Rectangle {
    id: list

    property alias model: rows.model
    property alias delegate: rows.delegate

    height: column.height + 2 * Tokens.spaceXS
    radius: Tokens.radiusL
    color: Tokens.surface
    border.color: Tokens.line

    Column {
        id: column
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.leftMargin: Tokens.spaceL
        anchors.rightMargin: Tokens.spaceL
        Repeater {
            id: rows
        }
    }
}
