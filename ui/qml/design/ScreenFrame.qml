import QtQuick
import NoNameOS

// The shared frame of a full screen: background, logo + title + clock on top, the safe margins,
// and the remote-button hints at the bottom. A screen puts its content inside; the content area
// fills the space between the header and the hints (anchors.fill: parent works).
//
//   ScreenFrame {
//       anchors.fill: parent
//       title: qsTr("Software update")
//       hints: [["OK", qsTr("Choose")], [qsTr("Back"), qsTr("Return")]]
//       ...content...
//   }
//
// background: "live" (default: live TV shows through; the Backdrop only when no video plays),
// "shaded" (live TV shows through, darkened on the reading side and at the bottom by
// sideShade/lowShade, for screens with much text such as Settings), "solid" (plain background
// colour, nothing shows through), "dimmed" (live TV under an even dark layer, Tokens.liveDim; the plain
// background colour when no video plays; the Apps page) or "zellige" (the wizard's pattern, only for setup and profile
// screens, docs/DECISIONS.md). largeTitle: the bigger title of a main screen (Settings).
// Mirrors for Arabic with the app.
Item {
    id: frame

    property string title: ""
    property var hints: []
    property string background: "live"
    property real sideShade: 0.7    // "live" and "shaded": 0 (none) to 1 (full)
    property real lowShade: 0.95
    property bool largeTitle: false
    // Settings (docs/mockups/settings-*.png): no logo, a heading-size title, a small "crumb" line
    // above it on a category page ("Settings"), and "status" (the profile's name) before the clock.
    property bool showLogo: true
    property string crumb: ""
    property string status: ""
    // A small item right after the title (Box health: its state badge, owner 12 Dec)
    property Component titleBadge: null
    default property alias content: body.data
    readonly property alias body: body

    Backdrop {
        anchors.fill: parent
        visible: frame.background === "shaded" || (frame.background === "live" && !Backend.videoUnder)
        sideShade: frame.sideShade
        lowShade: frame.lowShade
    }
    Rectangle {
        anchors.fill: parent
        visible: frame.background === "solid"
        color: Tokens.background
    }
    Rectangle {
        anchors.fill: parent
        visible: frame.background === "dimmed"
        color: Tokens.background
        opacity: Backend.videoUnder ? Tokens.shade(Tokens.liveDim) : 1
    }
    Loader {
        anchors.fill: parent
        active: frame.background === "zellige"
        sourceComponent: Zellige {}
    }

    Logo {
        id: logo
        visible: frame.showLogo
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
    }
    Text {
        id: crumbText
        visible: !frame.showLogo && frame.crumb !== ""
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.top: parent.top
        anchors.topMargin: Tokens.safeY
        text: frame.crumb
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textBody
    }
    Text {
        id: titleText
        visible: frame.title !== ""
        anchors.left: frame.showLogo ? logo.right : parent.left
        anchors.leftMargin: !frame.showLogo ? Tokens.safeX : frame.largeTitle ? Tokens.spaceXL : Tokens.spaceL
        anchors.verticalCenter: frame.showLogo ? logo.verticalCenter : undefined
        anchors.top: frame.showLogo ? undefined : crumbText.visible ? crumbText.bottom : parent.top
        anchors.topMargin: frame.showLogo ? 0 : crumbText.visible ? Tokens.spaceXS : Tokens.safeY - Tokens.spaceXS
        text: frame.title
        color: Tokens.textPrimary
        font.family: Tokens.fontFamily
        font.pixelSize: !frame.showLogo ? Tokens.textHeading : frame.largeTitle ? Tokens.textTitle : Tokens.textSubtitle
        font.weight: Tokens.weightSemibold
    }
    Loader {
        visible: frame.title !== "" && item !== null
        anchors.left: titleText.right
        anchors.leftMargin: Tokens.spaceM
        anchors.verticalCenter: titleText.verticalCenter
        sourceComponent: frame.titleBadge
    }
    Clock {
        id: clock
        anchors.right: parent.right
        anchors.rightMargin: Tokens.safeX
        anchors.verticalCenter: frame.showLogo ? logo.verticalCenter : titleText.verticalCenter
    }
    Text {
        visible: frame.status !== ""
        anchors.right: clock.left
        anchors.rightMargin: Tokens.spaceM
        anchors.baseline: clock.baseline
        width: Math.min(implicitWidth, 560)
        elide: Text.ElideRight
        text: frame.status
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSubtitle
    }

    Item {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: Tokens.safeX
        anchors.rightMargin: Tokens.safeX
        anchors.top: frame.showLogo ? logo.bottom : titleText.bottom
        anchors.topMargin: frame.showLogo ? Tokens.spaceL + Tokens.spaceS : Tokens.spaceL
        anchors.bottom: hintBar.top
        anchors.bottomMargin: Tokens.spaceL
    }

    HintBar {
        id: hintBar
        anchors.left: parent.left
        anchors.leftMargin: Tokens.safeX
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Tokens.safeY
        hints: frame.hints
    }
}
