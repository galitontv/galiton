import QtQuick
import NoNameOS

// Settings > Profile: change the active profile's name and icon (the same piece as the wizard's
// "Your profile" step, components/SetupProfile.qml). Save keeps them and returns to Settings; Back
// returns without saving. Approved mockup board P4, docs/DECISIONS.md "Profiles".
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)
    signal closeScreen()

    Component.onCompleted: profile.focusFirst()

    ScreenFrame {
        anchors.fill: parent
        title: qsTr("Profile")
        background: "zellige"
        hints: profile.editing ? [["OK", qsTr("Type")], [qsTr("Back"), qsTr("Close keyboard")]]
                               : [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Return without saving")]]

        SetupProfile {
            id: profile
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: Tokens.spaceL
            anchors.bottom: save.top
            anchors.bottomMargin: Tokens.spaceM
            onToContinue: save.forceActiveFocus()
        }

        PillButton {
            id: save
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            text: qsTr("Save")
            focused: activeFocus
            Keys.onPressed: (event) => {
                const action = Remote.action(event.key)
                if (action === "ok") {
                    profile.save()
                    console.info("Settings: profile saved")
                    page.closeScreen()
                    event.accepted = true
                } else if (action === "up") {
                    profile.focusLast()
                    event.accepted = true
                }
            }
        }
    }
}
