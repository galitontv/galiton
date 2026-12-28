# Fixed commits of Enigma2 and the plugins our interface relies on (docs/DECISIONS.md "Enigma2 and its
# plugins pinned", 29 Nov 2026). OpenPLi's reporefs.conf asks for the newest commit of each at every
# build (SRCREV ??= AUTOREV); a plain value here wins over it. These are the commits on the Trio 4K's
# slot 2, tested on the TV 29 Nov 2026.
# To update: build with newer commits on a branch, run the checks and the owner's TV check, then change
# the lines here and commit. build/tools/check_image.py stops an image whose packages differ.
# One line per recipe: SRCREV:pn-<recipe> = "<full commit>"   (check_image.py reads this file)
SRCREV:pn-enigma2 = "91d32b5c2d4223e4b8f6410dac933bc04200c762"
SRCREV:pn-enigma2-plugin-extensions-openwebif = "49d09590b093d35fe09a4c31e8dffe960fdcda9d"
SRCREV:pn-enigma2-plugin-extensions-epgimport = "570360d96b7d5c8e6a61c971ede6ca9a60b6868d"
SRCREV:pn-enigma2-plugin-extensions-epgimport-sources = "19debe56f4ef1b47f07d2b3ec20c238a8bad0e47"
SRCREV:pn-enigma2-plugin-systemplugins-serviceapp = "947f62ed5c8bcce76e5353193ae2e04c327e6140"
SRCREV:pn-exteplayer3 = "e258b47863fae1d74dbd1d707c948ae4232fea64"
SRCREV:pn-enigma2-plugins = "dc2c19c7f4b59c0356eb1df5cd00ab831714b9d4"
# blindscan-s2 (OpenPLi, for the Trio's blind scan): its bitbucket repository was deactivated by Bitbucket
# (403, 8 Dec 2026), and AUTOREV stopped every build at parsing. Pinned to the commit all earlier images
# used; the source comes from the build server's download cache (sources/git2).
SRCREV:pn-blindscan-s2 = "632830aca27f22a412641998dee84319182d44e0"
# rtl-sdr (OpenPLi, plugin feed only, in no image): its server answered "502" now and then, and asking it for the
# newest commit stopped two of the r184 image builds at parsing (27 Dec 2026). Pinned to its newest commit.
SRCREV:pn-rtl-sdr = "797f8143266d983c56d8f35d2d442527529dd8a5"
# redsea (RDS decoder for the SDG Radio plugin, plugin feed only): its repository uses Git LFS and the
# build server has no git-lfs, so the fetch stopped (9 Dec 2026). The build does not need the LFS files.
SRC_URI:pn-redsea = "git://github.com/windytan/redsea.git;protocol=https;branch=master;lfs=0"
