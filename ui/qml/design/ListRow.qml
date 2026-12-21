import QtQuick
import NoNameOS

// One row of a DividedList: full width, a thin line above every row but the first.
// Its content goes inside (anchors work against the row).
Item {
    id: row

    required property int index

    width: parent ? parent.width : 0
    height: 84

    Rectangle {
        visible: row.index > 0
        anchors.top: parent.top
        width: parent.width
        height: 1
        color: Tokens.line
    }
}
