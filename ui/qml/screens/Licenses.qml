import QtQuick
import NoNameOS

// About -> Licenses: what this box is built from and under which licences.
// On top: our own code, the source code offer and the main credits. Below: every component of
// the image with its version and licence, generated from the real image build by
// build/tools/licenses.py (ui/licenses/<box>.json). OK on a component shows its full licence.
// Up/Down move, Ch+/Ch- jump a page, Back returns to Settings.
FocusScope {
    id: page
    focus: true   // a screen loaded by Main's Loader gets keys only with this

    signal openScreen(string name)

    property var licenceData: ({ components: [] })
    property bool showFull: false
    readonly property var components: licenceData.components || []

    Component.onCompleted: licenceData = Branding.licences()

    function kindText(c) {
        if (c.kind === "proprietary")
            return qsTr("Not open source (as its recipe declares)")
        return c.licence
    }

    // Credits and our own part first, then the generated list.
    readonly property var rows: {
        const list = [
            { kind: "text", title: Branding.name, detail: qsTr("Our own code (interface, bridge, image layer): GPL-2.0 or later. Modules and skins may use any licence. The name and logo are not covered (TRADEMARKS.md).") },
            { kind: "text", title: qsTr("Source code"),
              detail: Branding.sourceUrl !== "" ? Branding.sourceUrl
                                                //: %1 is the product name from the branding file
                                                : qsTr("The source code of the GPL parts and of %1 will be published with the public beta.").arg(Branding.name) },
            { kind: "text", title: qsTr("Built on"),
              detail: qsTr("OpenPLi Enigma2 (GPL-2.0), Linux, Qt 6 (LGPL-3.0, used as shared libraries), FFmpeg (GPL-2.0+, as built in this image), GStreamer (LGPL-2.1+), ServiceApp and exteplayer3 for internet streams (GPL-2.0), Readex Pro font (SIL Open Font License 1.1). Thanks to all their authors.") },
            { kind: "title", title: page.components.length > 0
                                    ? qsTr("Components of this image (%1), built %2").arg(page.components.length).arg(page.licenceData.built || "")
                                    : qsTr("Component list not available.") }
        ]
        // Style packages from the store carry their own credit (manifest "credit"), shown while installed
        const styles = Styles.revision >= 0 ? Styles.list("infobar").filter(st => !st.builtin && Session.styleText(st.credits) !== "") : []
        list.splice(3, 0, ...styles.map(st => ({ kind: "text", title: qsTr("%1 artwork").arg(Session.styleText(st.names)),
                                                detail: Session.styleText(st.credits) })))
        // GigaBlue UHD Trio 4K only (DECISIONS "Interface sharpness WQHD on the Trio"): its closed screen driver
        // is patched in our image, and the licence note says so. Shown when the patched driver is on the box;
        // inserted last at 3, so it comes right after "Built on".
        if (uiResolution.driverPatched)
            list.splice(3, 0, { kind: "text", title: qsTr("Screen driver (GigaBlue UHD Trio 4K)"),
                                detail: qsTr("GigaBlue's screen driver is closed source and comes unchanged from OpenPLi. In this image its screen size limit is raised from 1920x1080 to 2560x2160, the same 4-byte change as OpenATV's published WQHD patch, for the sharper interface sizes. Nothing else in the driver is changed. We will remove this change if GigaBlue asks.") })
        for (const c of page.components)
            list.push({ kind: "component", title: c.name, version: c.version, detail: kindText(c), licence: c.licence || "" })
        return list
    }
    readonly property var current: rows[list.currentIndex] || {}

    ScreenFrame {
        id: frame
        anchors.fill: parent
        title: qsTr("Licenses")
        hints: [["OK", page.showFull ? qsTr("Close") : qsTr("Full licence")], ["Ch+ / Ch−", qsTr("Page")], [qsTr("Back"), qsTr("Return")]]

        ListView {
            id: list
            anchors.fill: parent
            // The list runs 16 px closer to the hints than the template's content area, so the last row
            // has room for its focus growth and border
            anchors.bottomMargin: Tokens.spaceXS - Tokens.spaceM
            topMargin: Tokens.spaceXS
            bottomMargin: Tokens.spaceXS
            clip: true
            interactive: false
            keyNavigationEnabled: false
            highlightMoveDuration: 0
            focus: true
            model: page.rows
            // Show the whole row with room for its focus border (Contain alone puts it flush with the clipped edge)
            onCurrentIndexChanged: { positionViewAtIndex(currentIndex, ListView.Contain); if (!currentItem) return; const m = Tokens.spaceXS; if (currentItem.y - contentY < m) contentY = Math.max(originY - topMargin, currentItem.y - m); else if (currentItem.y + currentItem.height - contentY > height - m) contentY = currentItem.y + currentItem.height - height + m }

            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool focused: ListView.isCurrentItem
                width: ListView.view.width
                height: modelData.kind === "title" ? 72 : modelData.kind === "text" ? textBody.implicitHeight + 2 * Tokens.spaceM : 76

                Focusable {
                    anchors.fill: parent
                    anchors.topMargin: 2
                    anchors.bottomMargin: 2
                    // Inset on both sides so the growth and the focus ring are not clipped by the list
                    anchors.leftMargin: Tokens.spaceS
                    anchors.rightMargin: Tokens.spaceS
                    radius: Tokens.radiusM
                    focusScale: 1.01
                    focused: row.focused

                    Rectangle {
                        anchors.fill: parent
                        radius: Tokens.radiusM
                        visible: row.modelData.kind !== "title"
                        color: row.focused ? Tokens.surface2 : Tokens.surface
                        border.color: Tokens.line
                    }
                    // Credits and our own part: a title and a paragraph
                    Column {
                        id: textBody
                        visible: row.modelData.kind === "text"
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 4
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: row.modelData.title
                            color: Tokens.textPrimary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textLabel
                            font.weight: Tokens.weightSemibold
                        }
                        Text {
                            width: parent.width
                            horizontalAlignment: Text.AlignLeft
                            text: row.modelData.kind === "text" ? row.modelData.detail : ""
                            wrapMode: Text.WordWrap
                            color: Tokens.textSecondary
                            font.family: Tokens.fontFamily
                            font.pixelSize: Tokens.textBody
                        }
                    }
                    Text {
                        visible: row.modelData.kind === "title"
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceS
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: Tokens.spaceS
                        text: row.modelData.title
                        color: Tokens.accentHi
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                        font.weight: Tokens.weightMedium
                    }
                    // A component: name and version on one side, licence on the other
                    Text {
                        id: name
                        visible: row.modelData.kind === "component"
                        anchors.left: parent.left
                        anchors.leftMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        width: parent.width * 0.42
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: row.modelData.title
                        color: Tokens.textPrimary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textBody
                    }
                    Text {
                        id: version
                        visible: row.modelData.kind === "component"
                        anchors.left: name.right
                        anchors.leftMargin: Tokens.spaceS
                        anchors.verticalCenter: parent.verticalCenter
                        width: 220
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: row.modelData.version || ""
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                    Text {
                        visible: row.modelData.kind === "component"
                        anchors.left: version.right
                        anchors.leftMargin: Tokens.spaceS
                        anchors.right: parent.right
                        anchors.rightMargin: Tokens.spaceM
                        anchors.verticalCenter: parent.verticalCenter
                        horizontalAlignment: Text.AlignLeft
                        elide: Text.ElideRight
                        text: row.modelData.detail || ""
                        color: Tokens.textSecondary
                        font.family: Tokens.fontFamily
                        font.pixelSize: Tokens.textSmall
                    }
                }
            }
        }
    }

    // Full licence of the component in focus (OK), over the list
    Rectangle {
        anchors.centerIn: parent
        width: 1200
        height: fullText.implicitHeight + fullTitle.implicitHeight + 3 * Tokens.spaceL
        visible: page.showFull && page.current.kind === "component"
        radius: Tokens.radiusL
        color: Tokens.surfaceSolid
        border.color: Tokens.line
        Text {
            id: fullTitle
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: Tokens.spaceL
            horizontalAlignment: Text.AlignLeft
            text: (page.current.title || "") + "  " + (page.current.version || "")
            elide: Text.ElideRight
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textLabel
            font.weight: Tokens.weightSemibold
        }
        Text {
            id: fullText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: fullTitle.bottom
            anchors.margins: Tokens.spaceL
            horizontalAlignment: Text.AlignLeft
            wrapMode: Text.Wrap
            text: page.current.licence ? page.current.licence.split(" & ").join("\n") : ""
            color: Tokens.textSecondary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textBody
            LayoutMirroring.enabled: false   // licence names are Latin identifiers
        }
    }

    Keys.onPressed: (event) => {
        const action = Remote.action(event.key)
        const pageSize = Math.max(1, Math.floor(list.height / 76))
        if (page.showFull && (action === "ok" || action === "back")) {
            page.showFull = false
        } else if (action === "up" || action === "down") {
            // Section titles are skipped
            let i = list.currentIndex + (action === "up" ? -1 : 1)
            if (i >= 0 && i < list.count && page.rows[i].kind === "title")
                i += action === "up" ? -1 : 1
            if (i >= 0 && i < list.count)
                list.currentIndex = i
        } else if (action === "channelUp") {
            list.currentIndex = Math.max(0, list.currentIndex - pageSize)
        } else if (action === "channelDown") {
            list.currentIndex = Math.min(list.count - 1, list.currentIndex + pageSize)
        } else if (action === "ok") {
            page.showFull = page.current.kind === "component"
        } else {
            return   // Back goes to Main (returns to Settings)
        }
        event.accepted = true
    }
}
