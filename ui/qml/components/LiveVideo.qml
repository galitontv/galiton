import QtQuick
import QtMultimedia
import NoNameOS

// Live video under the whole UI, PC only: plays Backend.liveUrl. On the box
// Enigma2 draws the video itself and liveUrl stays empty. The old stream is
// always stopped before a new one opens (one connection at a time).
Item {
    id: live

    readonly property bool playing: player.playbackState === MediaPlayer.PlayingState
    // Text for the viewer when the channel cannot be shown, "" when all is well.
    property string problem: ""

    MediaPlayer {
        id: player
        videoOutput: video
        audioOutput: AudioOutput {}
        onErrorOccurred: (error, errorString) => {
            console.warn("Player error:", errorString)
            live.fail(error === MediaPlayer.FormatError
                      ? qsTr("This channel uses a format the PC cannot play.")
                      : qsTr("This channel cannot be played right now. Try again later or pick another channel."))
        }
        onMediaStatusChanged: {
            if (mediaStatus === MediaPlayer.BufferedMedia) {
                startTimer.stop()
                live.problem = ""
                console.info("Player: video started")
            } else if (mediaStatus === MediaPlayer.InvalidMedia) {
                live.fail(qsTr("This channel cannot be played right now. Try again later or pick another channel."))
            }
        }
    }

    VideoOutput {
        id: video
        anchors.fill: parent
        fillMode: VideoOutput.PreserveAspectCrop
        // Shared so the infobar can show HD/UHD and 16:9 from the real picture.
        onSourceRectChanged: Session.videoSize = Qt.size(sourceRect.width, sourceRect.height)
    }

    // A stream that sends nothing gets 15 seconds, then is closed.
    Timer {
        id: startTimer
        interval: 15000
        onTriggered: live.fail(qsTr("This channel is not responding. Try again later or pick another channel."))
    }

    function fail(text) {
        startTimer.stop()
        player.stop()   // closes the connection: no stream stays open in the background
        problem = text
    }

    function play(url) {
        player.stop()
        Session.videoSize = Qt.size(0, 0)
        problem = ""
        player.source = url
        if (url !== "") {
            // Never log the address: IPTV addresses can hold a login.
            console.info("Player: opening the stream for", Backend.channel(Backend.currentRef).name)
            startTimer.restart()
            player.play()
        } else {
            startTimer.stop()
        }
    }

    Connections {
        target: Backend
        function onCurrentChanged() { live.play(Backend.liveUrl) }
    }
    Component.onCompleted: play(Backend.liveUrl)
}
