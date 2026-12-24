# Galiton

Galiton is a modern TV interface (Qt 6 / QML) on top of OpenPLi Enigma2, distributed as a complete image for ARM satellite receivers. Enigma2 still does the tuning, recording and video decoding; Galiton draws the screens and talks to Enigma2 through a small plugin.

Website and downloads: https://www.galiton.tv

Boxes for beta 1, tested by us: Vu+ Zero 4K (`vuzero4k`), GigaBlue UHD Trio 4K (`gbtrio4k`). Tested by the community: Novaler Multibox 4K Pro (`multiboxpro`), Novaler Multibox 4K SE (`multiboxse`), Vu+ Solo 4K (`vusolo4k`), Vu+ Duo 4K SE (`vuduo4kse`), Vu+ Ultimo 4K (`vuultimo4k`), Octagon SF8008 (`sf8008`). Built the same way but never tested on a real box: GigaBlue UHD Trio 4K Pro (made by the `gbtrio4k` build), Octagon SF8008 Mini (`sf8008m`), Uclan Ustym 4K Pro (`ustym4kpro`), Vu+ Uno 4K SE (`vuuno4kse`).

## What is in this repository

| Folder | What it is |
|---|---|
| `ui/` | the interface program (C++ and QML) |
| `bridge/NoNameOSBridge/` | the Enigma2 plugin the interface talks to (Python) |
| `meta-nonameos/` | the OpenEmbedded layer that adds Galiton to an OpenPLi image |
| `branding/` | the product name, logo and start-up pictures |
| `build/` | the build script, the pinned versions and the box list |

`NoNameOS` in file and package names is the project's working name.

## Built on (pinned versions)

The image is built from OpenPLi's build system and Qt 6's layer at these exact commits. Enigma2 and its plugins come with OpenPLi at the commits in `meta-nonameos/conf/nonameos-srcrevs.inc`; Galiton does not change them.

| Project | Where | Commit |
|---|---|---|
| openpli-oe-core | https://github.com/OpenPLi/openpli-oe-core.git (branch `scarthgap`) | `3256ee6f239a89e57d24153e06361643bd5d3441` |
| meta-qt6 | https://code.qt.io/yocto/meta-qt6.git (branch `6.12`) | `3d9da06dce7e00c5a419e870234a86bddf991bab` |

## Building an image

On an Ubuntu 24.04 machine prepared for OpenPLi builds (see OpenPLi's own instructions):

1. Clone `openpli-oe-core` to `/build/openpli-oe-core` and `meta-qt6` to `/build/layers/meta-qt6`, each at the commit above, then `MACHINE=<box> make init` in `/build/openpli-oe-core`.
2. Put this repository at `/build/nonameos`.
3. Run `/build/nonameos/build/build.sh <box>` (never plain `make`: the script adds our layer and Qt 6 and checks the pinned versions).

The image is in `/build/openpli-oe-core/build/tmp/deploy/images/<box>/`. Software update in an image built this way follows the Galiton feed (`feed.galiton.tv`) and only accepts packages signed with the Galiton release key; change `meta-nonameos/conf/layer.conf` to use your own feed and key.

## Licences

- Our own code (interface, bridge, image layer, build script): **GPL-2.0-or-later** (`LICENSE`), with one extra permission: modules and skins that work only through the interface's documented module interface may use any licence.
- The Broadcom graphics connector (`meta-nonameos/recipes-qt/qt6-eglfs-broadcom`, from Qt and OpenPLi): LGPL-3.0-only, as its files say.
- The name and logo "Galiton" are not covered by the code licence: see `TRADEMARKS.md`.
- Third-party parts keep their own licences; each box lists them in Settings > Help & about > Licenses. The sources of the GPL and LGPL parts are the upstream projects at the pinned commits above; we also keep the exact source archives used for each published image and send them on request.

No softcam, IPTV channel list or picon pack is part of this image or its feed. Users bring their own subscriptions, accounts and channel logos.
