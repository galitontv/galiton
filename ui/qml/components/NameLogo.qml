import QtQuick
import NoNameOS

// Home's tile for a channel without a picon (owner, 17 Dec, "name as a logo"): the channel's name set like a logo:
// the main word big, the rest small under it, a lone number in a white box, HD / 4K in the corner. Only the
// lettering; the tile behind it (BacklitPlate or the glass card) belongs to the caller.
// Sizes are worked out from the text's length, not with Qt's slow "fit" mode (see ChannelLogo.fitSize).
Item {
    id: art
    property string name
    property color tint: Tokens.accent
    readonly property var parts: split(name)
    readonly property bool arabic: hasArabic(name)
    readonly property int sideRoom: Math.round(height * 0.12)

    function hasArabic(text) { return /[\u0600-\u06ff]/.test(text) }
    function faded(alpha) { return Qt.rgba(Tokens.textPrimary.r, Tokens.textPrimary.g, Tokens.textPrimary.b, alpha) }

    // "FR| The Nova Sport 2 HD" -> top "FR THE", main "Nova", rest "Sport 2", number "", quality "HD"
    function split(text) {
        const q = /(?:^|\s)(UHD|4K|FHD|HD)(?=\s|$)/i.exec(text)
        const quality = q ? (/uhd|4k/i.test(q[1]) ? "4K" : "HD") : ""
        let s = text.replace(/\s+(UHD|FHD|HD|SD|4K|HEVC)(?=\s|$)/ig, "").trim()
        // a provider's country mark in front: "FR| ", "|FR| ", "[FR] ", "FR: ", "FR - "
        const mark = /^(?:[\[|(]+([A-Z]{2,4})[\]|)]+|([A-Z]{2,4})(?:\s*[|:]|\s+-\s))\s*(?=\S)/.exec(s)
        const top = mark ? [mark[1] || mark[2]] : []
        if (mark)
            s = s.slice(mark[0].length)
        let words = s.split(/\s+/).filter(w => w !== "" && !/^[-|:_*#•]+$/.test(w))
        if (words.length === 0)
            return { top: "", main: text.trim(), rest: "", number: "", quality: "" }
        if (words.length > 1 && words[0] === "قناة")   // "channel"
            words = words.slice(1)
        const number = words.length === 2 && /^[0-9\u0660-\u0669]+$/.test(words[1]) ? words[1] : ""
        if (!number && words.length > 1 && /^(the|das|der|die|la|le|les|el|al)$/i.test(words[0]))
            top.push(words.shift())
        // "TV 5 Monde": a very short first word keeps the next one beside it
        let count = 1
        if (!number && words.length > 1 && words[0].length <= 2 && (words[0] + words[1]).length <= 7)
            count = 2
        return { top: top.join(" ").toUpperCase(), main: words.slice(0, count).join(" "),
                 rest: number ? "" : words.slice(count).join(" "), number: number, quality: quality }
    }

    // Average letter width of Readex Pro for its size: 0.62, capitals 0.74
    function fit(text, room, size, smallest) {
        const letter = text === text.toUpperCase() && !hasArabic(text) ? 0.74 : 0.62
        return Math.max(smallest, Math.min(size, Math.floor(room / (letter * Math.max(1, text.length)))))
    }

    Column {
        anchors.centerIn: parent
        width: parent.width - 2 * art.sideRoom
        spacing: -Math.round(art.height * 0.03)
        Text {
            visible: text !== ""
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: art.parts.top
            textFormat: Text.PlainText
            color: art.faded(0.75)
            elide: Text.ElideRight
            font.family: Tokens.fontFamily
            font.pixelSize: Math.round(art.height * 0.14)
            font.letterSpacing: 3
            font.weight: Tokens.weightMedium
        }
        // The number follows the name's own direction, not the interface's: "Nova 3" in Arabic menus too
        Row {
            id: line
            LayoutMirroring.enabled: false
            LayoutMirroring.childrenInherit: true
            layoutDirection: art.arabic ? Qt.RightToLeft : Qt.LeftToRight
            x: Math.round((parent.width - width) / 2)
            spacing: Math.round(art.height * 0.08)
            readonly property real room: parent.width - (numberBox.visible ? numberBox.width + spacing : 0)
            Text {
                id: mainWord
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, line.room)
                text: art.parts.main
                textFormat: Text.PlainText
                color: Tokens.textPrimary
                elide: Text.ElideRight
                font.family: Tokens.fontFamily
                font.weight: Tokens.weightBold
                font.pixelSize: art.fit(art.parts.main + art.parts.number, line.parent.width * (art.parts.number ? 0.76 : 1),
                                        Math.round(art.height * (art.parts.rest ? 0.36 : 0.42)), Math.round(art.height * 0.17))
            }
            Rectangle {
                id: numberBox
                visible: art.parts.number !== ""
                anchors.verticalCenter: parent.verticalCenter
                height: Math.round(mainWord.font.pixelSize * 1.15)
                width: Math.max(height, numberText.implicitWidth + height * 0.4)
                radius: height * 0.22
                color: Tokens.textPrimary
                Text {
                    id: numberText
                    anchors.centerIn: parent
                    text: art.parts.number
                    color: Qt.darker(art.tint, 1.4)
                    font.family: Tokens.fontFamily
                    font.weight: Tokens.weightBold
                    font.pixelSize: Math.round(mainWord.font.pixelSize * 0.85)
                }
            }
        }
        // Too long: cut in the middle, so "Sport Bundesliga 1" and "... 2" stay different
        Text {
            id: restLine
            readonly property bool arabic: art.hasArabic(text)
            visible: text !== ""
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: art.hasArabic(art.parts.rest) ? art.parts.rest : art.parts.rest.toUpperCase()
            textFormat: Text.PlainText
            color: art.faded(0.8)
            elide: Text.ElideMiddle
            font.family: Tokens.fontFamily
            font.weight: Tokens.weightMedium
            font.letterSpacing: arabic ? 0 : text.length > 11 ? 1 : 3
            font.pixelSize: art.fit(text, width * 0.9, Math.round(art.height * 0.19), Math.round(art.height * 0.16))
        }
    }
    Text {
        visible: text !== ""
        anchors.top: parent.top
        anchors.right: parent.right
        anchors.margins: Math.round(art.height * 0.08)
        text: art.parts.quality
        color: art.faded(0.7)
        font.family: Tokens.fontFamily
        font.weight: Tokens.weightSemibold
        font.pixelSize: Math.round(art.height * 0.14)
    }
}
