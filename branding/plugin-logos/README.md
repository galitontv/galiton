# Sharp plugin logos (package `nonameos-plugin-logos`)

High-resolution copies of the logos of Enigma2 plugins that come with the Galiton image. Each file
`<plugin folder>/<icon>_hd.png` is the plugin's own logo, enlarged 4x on the PC with the Real-ESRGAN
upscaler (model `realesrgan-x4plus-anime`), then resized to 400 px wide and reduced to 256 colours.
Each was checked by eye against the original. The Galiton UI shows it on Home and My apps; Enigma2 keeps
using the original file. (DECISIONS "Sharp plugin logos", 12 Dec 2026.)

<!-- table: written by build/tools/plugin_logos.py -->
| File | Made from | Package | Licence |
|---|---|---|---|
| Extensions/AutoBackup/plugin_hd.png | (made by hand, 12 Dec) | enigma2-plugin-extensions-autobackup | GPL-2.0-or-later |
| Extensions/BackupSuite/plugin_hd.png | plugin.png | enigma2-plugin-extensions-backupsuite | GPL-3.0-only |
| Extensions/CacheFlush/plugin_hd.png | plugin.png | enigma2-plugin-extensions-cacheflush | GPL-2.0-or-later |
| Extensions/DreamExplorer/dreamexplorer_hd.png | dreamexplorer.png | enigma2-plugin-extensions-dreamexplorer | GPL (the plugin's own licence file; OpenPLi labels it Proprietary) |
| Extensions/EPGImport/plugin_hd.png | plugin.png | enigma2-plugin-extensions-epgimport | GPL-2.0-only |
| Extensions/EPGImportFilter/plugin_hd.png | plugin.png | enigma2-plugin-extensions-epgimportfilter | GPL-2.0-or-later |
| Extensions/EnhancedMovieCenter/EnhancedMovieCenter_hd.png | EnhancedMovieCenter.png | enigma2-plugin-extensions-enhancedmoviecenter | GPL-2.0-or-later |
| Extensions/FileCommander/FileCommander_hd.png | FileCommander.png | enigma2-plugin-extensions-filecommander | GPL-2.0-or-later |
| Extensions/FullBackup/plugin_hd.png | plugin.png | enigma2-plugin-extensions-automatic-fullbackup | PD |
| Extensions/ManagerAutofs/plugin_hd.png | plugin.png | enigma2-plugin-extensions-managerautofs | GPL-2.0-only |
| Extensions/MediaPlayer/MediaPlayer_hd.png | MediaPlayer.png | enigma2-plugin-extensions-mediaplayer | GPL-2.0-only |
| Extensions/MediaScanner/MediaScanner_hd.png | MediaScanner.png | enigma2-plugin-extensions-mediascanner | GPL-2.0-only |
| Extensions/NewsReader/plugin_hd.png | plugin.png | enigma2-plugin-extensions-newsreader | GPL-2.0-or-later |
| Extensions/OpenWebif/openwebif_hd.png | openwebif.png | enigma2-plugin-extensions-openwebif | GPL-2.0-only |
| Extensions/OpenWebif/openwebifhd_hd.png | openwebifhd.png | enigma2-plugin-extensions-openwebif | GPL-2.0-only |
| Extensions/PicturePlayer/pictureplayer_hd.png | pictureplayer.png | enigma2-plugin-extensions-pictureplayer | GPL-2.0-only |
| Extensions/SDGRadio/sdgradio_hd.png | sdgradio.png | enigma2-plugin-extensions-sdgradio | PD |
| Extensions/SetPicon/setpicon_hd.png | setpicon.png | enigma2-plugin-extensions-setpicon | GPL-2.0-or-later |
| Extensions/ShootYourScreen/shootyourscreen_hd.png | shootyourscreen.png | enigma2-plugin-extensions-shootyourscreen | GPL-2.0-or-later |
| Extensions/SimpleUmount/simpleumount_hd.png | simpleumount.png | enigma2-plugin-extensions-simpleumount | GPL-2.0-or-later |
| Extensions/StreamInterface/stream_hd.png | stream.png | enigma2-plugin-extensions-streaminterface | GPL-2.0-or-later |
| Extensions/SubsSupport/ss_dwn_FHD_hd.png | ss_dwn_FHD.png | enigma2-plugin-extensions-subssupport | GPL-2.0-only |
| Extensions/SubsSupport/ss_dwn_HD_hd.png | ss_dwn_HD.png | enigma2-plugin-extensions-subssupport | GPL-2.0-only |
| Extensions/SubsSupport/ss_ply_FHD_hd.png | ss_ply_FHD.png | enigma2-plugin-extensions-subssupport | GPL-2.0-only |
| Extensions/SubsSupport/ss_ply_HD_hd.png | ss_ply_HD.png | enigma2-plugin-extensions-subssupport | GPL-2.0-only |
| Extensions/SubsSupport/ss_set_FHD_hd.png | ss_set_FHD.png | enigma2-plugin-extensions-subssupport | GPL-2.0-only |
| Extensions/SubsSupport/ss_set_HD_hd.png | ss_set_HD.png | enigma2-plugin-extensions-subssupport | GPL-2.0-only |
| Extensions/VCS/vcs_hd.png | vcs.png | enigma2-plugin-extensions-vcs | PD |
| Extensions/XPower/plugin_hd.png | plugin.png | enigma2-plugin-extensions-xpower | GPL-2.0-or-later |
| Extensions/serienrecorder/plugin_hd.png | plugin.png | enigma2-plugin-extensions-serienrecorder | PD |
| SystemPlugins/AutoShutDown/autoshutdown_hd.png | autoshutdown.png | enigma2-plugin-systemplugins-autoshutdown | GPL-2.0-or-later |
<!-- end of table -->

Not made, on purpose: logos that are another organisation's brand (for example the Bluetooth plugin's
logo with the Bluetooth symbol) keep their own picture (legal rule); the list is `exclude.txt`.

Every plugin, automatically (owner, 14 Dec): `python build/tools/push.py`, then
`python build/tools/plugin_logos.py` finds the logo of every plugin in the images and plugin feeds on the
build server, makes the missing sharp copies the same way and rewrites the table above. The owner looks at
the contact sheet it writes and names any brand logo, which goes into `exclude.txt` (and its file is
deleted). Then raise PV in the recipe. Only logos of plugins with an open licence are copied (the package's
label, or the plugin's own licence file when OpenPLi labels it Proprietary); non-commercial ones (Creative
Commons BY-NC-SA, for example AutoTimer and AudioSync) keep their own logo. `plugin_feed.py` stops when a
plugin of the feed may have a sharp copy and has none.
