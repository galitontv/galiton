import QtQuick
import NoNameOS

// Plain words for the IPTV app: the box's short reasons ("server name not found", "not UI owner"...)
// turned into sentences a viewer understands, and the refresh steps. The box's reasons never hold a
// login or a link (bridge iptv_api.py), so an unknown one may be shown as it is.
QtObject {
    function ltr(text) { return "⁦" + text + "⁩" }   // addresses, numbers and times stay left to right

    function errorText(error) {
        const e = error || ""
        if (e === "not UI owner")
            return qsTr("Accounts can be changed only on the box itself, with its remote.")
        if (e === "busy")
            return qsTr("The box is busy with another list. Try again when it has finished.")
        if (e === "no answer")
            return qsTr("The box did not answer. Check the connection and try again.")
        if (e.startsWith("provider says: ")) {
            const status = e.substring(15)
            if (status.toLowerCase() === "expired")
                return qsTr("Your provider says this account has expired.")
            if (status.toLowerCase() === "not signed in")
                return qsTr("The provider did not accept the user name or password.")
            return qsTr("Your provider says: %1.").arg(status)
        }
        if (e.indexOf("server name not found") >= 0)
            return qsTr("The server name was not found. Check the server address and the box's internet connection.")
        if (e === "certificate refused")
            return qsTr("The provider's certificate was refused. If you trust this provider, turn on \"Accept the certificate as it is\" (Green).")
        if (e.startsWith("connection failed"))
            return qsTr("Could not connect to the server. Check the address and the box's internet connection.")
        if (e.startsWith("server answered ")) {
            const code = e.substring(16)
            if (code === "401" || code === "403")
                return qsTr("The server refused the login. Check the user name and password.")
            if (code === "404")
                return qsTr("The server does not know this address. Check the link.")
            return qsTr("The server answered with an error (%1). Try again later.").arg(ltr(code))
        }
        if (e === "took too long")
            return qsTr("The server took too long to answer. Try again later.")
        if (e.startsWith("download broke off"))
            return qsTr("The download broke off. Try again.")
        if (e === "server answer is not JSON")
            return qsTr("The server's answer is not an Xtream list. Check the server address.")
        if (e.indexOf("links to the box itself") >= 0)
            return qsTr("Addresses of the box itself cannot be used.")
        if (e.indexOf("only http or https") >= 0 || e.indexOf("bad link") >= 0)
            return qsTr("The link is not valid. It must start with http:// or https://.")
        if (e === "file not found")
            return qsTr("The list file was not found. Check the USB stick or HDD.")
        if (e === "file must be on USB or HDD")
            return qsTr("The list file must be on a USB stick or HDD.")
        if (e === "list too large" || e === "answer too large" || e === "file too large")
            return qsTr("The list is too large (more than 50 MB).")
        if (e === "line too long")
            return qsTr("This list is damaged: one of its lines is far too long. Check the link or the file, or ask your provider.")
        if (e.startsWith("list too large for the box memory"))
            return qsTr("This list is too large for the box's memory.")
        if (e === "too many accounts")
            return qsTr("The box holds up to 20 accounts. Remove one first.")
        if (e === "account already there")
            return qsTr("This account is already on the box.")
        if (e === "name missing" || e === "account name missing")
            return qsTr("Give the account a name.")
        if (e === "server missing")
            return qsTr("Enter the server address.")
        if (e === "username missing" || e === "password missing" || e === "user and password needed")
            return qsTr("Enter the user name and the password.")
        if (e === "source missing" || e === "M3U link or file needed")
            return qsTr("Enter the M3U link or the file.")
        if (e === "recording now")
            return qsTr("A channel of this account is being recorded. Stop the recording first, in Timers.")
        if (e === "no such account")
            return qsTr("This account is no longer on the box.")
        if (e === "storage problem")
            return qsTr("The box could not save the list. Check its free space.")
        return qsTr("Something went wrong (%1). Try again.").arg(e)
    }

    // Why a channel did not play (the box's short reasons, bridge iptv_play.py)
    function playErrorText(error) {
        const e = error || ""
        if (e === "not available")
            return qsTr("Watching IPTV is not available on this box yet. It comes with a software update.")
        if (e === "not UI owner")
            return qsTr("IPTV channels play only on the box itself, with its remote.")
        if (e === "connection limit for this account")
            return qsTr("Your provider allows no more connections for this account right now. Stop watching it on another device and try again.")
        if (e === "account expired" || e.toLowerCase() === "provider says: expired")
            return qsTr("Your provider says this account has expired.")
        if (e === "not started")
            return qsTr("This channel did not start. Its link may not work right now: try again later or pick another channel.")
        if (e === "recording")
            return qsTr("A recording uses the connection of your IPTV account.")
        if (e === "stream ended")
            return qsTr("This channel stopped: the provider ended the stream. Try again or pick another channel.")
        if (e === "the stream could not be started")
            return qsTr("This channel could not be started. The provider may be busy: try again or pick another channel.")
        if (e === "no such channel")
            return qsTr("This channel is no longer in the list. Refresh the account in Apps › IPTV.")
        return errorText(e)
    }

    function stageText(stage) {
        switch (stage) {
        case "download": return qsTr("Downloading the list…")
        case "channels": return qsTr("Downloading the channels…")
        case "store": return qsTr("Saving the channels…")
        case "guide": return qsTr("Reading the guide…")
        case "stopping": return qsTr("Stopping: it took too long…")
        default: return qsTr("Starting…")
        }
    }
    readonly property var stages: ["start", "download", "channels", "store", "guide"]

    // "Today 21:05" or "23/11 21:05" (left to right in every language)
    function whenText(seconds) {
        const d = new Date(seconds * 1000)
        const today = new Date()
        const time = Qt.formatTime(d, "hh:mm")
        if (d.toDateString() === today.toDateString())
            return qsTr("today %1").arg(ltr(time))
        return ltr(Qt.formatDateTime(d, "dd/MM hh:mm"))
    }

    function groupName(name) {
        return name === "" ? qsTr("Other") : name
    }
}
