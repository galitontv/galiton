pragma Singleton
import QtQuick

// Drawn icons (AppIcon, SettingsIcon), each kind, colour and size drawn once per run and kept as a
// small picture (owner, 14 Dec: on the Zero 4K every screen drew its 20-35 icons again at each
// opening, so they came up to 1.3 s after the screen). The pictures are a few KB each and stay in
// memory while the UI runs; nothing is written to disk.
QtObject {
    property var pictures: ({})
    function get(key) { return pictures[key] || "" }
    function put(key, url) {
        if (key !== "" && url && url.startsWith("data:image/png"))
            pictures[key] = url
    }
}
