import QtQuick
import NoNameOS

// Why the channel chosen last does not come, in words (bridge tuners.py). Main shows it under the clock: for a few
// seconds when the old picture goes on, else until another channel plays, so a black picture is never left unexplained.
QtObject {
    readonly property string text: {
        const p = Backend.tuneProblem, i = Backend.iptvPlaying
        if (i.state === "stopped" && i.why === "recording" && p.why === undefined)
            return TimerBook.own(i.name || qsTr("IPTV")) + "\n"
                 + (iptvRecords ? qsTr("Closed for a recording: your IPTV account has no connection left. You can watch satellite, cable or terrestrial channels.")
                                : qsTr("It was closed for a recording. Choose the channel again to watch it."))
        return p.why === undefined ? "" : (p.channel ? TimerBook.own(p.channel) + "\n" : "") + reason(p)
    }
    readonly property bool iptvRecords: TimerBook.all.some(t => TimerBook.isIptv(t.ref) && (t.state === "running" || t.state === "prepared"))
    function reason(p) {
        const recordings = p.recordings || []
        switch (p.why) {
        case "noTuner":
            return recordings.length === 1 ? qsTr("No free tuner: %1 is being recorded.").arg(TimerBook.own(recordings[0].channel || recordings[0].name))
                 : recordings.length > 1 ? qsTr("No free tuner: several recordings are running.")
                                         : qsTr("No free tuner for this channel right now.")
        case "notSetUp": return qsTr("No tuner of this box is set up for this channel.")
        case "gone": return qsTr("This channel is no longer on air here. A new channel search may help.")
        case "noData": return qsTr("This channel sends no picture right now.")
        default: return qsTr("No signal for this channel.")
        }
    }
}
