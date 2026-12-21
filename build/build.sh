#!/bin/bash
# NoNameOS image build, run on the build server.
# Usage: build.sh <machine> [bitbake targets...]  e.g. build.sh <machine>      or  build.sh <machine> qtbase qtdeclarative
# Machines: build/boxes.txt
# Always use this script instead of plain "make": it adds our layers to OpenPLi's layer list.
set -e

MACHINE="$1"
TARGET="${2:-image}"
shift || true
OE=/build/openpli-oe-core
LAYERS=/build/layers
NONAMEOS=/build/nonameos
HERE="$(cd "$(dirname "$0")" && pwd)"

if ! grep -qE "^${MACHINE}([[:space:]]|$)" "$HERE/boxes.txt"; then
	echo "Unknown box '$MACHINE'. Boxes: $(grep -oE '^[a-z0-9]+' "$HERE/boxes.txt" | tr '\n' ' ')"
	exit 1
fi

# Only build the pinned versions (build/pins.txt). PINS=ignore skips this while testing an update.
if [ "$PINS" != "ignore" ]; then
	while read -r name dir commit; do
		case "$name" in ''|\#*) continue;; esac
		have=$(git -C "$dir" rev-parse HEAD)
		if [ "$have" != "$commit" ]; then
			echo "$name is at $have, but build/pins.txt says $commit. Stopping (PINS=ignore to test an update)."
			exit 1
		fi
		if [ -n "$(git -C "$dir" status --porcelain --ignore-submodules=dirty | grep -v '^?? build/')" ]; then
			echo "$name has local changes in $dir. Our changes belong in meta-nonameos. Stopping."
			exit 1
		fi
	done < "$HERE/pins.txt"
fi

# Bitbake's sandboxes are allowed only for this Python copy (see docs/BUILD.md)
export PATH=/build/tools/bin:$PATH
export MACHINE

# TEST_IMAGE=1: the owner's own test image, with Software update and the test feed address (bug 4).
# Without it (the forum beta) both are left out. The file lives only for this build.
# The test feed's address is kept outside the repo, in a private file on this server (one line,
# https://...): the R2 test bucket, in this box's own folder (<address>/<machine>,
# build/tools/r2_upload.py --box). NONAMEOS_FEED_URL_FILE overrides the file, used as written.
# The LAN test feed and its test CA were removed on 10 Dec: every image trusts the box's public
# certificate list for the feed; the feed signature stays the real protection.
# SECURITY-CRITICAL (update path): needs human review.
TESTINC="$NONAMEOS/meta-nonameos/conf/nonameos-test-image.inc"
rm -f "$TESTINC"
if [ "$TEST_IMAGE" = "1" ]; then
	if [ -n "$NONAMEOS_FEED_URL_FILE" ]; then
		FEEDURL=$(head -n 1 "$NONAMEOS_FEED_URL_FILE" 2>/dev/null | tr -d '[:space:]')
		FEEDURL_FILE="$NONAMEOS_FEED_URL_FILE"
	else
		FEEDURL_FILE=/build/nonameos-local/r2-test-feed-url
		FEEDURL=$(head -n 1 "$FEEDURL_FILE" 2>/dev/null | tr -d '[:space:]')
		[ -n "$FEEDURL" ] && FEEDURL="${FEEDURL%/}/$MACHINE"
	fi
	if ! printf '%s' "$FEEDURL" | grep -qE '^https://[A-Za-z0-9.:-]+(/[A-Za-z0-9._/-]*)?$'; then
		echo "Test image: no test feed address. Put one line https://<feed>:<port> in $FEEDURL_FILE. Stopping."
		exit 1
	fi
	# The test image trusts the TEST key (layer.conf NONAMEOS_FEED_KEY_FPR), never the release key.
	printf 'NONAMEOS_SOFTWARE_UPDATE = "1"\nNONAMEOS_TEST_SCREENS = "1"\nNONAMEOS_FEED_URL = "%s"\nNONAMEOS_TEST_IMAGE = "1"\nNONAMEOS_IMAGE_KEY_FPR = "${NONAMEOS_FEED_KEY_FPR}"\nNONAMEOS_IMAGE_KEY_FILE = "nonameos-feed-test.asc"\n' \
		"$FEEDURL" > "$TESTINC"
	trap 'rm -f "$TESTINC"' EXIT
	echo "Test image: Software update, test screens, the TEST key and the test feed address (from $FEEDURL_FILE) are included."
fi

cd "$OE"
# OpenPLi's own layer list, without Qt 5 (its recipes have the same names as Qt 6's and would win), plus ours
OPENPLI_LAYERS=$(make -s -f Makefile -f <(printf 'print-layers:\n\t@echo $(BBLAYERS)\n') print-layers)
export BBLAYERS="$(echo $OPENPLI_LAYERS | tr ' ' '\n' | grep -v '/meta-qt5$' | tr '\n' ' ') $LAYERS/meta-qt6 $NONAMEOS/meta-nonameos"

if [ "$TARGET" = "image" ]; then
	make image
	# Image safety: stop when the image lacks the bridge, the IPTV players or (ARM) our interface
	# The image keeps its own copy of the package list (openpli-enigma2-image.bbappend): some machines'
	# image steps delete the usual one.
	IMG="$OE/build/tmp/deploy/images/$MACHINE"
	MANIFEST="$IMG/nonameos/openpli-enigma2-homebuild-$MACHINE.manifest"
	[ -e "$MANIFEST" ] || MANIFEST="$IMG/openpli-enigma2-homebuild-$MACHINE.manifest"
	# SECURITY-CRITICAL (no test key in public images): needs human review. The public source copy has no
	# build/tools folder (owner, 11 Dec), so its builds skip these checks; our build server always has
	# it (push.py copies all of build/). A tools folder with a check missing still stops the build.
	if [ -d "$HERE/tools" ]; then
		python3 "$HERE/tools/check_image.py" "$MANIFEST"
		# No empty libraries or programs (a power cut once left Qt plugins empty in a package)
		bash "$HERE/tools/check_empty.sh" "$MANIFEST" "$OE/build/tmp/deploy/ipk"
		# No softcam file in any package or in the finished image (audit F14; names: check_image.py)
		python3 "$HERE/tools/check_content.py" "$MANIFEST" "$OE/build/tmp/deploy/ipk" "$IMG/openpli-enigma2-homebuild-$MACHINE.ext4"
	else
		echo "No build/tools folder (public source copy): Galiton's own image checks are skipped."
	fi
else
	make init >/dev/null
	. build/env.source
	cd build
	bitbake "$@"
fi
