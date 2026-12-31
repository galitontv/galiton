import QtQuick
import NoNameOS

// One row of the dish, finder and scan pages: a small square with a letter, a number or an icon, a name, a line under
// it and a label at the end (docs/mockups/dish-setup-*.png). Only draws; the page decides focus and what OK does.
Focusable {
    id: row

    property string mark: ""        // a letter or number in the square, or
    property string icon: ""        // an icon of SettingsIcon
    property string name: ""
    property string text: ""
    property string label: ""
    property color tone: Tokens.textSecondary

    height: 104
    radius: Tokens.radiusM
    focusScale: 1.01

    Rectangle {
        anchors.fill: parent
        radius: Tokens.radiusM
        color: row.focused ? Tokens.surface2 : Tokens.withAlpha(Tokens.surface2, 0.5)
    }
    Rectangle {
        id: square
        anchors.left: parent.left
        anchors.leftMargin: Tokens.spaceM
        anchors.verticalCenter: parent.verticalCenter
        width: 60
        height: 60
        radius: Tokens.radiusS
        color: row.focused ? Tokens.accent : Tokens.withAlpha(Tokens.accent, 0.18)
        SettingsIcon {
            visible: row.icon !== ""
            anchors.centerIn: parent
            width: 34
            height: 34
            kind: row.icon
            tone: row.focused ? Tokens.textPrimary : Tokens.accentHi
        }
        Text {
            visible: row.icon === ""
            anchors.centerIn: parent
            text: row.mark
            color: row.focused ? Tokens.textPrimary : Tokens.accentHi
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightSemibold
        }
    }
    Column {
        anchors.left: square.right
        anchors.leftMargin: Tokens.spaceM
        anchors.right: pill.visible ? pill.left : parent.right
        anchors.rightMargin: Tokens.spaceM
        anchors.verticalCenter: parent.verticalCenter
        Text {
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: row.name
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightMedium
        }
        Text {
            visible: row.text !== ""
            width: parent.width
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
            textFormat: Text.PlainText
            text: row.text
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
    }
    StatusLabel {
        id: pill
        anchors.right: parent.right
        anchors.rightMargin: Tokens.spaceM
        anchors.verticalCenter: parent.verticalCenter
        text: row.label
        tone: row.tone
    }
}
