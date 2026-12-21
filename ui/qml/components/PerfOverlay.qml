import QtQuick
import NoNameOS

// Developer performance meter on screen (F10 on the PC; bridge/tools/tv_perf.py on the box).
// Values of the last second, from PerfMeter (src/logging/PerfMeter.cpp). Graphics memory is counted
// from the screen size only: the box's graphics driver does not report what its textures use.
Rectangle {
    id: overlay

    readonly property var s: PerfMeter.stats

    visible: PerfMeter.shown
    width: column.implicitWidth + 2 * Tokens.spaceM
    height: column.implicitHeight + 2 * Tokens.spaceS
    radius: Tokens.radiusM
    color: Tokens.surfaceSolid
    border.color: Tokens.debugGuide
    border.width: 2

    Column {
        id: column
        anchors.centerIn: parent
        spacing: Tokens.spaceXS

        component Line: Text {
            anchors.left: parent.left   // the right side in Arabic
            color: Tokens.textPrimary
            font.family: Tokens.fontFamily
            font.pixelSize: Tokens.textSmall
        }

        Line {
            text: qsTr("Performance (developer)")
            color: Tokens.textSecondary
        }
        Line {
            text: qsTr("%1 fps while drawing · slowest %2 ms · %3 slow").arg(overlay.s.fps || 0)
                  .arg(overlay.s.worstMs || 0).arg(overlay.s.slow || 0)
            color: (overlay.s.slow || 0) > 0 ? Tokens.warn : Tokens.textPrimary
        }
        Line {
            text: qsTr("Drawing work %1 ms · drawn at %2 · %3 Hz").arg(overlay.s.workMs || "0")
                  .arg(overlay.s.drawSize || "").arg(overlay.s.hz || 0)
        }
        Line {
            text: qsTr("UI memory %1 MB (peak %2) · free %3 MB").arg(overlay.s.uiMb || 0)
                  .arg(overlay.s.peakMb || 0).arg(overlay.s.freeMb || 0)
        }
        Line {
            text: qsTr("Screen buffer %1 MB · textures not counted").arg(overlay.s.bufferMb || "0")
        }
    }
}
