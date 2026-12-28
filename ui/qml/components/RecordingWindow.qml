import QtQuick
import NoNameOS

// The window over the Recordings list (docs/mockups/recordings-details.png, -delete.png): one recording and its
// buttons, a question about it (ask), or why something did not work. The screen opens it with open(), passes the
// remote on with handle(action), and does what a pressed button says.
Item {
    id: win
    anchors.fill: parent

    readonly property bool shown: recording !== null
    property var recording: null    // as it was when it opened
    property string details: ""     // channel, day, time and size
    property string story: ""
    property string progressText: ""
    property real progress: 0       // 0 to 1; no line at 0
    property var buttons: []
    property string button: ""      // the one in focus
    property string problem: ""
    property string question: ""    // instead of the story and how far it was watched
    property string answer: ""      // what happens then
    property bool waiting: false    // the box has not answered yet

    signal pressed(string key)
    signal closed()

    function open(what, some) {
        recording = what
        problem = question = answer = ""
        waiting = false
        choose(some)
    }
    function ask(what, words, then, warning, some) {
        open(what, some)
        question = words
        answer = then
        problem = warning
    }
    function choose(some) {   // these buttons, the first in focus
        buttons = some
        button = some[0].key
        if (loader.item)
            loader.item.actions.current = button
    }
    function close() {
        recording = null
        waiting = false
        closed()
    }
    function handle(action) {
        if (action === "back")
            close()
        else if (!waiting && loader.item)
            loader.item.actions.handle(action)
    }

    Loader {
        id: loader
        anchors.fill: parent
        active: win.shown
        sourceComponent: Item {
            property alias actions: actions
            Rectangle {
                anchors.fill: parent
                color: Tokens.withAlpha(Tokens.background, 0.82)
            }
            Rectangle {
                anchors.centerIn: parent
                width: 1160
                height: body.implicitHeight + 2 * 48
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.width: 1
                border.color: Tokens.withAlpha(Tokens.accentHi, 0.3)
                Column {
                    id: body
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.topMargin: 48
                    anchors.leftMargin: 56
                    anchors.rightMargin: 56
                    spacing: Tokens.spaceM

                    Text {
                        visible: text !== ""
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.Wrap
                        text: win.question
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textTitle - 4
                        font.weight: Tokens.weightSemibold
                    }
                    Item {
                        width: parent.width
                        height: Math.max(80, names.implicitHeight)
                        ChannelLogo {
                            id: logo
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            width: 128
                            height: 80
                            name: win.recording.channel || "TV"
                            picon: Backend.revision < 0 || Backend.iptvRevision < 0 ? "" : TimerBook.picon(win.recording.ref)
                        }
                        Column {
                            id: names
                            anchors.left: logo.right
                            anchors.leftMargin: Tokens.spaceM
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: 4
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                wrapMode: Text.Wrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                text: win.recording.name
                                color: Tokens.textPrimary
                                font.family: Tokens.fontFamily
                                font.pixelSize: win.question !== "" ? Tokens.textLabel : Tokens.textTitle - 4
                                font.weight: Tokens.weightSemibold
                            }
                            Text {
                                width: parent.width
                                horizontalAlignment: Text.AlignLeft
                                elide: Text.ElideRight
                                text: win.details
                                color: Tokens.textSecondary
                                font.family: Tokens.fontFamily
                                font.pixelSize: Tokens.textBody
                            }
                        }
                    }
                    Text {
                        visible: text !== ""
                        width: parent.width
                        horizontalAlignment: Text.AlignLeft
                        wrapMode: Text.Wrap
                        maximumLineCount: 6
                        elide: Text.ElideRight
                        lineHeight: 1.2
                        text: win.question !== "" ? win.answer : win.story
                        color: win.question !== "" ? Tokens.textSecondary : Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Column {
                        visible: win.question === "" && win.progressText !== ""
                        width: parent.width
                        spacing: 12
                        ProgressLine {
                            visible: win.progress > 0
                            width: parent.width
                            value: win.progress
                            fill: Tokens.accentHi
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: win.progressText
                            color: win.recording.until > 0 ? TimerBook.failing(win.recording) ? Tokens.warn : Tokens.rec : Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                    Rectangle {
                        visible: win.problem !== ""
                        width: parent.width
                        height: warning.implicitHeight + 2 * Tokens.spaceM
                        radius: Tokens.radiusM
                        color: Tokens.withAlpha(Tokens.warn, 0.1)
                        border.width: 1
                        border.color: Tokens.withAlpha(Tokens.warn, 0.35)
                        Text {
                            id: warning
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.margins: Tokens.spaceL
                            horizontalAlignment: Text.AlignLeft
                            wrapMode: Text.Wrap
                            text: win.problem
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                    Item {
                        width: parent.width
                        height: actions.height
                        opacity: win.waiting ? 0.5 : 1
                        ButtonRow {
                            id: actions
                            anchors.left: parent.left
                            buttons: win.buttons
                            current: win.button
                            onCurrentChanged: win.button = current
                            onPressed: (key) => win.pressed(key)
                        }
                    }
                }
            }
        }
    }
}
