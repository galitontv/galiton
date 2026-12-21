# Modules

Every feature lives in its own folder here with a `manifest.json`. The on/off
screen and the store come later; the format is fixed from day one.

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | unique name, lowercase letters and digits, same as the folder |
| `version` | yes | module version, like `1.0.0` |
| `name` | yes | shown name: `{ "en": ..., "fr": ..., "ar": ... }` (English required) |
| `description` | no | one line, same language format as `name` |
| `type` | yes | `screen` (our own QML screen) or `handover` (Enigma2's own screen) |
| `entry` | for `screen` | QML file inside the module folder |
| `handover` | for `handover` | which Enigma2 screen to open: `teletext`, `cimenu`, `plugins`, ... |
| `icon` | no | icon name from `ui/assets/icons` |
| `enabledByDefault` | no | `true` if not given; the user can change it per profile |
| `pro` | no | `true` marks a Pro feature (not used yet) |
| `permissions` | no | list of what the module may do (`zap`, `network`, ...), checked later |

After adding a module folder, list its `manifest.json` in `ui/CMakeLists.txt`.
