import QtQuick
import NoNameOS

// Settings > System > Password & access: the same piece as the wizard's Password step
// (components/SetupPassword.qml): change the box password, web login, SSH, Telnet and FTP. Empty fields
// keep the password. Save says what happened and returns to Settings; Back returns without saving.
// SECURITY-CRITICAL (human review): the password stays inside SetupPassword; nothing is logged here.
// The row in Settings shows only once the box told its switches, so Save never sends a guess.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)
    signal closeScreen()

    property bool saved: false
    readonly property bool testMode: Backend.security.testMode === true

    Component.onCompleted: access.focusFirst()
    // While the box saves (a few seconds at most) the page stays, so its answer is always seen
    Keys.onPressed: (event) => {
        if (access.busy && ["back", "menu", "guide"].includes(Remote.action(event.key)))
            event.accepted = true
    }

    Timer {
        id: leave
        interval: 1800   // long enough to read "Saved"
        onTriggered: page.closeScreen()
    }

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Password & access")
        background: "zellige"
        hints: access.busy || page.saved ? []
             : access.keyboardOpen ? [["OK", qsTr("Type")], [qsTr("Back"), qsTr("Close keyboard")]]
                                   : [["OK", qsTr("Choose")], [qsTr("Back"), access.passwordSaved ? qsTr("Settings") : qsTr("Return without saving")]]

        SetupPassword {
            id: access
            objectName: "accessStep"   // for the picture tour
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: Tokens.spaceL
            anchors.bottom: save.top
            anchors.bottomMargin: Tokens.spaceM
            firstStart: false
            inSettings: true
            enabled: !busy && !page.saved
            onToContinue: save.forceActiveFocus()
            onApplied: {
                page.saved = true
                save.forceActiveFocus()
                leave.start()
            }
        }

        Text {
            anchors.left: parent.left
            anchors.right: save.left
            anchors.rightMargin: Tokens.spaceXL
            anchors.verticalCenter: save.verticalCenter
            text: page.saved ? (page.testMode ? qsTr("This box is in test mode, nothing was changed.") : qsTr("Saved."))
                             : qsTr("The user name is root. Leave both fields empty to keep the password and change only the switches.")
            color: page.saved ? (page.testMode ? Tokens.warn : Tokens.ok) : Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignLeft
        }
        PillButton {
            id: save
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            text: access.busy ? qsTr("Saving…") : qsTr("Save")
            focused: activeFocus
            Keys.onPressed: (event) => {
                const action = Remote.action(event.key)
                if (action === "ok") {
                    if (!page.saved)
                        access.submit()
                    event.accepted = true
                } else if (action === "up") {
                    if (!page.saved && !access.busy)
                        access.focusLast()
                    event.accepted = true
                }
            }
        }
    }
}
