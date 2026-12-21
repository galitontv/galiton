import QtQuick
import NoNameOS

// Uses the existing infobar signal sample; no extra polling or health requests.
Item {
    id: strip
    objectName: "slateTopStrip"
    required property var infobar
    function numeric(v) { return infobar.valid(v) && Number.isFinite(Number(v)) }
    readonly property var quality: numeric(infobar.info.snrPercent) ? infobar.info.snrPercent : infobar.tuner.quality
    readonly property var strength: infobar.info.strength
    readonly property string sourceText: infobar.iptv ? qsTr("IPTV") : infobar.tunerName() || infobar.info.source || ""
    Item {
        id: chip
        visible: strip.sourceText !== "" || strip.numeric(strip.quality) || strip.numeric(strip.strength)
        anchors.left:parent.left
        anchors.leftMargin:40
        y:30
        width:760
        height:90
        Image { anchors.fill:parent; source:"images/chip.png"; mirror:Language.rtl }
        Text {
            anchors.left:parent.left; anchors.leftMargin:64
            anchors.right:strip.infobar.iptv ? parent.right : metrics.left
            anchors.rightMargin:Tokens.spaceS
            y:18; height:44
            text:strip.infobar.iptv ? strip.sourceText + "  \u00b7  " + (strip.infobar.iptvChannel.accountName || "") : strip.sourceText
            textFormat:Text.PlainText
            horizontalAlignment:Text.AlignLeft
            verticalAlignment:Text.AlignVCenter
            elide:Text.ElideRight
            color:Tokens.styleColor("infobar.slate", "text", "#d0dae5")
            font.family:Tokens.fontFamily
            font.pixelSize:Tokens.textSmall
        }
        Row {
            id: metrics
            anchors.right:parent.right; anchors.rightMargin:44; y:18; height:44
            spacing:Tokens.spaceS
            visible:!strip.infobar.iptv
            Text {
                visible:strip.numeric(strip.quality)
                text:qsTr("SNR %1%").arg(strip.infobar.ltr(Math.round(strip.quality || 0)))
                color:Tokens.styleColor("infobar.slate", "green", "#58d68d")
                font.family:Tokens.fontFamily
                font.pixelSize:Tokens.textSmall
                height:44; verticalAlignment:Text.AlignVCenter
            }
            Text {
                visible:strip.numeric(strip.strength)
                text:qsTr("Signal %1%").arg(strip.infobar.ltr(Math.round(strip.strength || 0)))
                color:Tokens.styleColor("infobar.slate", "green", "#58d68d")
                font.family:Tokens.fontFamily
                font.pixelSize:Tokens.textSmall
                height:44; verticalAlignment:Text.AlignVCenter
            }
        }
    }
}
