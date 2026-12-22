pragma Singleton
import QtQuick
import NoNameOS

// Design tokens. Screens use these, never raw colors or sizes.
// Values come from the active skin (skins/<name>/theme.json); the second
// argument is the built-in fallback used when the skin leaves a value out.
QtObject {
    function v(group, key, fallback) {
        const g = Skin.tokens[group]
        return g && g[key] !== undefined ? g[key] : fallback
    }

    // Canvas: everything is designed at 1920x1080 and scaled to the real screen.
    readonly property int canvasWidth: 1920
    readonly property int canvasHeight: 1080
    readonly property int safeX: Math.round(canvasWidth * 0.05)   // 96
    readonly property int safeY: Math.round(canvasHeight * 0.05)  // 54

    // Colors
    readonly property color videoScrim: "#000000"   // neutral black video fade, independent of panel tint
    readonly property color background: v("colors", "background", "#07121a")
    readonly property color standby: v("colors", "standby", "#000000")   // the whole screen while the box sleeps
    readonly property color surface: v("colors", "surface", "#d6091620")
    readonly property color surfaceSolid: v("colors", "surfaceSolid", "#0f1f2b")
    readonly property color surface2: v("colors", "surface2", "#16293a")
    readonly property color line: v("colors", "line", "#1affffff")
    readonly property color textPrimary: v("colors", "textPrimary", "#f3f6f8")
    readonly property color textSecondary: v("colors", "textSecondary", "#a3b3bf")
    readonly property color accent: v("colors", "accent", "#2f7fd6")
    readonly property color accentHi: v("colors", "accentHi", "#7db8f3")
    // Profile icon colours ("profile" group of the skin, one per icon in Settings.profileIcons)
    function profileColor(icon) {
        return v("profile", icon, accentHi)
    }
    readonly property color live: v("colors", "live", "#f2b13d")
    readonly property color rec: v("colors", "rec", "#ef5a5a")
    readonly property color ok: v("colors", "ok", "#43c98f")
    // The notifications badge on Home (a white number on it stays readable)
    readonly property color alert: v("colors", "alert", "#d93a3a")
    readonly property color alertText: v("colors", "alertText", "#ffffff")
    readonly property color warn: v("colors", "warn", "#f2b13d")
    readonly property color focusRing: v("colors", "focusRing", "#f3f6f8")
    readonly property color focusGlow: v("colors", "focusGlow", "#4d7db8f3")
    // Channel logo tiles: the plate behind logos ("light plate" style), and the colours
    // a channel without a picon gets (picked from its name, so always the same one)
    readonly property color logoPlate: v("colors", "logoPlate", "#e8eef3")
    // ...and the see-through dark square ("On a dark square", Home's picon-on-the-left tiles)
    readonly property color logoDarkSquare: v("colors", "logoDarkSquare", "#4d000000")
    // "On a graphite card" (8 Dec): a neutral mid-tone where white and black logos both read (about 4.5:1)
    readonly property color logoCardTop: v("colors", "logoCardTop", "#7a828f")
    readonly property color logoCardMiddle: v("colors", "logoCardMiddle", "#5d6470")
    readonly property color logoCardBottom: v("colors", "logoCardBottom", "#434955")
    // "On a terracotta card" (8 Dec): Slate's picon card
    readonly property color logoTerraTop: v("colors", "logoTerraTop", "#92362c")
    readonly property color logoTerraMiddle: v("colors", "logoTerraMiddle", "#5c282a")
    readonly property color logoTerraBottom: v("colors", "logoTerraBottom", "#242b36")
    readonly property var logoColors: v("colors", "logoColors",
        ["#1d4f7a", "#2a6a5e", "#6a3d6e", "#7a4a26", "#3d4f8a", "#5e2f3f", "#2f5f7f", "#4f5f2a"])
    // Home's tiles, style D "Backlit" (owner, 30 Nov): a dark plate lit from below in the tile's colour.
    // homeBacklight: how strong the light is; homeBacklightLift: how much lighter than the tile's colour.
    // Which look Home's tiles use: "colour" (style B, the whole tile in its colour) or "backlit" (style D)
    readonly property string homeTileLook: v("cards", "homeLook", "colour")
    readonly property real homeColourLift: v("cards", "homeColourLift", 1.15)
    readonly property real homeBacklight: v("cards", "homeBacklight", 1.0)
    readonly property real homeBacklightLift: v("cards", "homeBacklightLift", 1.7)
    readonly property real homeCardEdge: v("cards", "homeEdge", 0.09)
    // Remote colour keys: the dots next to Red, Green, Yellow and Blue hints ("keys" group). Fixed colours by
    // default, not the theme's rec/ok/live/accent, so a warm theme does not turn the blue key peach.
    readonly property color keyRed: v("keys", "red", "#ef5a5a")
    readonly property color keyGreen: v("keys", "green", "#43c98f")
    readonly property color keyYellow: v("keys", "yellow", "#f2b13d")
    readonly property color keyBlue: v("keys", "blue", "#2f7fd6")
    // See-through colours, used with an opacity picked by each screen (withAlpha below):
    // sheen: light catching on tiles, app artwork and focus shine (white in dark themes);
    // track: empty tracks, switches that are off and choices not picked, on top of panels.
    readonly property color sheen: v("colors", "sheen", "#ffffff")
    // Home's "Dark" tiles (owner's reference, 22 Dec): top left to bottom right
    readonly property color tileDarkTop: v("colors", "tileDarkTop", "#313139")
    readonly property color tileDarkBottom: v("colors", "tileDarkBottom", "#19191c")
    readonly property color track: v("colors", "track", "#ffffff")
    function withAlpha(color, alpha) { return Qt.rgba(color.r, color.g, color.b, alpha) }
    readonly property color debugGuide: "#40ff4fa3"   // developer overlay only, not themeable
    // The store's details page: the drawn TV picture behind a style's preview (dusk over hills, our own
    // artwork, no programme). An illustration, so not themeable; the TV around it uses the theme's colours.
    readonly property var tvScene: ({
        skyTop: "#3f74b0", skyMiddle: "#86b2dc", skyGlow: "#f3d3a6", ground: "#9cc2e0",
        sunCore: "#fff6e0", sunHalo: "#ffe2b0", sunEdge: "#ffd28c",
        hillFar: "#7d9cbf", hillMiddle: "#5f84ab",
        waterTop: "#7fb0d8", waterBottom: "#b9d6ec", glint: "#fff3d6"
    })

    // Values of a style package (ui/styles/README.md): a skin may set them in theme.json ("values") under the
    // style's group ("infobar.slate": { "accent": "#e0523c" }); else the style's own fallback is used.
    function styleValue(group, key, fallback) { return v(group, key, fallback) }
    function styleColor(group, key, fallback) { return Qt.color(v(group, key, fallback)) }

    // Font
    readonly property string fontFamily: v("font", "family", "Readex Pro")
    readonly property int weightLight: v("font", "light", 300)
    readonly property int weightRegular: v("font", "regular", 400)
    readonly property int weightMedium: v("font", "medium", 500)
    readonly property int weightSemibold: v("font", "semibold", 600)
    readonly property int weightBold: v("font", "bold", 700)

    // Text sizes
    readonly property int textSmall: v("text", "small", 22)
    readonly property int textBody: v("text", "body", 24)
    readonly property int textLabel: v("text", "label", 28)
    readonly property int textSubtitle: v("text", "subtitle", 32)
    readonly property int textLogo: v("text", "logo", 34)
    readonly property int textTitle: v("text", "title", 48)
    readonly property int textHeading: v("text", "heading", 56)
    readonly property int textDisplay: v("text", "display", 76)

    // Spacing
    readonly property int spaceXS: v("space", "xs", 8)
    readonly property int spaceS: v("space", "s", 16)
    readonly property int spaceM: v("space", "m", 24)
    readonly property int spaceL: v("space", "l", 32)
    readonly property int spaceXL: v("space", "xl", 56)

    // Corner radius
    readonly property int radiusS: v("radius", "s", 12)
    readonly property int radiusM: v("radius", "m", 16)
    readonly property int radiusL: v("radius", "l", 24)
    readonly property int radiusPill: v("radius", "pill", 999)
    // Buttons, tabs and choice chips: 999 (default) = round ends; a smaller value gives them corners.
    readonly property int radiusButton: v("radius", "button", 999)
    function buttonRadius(height) { return Math.min(radiusButton, height / 2) }

    // Focus (lift-and-glow)
    readonly property real focusScale: v("focus", "scale", 1.07)
    readonly property int focusLift: v("focus", "lift", 6)
    readonly property int focusRingWidth: v("focus", "ringWidth", 5)
    readonly property int focusGlowSize: v("focus", "glow", 90)

    // Shade: how dark the layer over live TV is on screens that use the "dimmed" background
    // (ScreenFrame; the Apps page). 0 = no layer, 1 = live TV hidden.
    readonly property real liveDim: v("shade", "liveDim", 0.88)
    // How strong every shade over live TV is (the dimmed layer, the screens' side/bottom/top shades, the
    // channel list's side column, the Cinematic infobar's fade): 1 = as designed, below 1 lighter, above 1
    // darker (a light theme over dark pictures needs more). shade() applies it, never above fully covered.
    readonly property real shadeStrength: v("shade", "strength", 1.0)
    function shade(alpha) { return Math.min(1, alpha * shadeStrength) }

    // Motion
    readonly property int motionFast: v("motion", "fast", 150)
}
