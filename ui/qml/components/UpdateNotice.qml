import QtQuick
import NoNameOS

// "Update available" over live TV (DECISIONS "Sliding update notice"): a small pill slides in from the top
// edge for a few seconds, at most three times for one update (Notifications counts them). It never takes
// the remote. quiet: nothing else shows over the picture; when that ends the pill leaves at once.
Rectangle {
    id: pill

    property bool quiet: false
    property bool showing: false
    readonly property int topGap: 40

    onQuietChanged: if (!quiet) showing = false

    // A short calm moment first (the infobar has just gone)
    Timer {
        interval: 3000
        running: pill.quiet && !pill.showing && Notifications.noticeDue
        onTriggered: {
            pill.showing = true
            Notifications.noticeShown()
            console.info("Update notice shown,", Notifications.noticeLeft, "left")
        }
    }
    Timer {
        interval: 7000
        running: pill.showing
        onTriggered: pill.showing = false
    }

    anchors.horizontalCenter: parent.horizontalCenter
    anchors.top: parent.top
    anchors.topMargin: showing ? topGap : -height - 4
    Behavior on anchors.topMargin {
        NumberAnimation { id: slide; duration: Tokens.motionFast * 2; easing.type: Easing.OutCubic }
    }
    visible: showing || slide.running
    width: content.width + Tokens.spaceS + Tokens.spaceL
    height: 84
    radius: height / 2
    color: Tokens.surface
    border.color: Tokens.line
    border.width: 1

    Row {
        id: content
        anchors.left: parent.left
        anchors.leftMargin: Tokens.spaceS
        anchors.verticalCenter: parent.verticalCenter
        spacing: Tokens.spaceS

        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 54
            height: 54
            radius: 27
            color: Tokens.surface2
            LineGlyph {
                anchors.centerIn: parent
                name: "update"
                color: Tokens.accentHi
            }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Update available")
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightSemibold
        }
        Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: 2
            height: 34
            color: Tokens.withAlpha(Tokens.textPrimary, 0.22)
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            text: qsTr("Open the bell on Home")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
        }
    }
}
