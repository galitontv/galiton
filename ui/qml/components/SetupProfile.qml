import QtQuick
import NoNameOS

// "Your profile" (setup wizard, and Settings > Profile): a name typed with our keyboard (empty =
// "Home", Arabic letters allowed) and one of the 8 drawn icons. Saved with save() into the active
// profile (Settings.setProfile); never a lock: the box password stays separate. On the far side a
// preview of Home, or the keyboard while the name is typed. Approved mockup boards P1/P2,
// docs/DECISIONS.md "Profiles: first profile now, multi-profiles later".
FocusScope {
    id: step

    // The wizard shows the line about family profiles coming later; Settings shows it too
    property bool showNote: true

    property string name: ""
    property string icon: Settings.profileIcons[0]
    property bool editing: false
    // Focus places: "name", "icons"
    property string place: "name"
    // Nothing chosen: the wizard's button says Skip (it saves "Home" with the first icon)
    readonly property bool untouched: name === "" && icon === Settings.profileIcons[0]

    signal toContinue()

    function load() {
        name = Settings.profileName
        icon = Settings.profileIcon
        icons.currentIndex = Math.max(0, Settings.profileIcons.indexOf(icon))
    }
    function save() {
        if (editing)
            closeKeyboard()
        Settings.setProfile(name, icon)
    }
    function focusName() {
        place = "name"
        icons.focus = false   // else the scope hands the focus straight back to the row
        keyboard.focus = false
        step.forceActiveFocus()
    }
    function focusFirst() {
        load()
        focusName()
    }
    function focusLast() {
        place = "icons"
        icons.currentIndex = Math.max(0, Settings.profileIcons.indexOf(icon))
        icons.forceActiveFocus()
    }
    function openKeyboard() {
        editing = true
        keyboard.reset()
        keyboard.text = name
        keyboard.forceActiveFocus()
    }
    function closeKeyboard() {
        editing = false
        focusName()
    }
    onVisibleChanged: if (!visible && editing) closeKeyboard()

    // ---- Reading side: name and icons ----
    Column {
        id: reading
        anchors.left: parent.left
        anchors.top: parent.top
        width: 1040
        spacing: Tokens.spaceM

        Focusable {
            id: nameField
            width: parent.width
            height: 128
            radius: Tokens.radiusL
            focusScale: 1.02
            focused: step.activeFocus && !step.editing && step.place === "name" && !icons.activeFocus

            Rectangle {
                anchors.fill: parent
                radius: Tokens.radiusL
                color: Tokens.surfaceSolid
                border.color: step.editing ? Tokens.accentHi : Tokens.line
                border.width: step.editing ? 3 : 1
            }
            Text {
                id: nameLabel
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.spaceM
                text: qsTr("Name")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textBody
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
            }
            Text {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: nameLabel.bottom
                anchors.leftMargin: Tokens.spaceM
                anchors.rightMargin: Tokens.spaceM
                anchors.topMargin: Tokens.spaceXS
                // Empty: "Home" in grey, the name the profile gets
                text: step.name !== "" ? step.name : qsTr("Home", "profile name when none is typed")
                textFormat: Text.PlainText
                color: step.name !== "" ? Tokens.textPrimary : Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSubtitle
                horizontalAlignment: Text.AlignLeft
                // While typing, the end of a long name stays in view
                elide: step.editing ? (Language.rtl ? Text.ElideRight : Text.ElideLeft) : Text.ElideRight
            }
        }
        Text {
            width: parent.width
            text: qsTr("Leave it empty to use “Home”. OK opens the keyboard.")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.WordWrap
        }
        Text {
            width: parent.width
            topPadding: Tokens.spaceS
            text: qsTr("Icon")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            horizontalAlignment: Text.AlignLeft
        }
        FocusRow {
            id: icons
            width: parent.width
            height: 150
            spacing: 26
            // Eight icons fill the row, so it never scrolls
            preferredHighlightBegin: 0
            preferredHighlightEnd: width
            model: Settings.profileIcons
            delegate: Focusable {
                id: cell
                required property string modelData
                required property int index
                readonly property bool picked: step.icon === modelData
                width: 104
                height: icons.height
                radius: 52
                showRing: false
                focusScale: 1.08
                focused: ListView.isCurrentItem && ListView.view.activeFocus

                // Chosen: a ring around it; in focus: the white focus ring
                Rectangle {
                    anchors.centerIn: symbol
                    width: symbol.width + 18
                    height: width
                    radius: width / 2
                    color: "transparent"
                    border.color: cell.focused ? Tokens.focusRing : Tokens.accentHi
                    border.width: cell.focused ? Tokens.focusRingWidth : 3
                    visible: cell.focused || cell.picked
                }
                ProfileIcon {
                    id: symbol
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                    size: 92
                    icon: cell.modelData
                }
            }
            // OK picks the icon, then Continue
            onActivated: (index) => {
                step.icon = Settings.profileIcons[index]
                step.toContinue()
            }
        }
    }

    // ---- Far side: preview of Home and the note, or the keyboard while typing ----
    Column {
        id: preview
        visible: !step.editing
        anchors.right: parent.right
        anchors.top: parent.top
        width: 600
        spacing: Tokens.spaceS

        Text {
            width: parent.width
            text: qsTr("How it looks on Home")
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            horizontalAlignment: Text.AlignLeft
            elide: Text.ElideRight
        }
        Rectangle {
            width: parent.width
            height: card.implicitHeight + 2 * Tokens.spaceL
            radius: Tokens.radiusL
            color: Tokens.surfaceSolid
            border.color: Tokens.line
            Column {
                id: card
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: Tokens.spaceL
                spacing: Tokens.spaceM
                // Icon next to the clock, at the far end as on Home
                Row {
                    anchors.right: parent.right
                    spacing: Tokens.spaceS
                    ProfileIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        size: 52
                        icon: step.icon
                    }
                    Clock {
                        anchors.verticalCenter: parent.verticalCenter
                        color: Tokens.textSecondary
                        font.pixelSize: Tokens.textLabel
                    }
                }
                Text {
                    width: parent.width
                    text: Session.greeting(step.name, new Date().getHours())
                    color: Tokens.accentHi
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textBody
                    font.weight: Tokens.weightMedium
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
                Text {
                    width: parent.width
                    text: qsTr("Nothing playing")
                    color: Tokens.textPrimary
                    font.family: Tokens.fontFamily
                    font.pixelSize: Tokens.textTitle - 4
                    font.weight: Tokens.weightSemibold
                    horizontalAlignment: Text.AlignLeft
                    elide: Text.ElideRight
                }
            }
        }
        Item { width: 1; height: Tokens.spaceXS }
        Rectangle {
            visible: step.showNote
            width: parent.width
            height: note.implicitHeight + 2 * Tokens.spaceM
            radius: Tokens.radiusM
            color: Tokens.surface
            Text {
                id: note
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Tokens.spaceM
                text: qsTr("More profiles for family members come later in Settings. This is not a lock: the box password stays separate.")
                color: Tokens.textSecondary
                font.family: Tokens.fontFamily
                font.pixelSize: Tokens.textSmall
                horizontalAlignment: Text.AlignLeft
                wrapMode: Text.WordWrap
                lineHeight: 1.15
            }
        }
    }

    // The holder takes the far side (it mirrors in Arabic); the keyboard inside never mirrors
    Item {
        id: keyboardHolder
        visible: step.editing
        anchors.right: parent.right
        anchors.top: parent.top
        width: 640
        height: keyboard.implicitHeight
    }
    PasswordKeyboard {
        id: keyboard
        parent: keyboardHolder
        anchors.fill: parent
        secret: false
        arabic: true
        maxLength: 40
        onTextChanged: if (step.editing) step.name = text
        onClosed: step.closeKeyboard()
        onDone: {
            step.closeKeyboard()
            step.focusLast()
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        if (action === "down") {
            if (step.place === "name") {
                step.focusLast()
            } else {
                step.toContinue()
            }
        } else if (action === "up" && step.place === "icons") {
            step.focusName()
        } else if (action === "ok" && step.place === "name") {
            step.openKeyboard()
        } else {
            return
        }
        event.accepted = true
    }
}
