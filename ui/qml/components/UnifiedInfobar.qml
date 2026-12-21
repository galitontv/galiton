import QtQuick
import NoNameOS

// Presentation only: all data and the single signal poll belong to the existing Infobar.
// This card follows the active skin; no blur, web assets, extra streams or telemetry polls.
Item {
    id: card
    objectName: "unifiedInfobar"
    required property var infobar
    readonly property bool iptv: infobar.iptv
    readonly property var channel: infobar.channel
    readonly property var programme: infobar.programme
    readonly property var nextProgramme: infobar.nextOnes.length > 0 ? infobar.nextOnes[0] : ({})
    readonly property var info: infobar.info
    readonly property var tuner: infobar.tuner
    readonly property var video: infobar.video
    readonly property real now: infobar.now
    function numeric(value) { return infobar.valid(value) && Number.isFinite(Number(value)) }
    function ltr(value) { return infobar.ltr(value) }
    function fade(color, alpha) { return infobar.fade(color, alpha) }
    function time(value) { return ltr(infobar.time(value)) }
    readonly property var quality: numeric(info.snrPercent) ? info.snrPercent : tuner.quality
    readonly property var snrDb: numeric(info.snrDb) ? info.snrDb : tuner.snrDb
    readonly property bool hasSnr: !iptv && (numeric(quality) || numeric(snrDb))
    readonly property bool hasStrength: !iptv && numeric(info.strength)
    readonly property bool hasErrors: !iptv && numeric(info.ber)
    readonly property int receptionCount: Number(hasSnr) + Number(hasStrength) + Number(hasErrors)
    readonly property string sourceText: iptv ? qsTr("IPTV") : infobar.tunerName() || info.source || ""
    readonly property var pictureBadges: {
        if (iptv) return []
        const result = []
        const h = Number(video.height || 0)
        if (h >= 2160) result.push("UHD")
        else if (h >= 720) result.push("HD")
        else if (h > 0) result.push("SD")
        else if (channel.hd === true) result.push("HD")
        if (video.width > 0 && h > 0) result.push(ltr(video.width + " \u00d7 " + h))
        if (video.wide !== undefined && video.wide !== null) result.push(ltr(video.wide ? "16:9" : "4:3"))
        if (channel.encrypted === true) result.push(qsTr("Encrypted"))
        else if (channel.encrypted === false) result.push(qsTr("Free to air"))
        return result
    }
    readonly property bool timedProgramme: numeric(programme.start) && numeric(programme.end) && programme.end > programme.start
    implicitHeight: Math.max(identity.implicitHeight, epg.implicitHeight, status.implicitHeight) + 2 * Tokens.spaceS

    component LineText: Text {
        textFormat: Text.PlainText
        horizontalAlignment: Text.AlignLeft
        color: Tokens.textSecondary
        font.family: Tokens.fontFamily
        font.pixelSize: Tokens.textSmall
    }

    Rectangle {
        anchors.fill: parent
        anchors.margins: 1
        radius: Tokens.radiusL
        gradient: Gradient {
            GradientStop { position: 0; color: card.fade(Tokens.accent, 0.10) }
            GradientStop { position: 1; color: card.fade(Tokens.accent, 0) }
        }
    }
    Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.leftMargin: Tokens.spaceL
        anchors.rightMargin: Tokens.spaceL
        height: 1
        color: card.fade(Tokens.accentHi, 0.6)
    }
    Item {
        anchors.fill: parent
        anchors.margins: Tokens.spaceS

        Column {
            id: identity
            objectName: "unifiedIdentity"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            width: Tokens.spaceXL * 3 + 2 * Tokens.spaceM
            spacing: Tokens.spaceXS / 2
            ChannelLogo {
                bare: true   // real picon without a tile; the name tile stays
                anchors.horizontalCenter: parent.horizontalCenter
                width: Tokens.spaceM * 6
                height: Tokens.spaceS * 5
                name: card.channel.name || ""
                picon: card.channel.picon || ""
            }
            LineText {
                visible: card.channel.number > 0
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: card.ltr(card.channel.number || "")
                color: Tokens.accentHi
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightBold
            }
            LineText {
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: card.channel.name || qsTr("No channel")
                color: Tokens.textPrimary
                font.pixelSize: Tokens.textBody
                font.weight: Tokens.weightSemibold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
        }
        Rectangle {
            anchors.left: identity.right
            anchors.leftMargin: Tokens.spaceS
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Tokens.line
        }
        Column {
            id: epg
            objectName: "unifiedEpg"
            anchors.left: identity.right
            anchors.leftMargin: Tokens.spaceL
            anchors.right: status.left
            anchors.rightMargin: Tokens.spaceL
            anchors.verticalCenter: parent.verticalCenter
            spacing: Tokens.spaceXS / 2
            Item {
                width: parent.width
                height: nowHeading.implicitHeight
                Row {
                    anchors.left: parent.left
                    spacing: Tokens.spaceS
                    LineText { id: nowHeading; text: qsTr("Now"); color: Tokens.accentHi; font.weight: Tokens.weightSemibold }
                    LineText {
                        visible: card.timedProgramme
                        text: card.timedProgramme ? card.time(card.programme.start) + " \u2013 " + card.time(card.programme.end) : ""
                    }
                }
                LineText {
                    anchors.right: parent.right
                    visible: card.timedProgramme
                    text: card.timedProgramme ? qsTr("%1 min left").arg(card.ltr(Math.max(0, Math.ceil((card.programme.end - card.now) / 60)))) : ""
                    color: Tokens.live
                }
            }
            LineText {
                width: parent.width
                text: card.programme.title || qsTr("No programme info")
                color: Tokens.textPrimary
                font.pixelSize: Tokens.textSubtitle
                font.weight: Tokens.weightSemibold
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            ProgressLine {
                visible: card.timedProgramme
                width: parent.width
                value: card.timedProgramme ? (card.now - card.programme.start) / (card.programme.end - card.programme.start) : 0
                fill: Tokens.accentHi
            }
            Row {
                visible: !!card.nextProgramme.title
                width: parent.width
                spacing: Tokens.spaceS
                LineText { id: nextHeading; text: qsTr("Next"); color: Tokens.accentHi; font.weight: Tokens.weightSemibold }
                LineText { id: nextTime; text: card.numeric(card.nextProgramme.start) ? card.time(card.nextProgramme.start) : "" }
                LineText {
                    width: parent.width - nextHeading.width - nextTime.width - nextDuration.width - 3 * parent.spacing
                    text: card.nextProgramme.title || ""
                    color: Tokens.textPrimary
                    font.pixelSize: Tokens.textBody
                    elide: Text.ElideRight
                }
                LineText {
                    id: nextDuration
                    text: card.numeric(card.nextProgramme.start) && card.numeric(card.nextProgramme.end) && card.nextProgramme.end > card.nextProgramme.start
                          ? qsTr("%1 min").arg(card.ltr(Math.round((card.nextProgramme.end - card.nextProgramme.start) / 60))) : ""
                }
            }
        }
        Rectangle {
            anchors.right: status.left
            anchors.rightMargin: Tokens.spaceS
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 1
            color: Tokens.line
        }
        Column {
            id: status
            objectName: "unifiedStatus"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            width: Tokens.spaceXL * 9
            spacing: Tokens.spaceXS / 2
            Item {
                width: parent.width
                height: timeText.implicitHeight
                LineText {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: new Date(card.now * 1000).toLocaleDateString(Qt.locale(Language.code), "ddd d MMM")
                }
                LineText {
                    id: timeText
                    anchors.right: parent.right
                    text: card.time(card.now)
                    color: Tokens.textPrimary
                    font.pixelSize: Tokens.textLogo
                    font.weight: Tokens.weightSemibold
                }
            }
            Flow {
                width: parent.width
                spacing: Tokens.spaceXS / 2
                visible: card.pictureBadges.length > 0
                Repeater {
                    model: card.pictureBadges
                    delegate: Rectangle {
                        required property string modelData
                        width: badgeText.implicitWidth + 2 * Tokens.spaceS
                        height: badgeText.implicitHeight + Tokens.spaceXS
                        radius: Tokens.radiusS / 2
                        color: card.fade(Tokens.accent, 0.08)
                        border.width: 1
                        border.color: Tokens.line
                        LineText { id: badgeText; anchors.centerIn: parent; text: parent.modelData; color: Tokens.accentHi; font.weight: Tokens.weightSemibold }
                    }
                }
            }
            Item {
                visible: card.sourceText !== "" || card.hasErrors
                width: parent.width
                height: sourceLabel.implicitHeight
                LineText {
                    id: sourceLabel
                    anchors.left: parent.left
                    width: parent.width - (errorLabel.visible ? errorLabel.width + Tokens.spaceS : 0)
                    text: card.sourceText
                    color: Tokens.textPrimary
                    elide: Text.ElideRight
                }
                LineText {
                    id: errorLabel
                    anchors.right: parent.right
                    visible: card.hasErrors
                    text: qsTr("Errors %1").arg(card.ltr(card.numeric(card.info.ber) ? card.info.ber : ""))
                    color: Number(card.info.ber) > 0 ? Tokens.warn : Tokens.textSecondary
                }
            }
            LineText {
                visible: card.iptv && !!card.infobar.iptvChannel.accountName
                width: parent.width
                text: card.infobar.iptvChannel.accountName || ""
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
            }
            LineText {
                visible: card.iptv && ["playing", "stopped", "starting", "reconnecting"].includes(card.infobar.streamState)
                text: card.infobar.streamState === "playing" ? qsTr("Playing")
                    : card.infobar.streamState === "stopped" ? qsTr("Stopped")
                    : card.infobar.streamState === "reconnecting" ? qsTr("Reconnecting…") : qsTr("Starting…")
                color: card.infobar.streamState === "playing" ? Tokens.ok : Tokens.warn
            }
            Row {
                visible: card.hasSnr
                width: parent.width
                spacing: Tokens.spaceXS / 2
                LineText { width: Tokens.spaceXL * 2; text: qsTr("SNR") }
                ProgressLine {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: card.numeric(card.quality)
                    width: Tokens.spaceXL * 2
                    value: card.numeric(card.quality) ? Number(card.quality) / 100 : 0
                    fill: Tokens.accentHi
                }
                LineText {
                    width: parent.width - 4 * Tokens.spaceXL - 2 * parent.spacing
                    elide: Text.ElideRight
                    text: card.ltr((card.numeric(card.quality) ? Math.round(card.quality) + " %" : "")
                          + (card.numeric(card.quality) && card.numeric(card.snrDb) ? " \u00b7 " : "")
                          + (card.numeric(card.snrDb) ? Number(card.snrDb).toFixed(1) + " dB" : ""))
                    color: Tokens.textPrimary
                }
            }
            Row {
                visible: card.hasStrength
                width: parent.width
                spacing: Tokens.spaceXS / 2
                LineText { width: Tokens.spaceXL * 2; text: qsTr("Signal") }
                ProgressLine { anchors.verticalCenter: parent.verticalCenter; width: Tokens.spaceXL * 2; value: Number(card.info.strength || 0) / 100; fill: Tokens.accentHi }
                LineText { text: card.numeric(card.info.strength) ? card.ltr(Math.round(card.info.strength) + " %") : ""; color: Tokens.textPrimary }
            }

        }
    }
}
