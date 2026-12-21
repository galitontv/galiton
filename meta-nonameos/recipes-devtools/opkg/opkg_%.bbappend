# Signed feed (docs/DECISIONS.md): the box's opkg checks GPG signatures and SHA-256 checksums, and
# downloads with curl so HTTPS certificates are checked (ssl_ca_file: the public list).
# SECURITY-CRITICAL (update path): needs human review.
# Box only: the image build's own opkg (native) installs from the build's own folders.
PACKAGECONFIG:append:class-target = " gpg sha256 curl ssl-curl"

# Our patch: never use a package list that failed its signature check (update keeps none, and a
# forced reinstall checks the list like a normal install). Applies to every opkg variant, so the
# build server's test opkg (build/tools/test_signed_feed.py) runs the same code as the box.
FILESEXTRAPATHS:prepend := "${THISDIR}/opkg:"
SRC_URI += "file://0001-nonameos-refuse-unverified-package-lists.patch"
# Newer than OpenPLi's r0, so the patched opkg is clearly a different build.
PR = "r1"
