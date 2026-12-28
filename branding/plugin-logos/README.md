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
| Extensions/BouquetMakerXtream/icons | (made by hand, 12 Dec) |  | GPL-2.0-or-later |
| Extensions/CacheFlush/plugin_hd.png | plugin.png | enigma2-plugin-extensions-cacheflush | GPL-2.0-or-later |
| Extensions/DreamExplorer/dreamexplorer_hd.png | dreamexplorer.png | enigma2-plugin-extensions-dreamexplorer | GPL (the plugin's own licence file; OpenPLi labels it Proprietary) |
| Extensions/EPGImport/plugin_hd.png | plugin.png | enigma2-plugin-extensions-epgimport | GPL-2.0-only |
| Extensions/EPGImportFilter/plugin_hd.png | plugin.png | enigma2-plugin-extensions-epgimportfilter | GPL-2.0-or-later |
| Extensions/EStalker/icons | (made by hand, 12 Dec) |  | GPL-2.0-or-later |
| Extensions/EnhancedMovieCenter/EnhancedMovieCenter_hd.png | EnhancedMovieCenter.png | enigma2-plugin-extensions-enhancedmoviecenter | GPL-2.0-or-later |
| Extensions/FileCommander/FileCommander_hd.png | FileCommander.png | enigma2-plugin-extensions-filecommander | GPL-2.0-or-later |
| Extensions/FullBackup/plugin_hd.png | plugin.png | enigma2-plugin-extensions-automatic-fullbackup | PD |
| Extensions/JediEPGXtream/icons | (made by hand, 12 Dec) |  | GPL-2.0-or-later |
| Extensions/ManagerAutofs/plugin_hd.png | plugin.png | enigma2-plugin-extensions-managerautofs | GPL-2.0-only |
| Extensions/MediaPlayer/MediaPlayer_hd.png | MediaPlayer.png | enigma2-plugin-extensions-mediaplayer | GPL-2.0-only |
| Extensions/MediaScanner/MediaScanner_hd.png | MediaScanner.png | enigma2-plugin-extensions-mediascanner | GPL-2.0-only |
| Extensions/NewsReader/plugin_hd.png | plugin.png | enigma2-plugin-extensions-newsreader | GPL-2.0-or-later |
| Extensions/OpenWebif/openwebif_hd.png | openwebif.png | enigma2-plugin-extensions-openwebif | GPL-2.0-only |
| Extensions/OpenWebif/openwebifhd_hd.png | openwebifhd.png | enigma2-plugin-extensions-openwebif | GPL-2.0-only |
| Extensions/PicturePlayer/pictureplayer_hd.png | pictureplayer.png | enigma2-plugin-extensions-pictureplayer | GPL-2.0-only |
| Extensions/SDGRadio/sdgradio_hd.png | sdgradio.png | enigma2-plugin-extensions-sdgradio | PD |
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
| Extensions/XStreamity/icons | (made by hand, 12 Dec) |  | GPL-2.0-or-later |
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

## Tile pack (`tiles/`, 22 Dec 2026; DECISIONS "Plugin tile pictures: one pack")

Two pictures per plugin, named by the plugin's folder on the box in small letters, installed in
`/usr/share/nonameos/plugin-tiles`: `full/<folder>.jpg` (the finished tile) and `logo/<folder>.png` (the logo
alone, see-through), both 640 x 360, and `glow.json` with each plugin's glow colour. Made by
`python build/tools/plugin_tiles.py` from the approved pictures in `../plugin-tiles/newlook`; do not edit them
here. The package build runs `check-tiles.py` and stops on anything else.

| Plugin folder | Picture | Licence |
|---|---|---|
| audiosync | our own drawing (the plugin's own logo is non-commercial and is not used) | GPL-2.0-or-later |
| autobackup | the plugin's own logo, enlarged, lettering typed again, on our background | GPL-2.0-or-later |
| dreamexplorer | full tile: the plugin's own picture, enlarged, name typed again; logo: our own drawing (an eye) | full: GPL (see the table above); logo: GPL-2.0-or-later |
| epgimport | the plugin's own logo, enlarged, on our background | GPL-2.0-only |
| mediaplayer | the plugin's own logo, enlarged, on our background | GPL-2.0-only |
| mediascanner | the plugin's own logo, enlarged, on our background | GPL-2.0-only |
| openwebif | the plugin's own logo, enlarged, on our background | GPL-2.0-only |
| pictureplayer | redrawn after the plugin's own logo, on our background | GPL-2.0-only |
| autoshutdown | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| backupsuite | the plugin's own logo, enlarged, lettering typed again, on our background | GPL-3.0-only |
| bouquetmakerxtream | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| cacheflush | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| enhancedmoviecenter | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| epgimportfilter | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| estalker | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| filecommander | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| freechannels | the plugin's own logo, enlarged, on our background | GPL-3.0-only |
| jediepgxtream | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| newsreader | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| serienrecorder | the plugin's own logo, enlarged, on our background | PD |
| simpleumount | the plugin's own logo, enlarged, name added, on our background | GPL-2.0-or-later |
| streaminterface | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| subssupport | the plugin's own logo, enlarged, name added, on our background | GPL-2.0-only |
| vcs | the plugin's own logo, enlarged, name added, on our background | PD |
| xstreamity | the plugin's own logo, enlarged, on our background | GPL-2.0-or-later |
| sdgradio | the plugin's own picture, enlarged; no logo-only copy | PD |

Our own drawings, with the plugin's name in plain letters (GPL-2.0-or-later; made by
`../plugin-tiles/part2`). No other project's or company's logo is in them:

addstreamurl, autobouquets, autobouquetsmaker, automaticcleanup, automaticvolumeadjustment, autotimer,
bhtunerserver, birthdayreminder, blindscan, bonjour, btdevicesmanager, cablescan, commoninterfaceassignment,
crossepg, cutlisteditor, defaultservicesscanner, devicemanager, diseqctester, dlnabrowser, dlnaserver,
dreamirc, dyndns, e2embyclient, eibox, emailclient, epgrefresh, epgsearch, fastscan, filebrowser, fstabeditor,
ftpbrowser, fullbackup, graphmultiepg, growlee, hdmicec, hdmitest, hotplug, hrtunerproxy, httpproxy,
logomanager, m3uiptv, managerautofs, merlinmusicplayer, misplslcnscan, mountmanager, moviecut, moviemanager,
movieretitle, movietagger, mphelp, ncidclient, netcaster, networkbrowser, nfsserver, orfteletext,
osdpositionsetup, partnerbox, positionersetup, ppanel, radiotimesemulator, reconstructapsc, refreshbouquet,
remotechannelstreamconverter, remotecontrolchannel, satelliteequipmentcontrol, satfinder, satipclient,
satipserver, satscan, serviceapp, servicemp3, setpicon, shootyourscreen, signalfinder, socketmmi,
sundtekcontrolcenter, svdrp, systemtools, tageditor, terrestrialbouquet, terrestrialscan, transcodingsetup,
tssateditor, tuxtxt, usbformatwizard, videoclippingsetup, videoenhancement, videomode, videotune, vlcplayer,
vps, wakeonlan, webcamviewer, webinterface, wirelesslan, xpower
