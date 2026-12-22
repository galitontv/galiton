# NoNameOS parts in the OpenPLi image. The UI goes on ARM boxes.
IMAGE_INSTALL:append = " nonameos-branding enigma2-plugin-extensions-nonameosbridge nonameos-plugin-logos"
# Guide data: OpenPLi's own EPG Import plugin (GPL-2.0) and its public Rytec source list (GPL-2.0).
# Users choose their sources; nothing is enabled by default.
IMAGE_INSTALL:append = " enigma2-plugin-extensions-epgimport enigma2-plugin-extensions-epgimport-sources"
IMAGE_INSTALL:append:arm = " nonameos-ui"
# IPTV playback (bridge plays streams as type 5002): OpenPLi's ServiceApp (GPL-2.0) with exteplayer3
# (GPL-2.0). Missing until 24 Nov: every IPTV channel said "could not be started" on the box.
IMAGE_INSTALL:append = " enigma2-plugin-systemplugins-serviceapp exteplayer3"
# Zero 4K: no Vu+ Bluetooth Setup plugin (owner 2026-11-26, docs/DECISIONS.md "Bluetooth Setup plugin").
# Its closed part searches without rest for an optional Vu+ USB adapter and keeps one processor core
# at 100 % (docs/TROUBLESHOOTING.md). OpenPLi's machine file adds it, so it is removed here. Zero 4K
# only: other Vu+ boxes are not checked. build/tools/check_image.py stops the build if it comes back.
IMAGE_INSTALL:remove:vuzero4k = "enigma2-plugin-systemplugins-bluetoothsetup"
# Vu+ Uno 4K SE (blind beta model, owner 15 Dec): the same Vu+ plugin and closed part, so the same choice.
IMAGE_INSTALL:remove:vuuno4kse = "enigma2-plugin-systemplugins-bluetoothsetup"
# Vu+ Solo 4K (trial for a volunteer, owner 20 Dec): the same choice.
IMAGE_INSTALL:remove:vusolo4k = "enigma2-plugin-systemplugins-bluetoothsetup"
# Vu+ Duo 4K SE (trial for a volunteer, owner 20 Dec): the same choice.
IMAGE_INSTALL:remove:vuduo4kse = "enigma2-plugin-systemplugins-bluetoothsetup"
# Vu+ Ultimo 4K (trial for a volunteer, owner 22 Dec): the same choice.
IMAGE_INSTALL:remove:vuultimo4k = "enigma2-plugin-systemplugins-bluetoothsetup"
# Only while build/ui-bundle.sh works out which packages a UI bundle needs: it writes this file for one build,
# then deletes it and rebuilds the normal image. Missing file = nothing happens.
include conf/nonameos-bundle-ui.inc
# Graphics connector per chip family (NONAMEOS_GPU, conf/layer.conf). Broadcom: ours. Mali: Qt's own
# eglfs_mali, already in qtbase's plugins. Boxes of no known family draw in software.
IMAGE_INSTALL:append:arm = "${@' qt6-eglfs-broadcom' if d.getVar('NONAMEOS_GPU') == 'broadcom' else ''}"

# Image step (docs/DECISIONS.md): on boxes where our UI draws with the graphics chip, start it at
# power on and keep Enigma2's own first-start wizards closed (our wizard replaces them). Other boxes
# keep Enigma2's wizards, since nothing of ours would greet the viewer there.
NONAMEOS_AUTOSTART = "0"
NONAMEOS_AUTOSTART:arm = "${@'1' if d.getVar('NONAMEOS_GPU') else '0'}"
IMAGE_INSTALL:append = "${@' nonameos-autostart' if d.getVar('NONAMEOS_AUTOSTART') == '1' else ''}"
ROOTFS_POSTPROCESS_COMMAND += "nonameos_enigma2_defaults; "

# Start-up log (docs/DECISIONS.md "Start-up USB log"): records the first starts after an install on a USB
# stick or on the box. Test images only until the owner's security review and OK for the forum beta.
IMAGE_INSTALL:append = "${@' nonameos-startlog' if d.getVar('NONAMEOS_TEST_IMAGE') == '1' else ''}"

# OpenPLi decides at startup, from /etc/enigma2/settings and before any plugin loads, whether to show
# its wizards; the image has no settings file. Only these keys; Enigma2 adds everything else itself.
# initialchannelselection: on its first start Enigma2 opens its channel list once by itself; our UI
# never takes the remote while an Enigma2 screen is open, so it gave up (found 22 Nov, first flash).
# Feed updates never touch this file.
nonameos_enigma2_defaults() {
	if [ "${NONAMEOS_AUTOSTART}" = "1" ] && [ ! -e ${IMAGE_ROOTFS}${sysconfdir}/enigma2/settings ]; then
		install -d ${IMAGE_ROOTFS}${sysconfdir}/enigma2
		printf '%s\n' config.misc.firstrun=False config.misc.languageselected=False \
			config.misc.do_overscanwizard=False config.misc.videowizardenabled=False \
			config.misc.initialchannelselection=False \
			> ${IMAGE_ROOTFS}${sysconfdir}/enigma2/settings
	fi
}

# Telnet and FTP off (owner 2026-11-24, docs/DECISIONS.md "Owner decisions, 24 Nov"): both send the
# root password unencrypted. The wizard's Password step has a switch (off by default) that turns them
# back on; it uncomments exactly the lines this comments ("#" with no space, bridge security.py).
# SECURITY-CRITICAL (box defaults): needs human review.
ROOTFS_POSTPROCESS_COMMAND += "nonameos_telnet_ftp_off; "
nonameos_telnet_ftp_off() {
	f=${IMAGE_ROOTFS}${sysconfdir}/inetd.conf
	[ -e $f ] || return 0
	sed -i -E 's@^(telnet|ftp)([[:space:]])@#\1\2@' $f
	if grep -qE '^(telnet|ftp)[[:space:]]' $f; then
		bbfatal "telnet or FTP still on in /etc/inetd.conf"
	fi
	bbnote "NoNameOS: telnet and FTP off in /etc/inetd.conf"
}

# OpenPLi's placeholder update addresses (distro-feed-configs, DISTRO_FEED_URI = http://build/...) fail on
# every update check and point at an address we do not control: removed (owner 2026-11-24). Only files
# that name that address; our own feed file and the signing settings stay.
# SECURITY-CRITICAL (update path): needs human review.
ROOTFS_POSTPROCESS_COMMAND += "nonameos_drop_placeholder_feeds; "
nonameos_drop_placeholder_feeds() {
	uri="${DISTRO_FEED_URI}"
	[ -n "$uri" ] || return 0
	for f in ${IMAGE_ROOTFS}${sysconfdir}/opkg/*.conf; do
		[ -e "$f" ] || continue
		if grep -qF "$uri" "$f"; then
			bbnote "NoNameOS: removing placeholder feed $(basename $f)"
			rm -f "$f"
		fi
	done
	if grep -rqF "$uri" ${IMAGE_ROOTFS}${sysconfdir}/opkg/; then
		bbfatal "a placeholder feed address ($uri) is still in /etc/opkg"
	fi
}

# Signed feed (docs/DECISIONS.md): opkg installs from a feed only what the NoNameOS key signed.
# SECURITY-CRITICAL (update path): needs human review.
IMAGE_INSTALL:append = " nonameos-feed-key"
do_rootfs[depends] += "gnupg-native:do_populate_sysroot"
ROOTFS_POSTPROCESS_COMMAND += "nonameos_feed_conf; nonameos_check_feed_key; nonameos_no_test_bucket; nonameos_no_test_mode_files; nonameos_no_test_trust; nonameos_hold_image_packages; "

# Software update (docs/DECISIONS.md): our feed, HTTPS only, for this box's own folders (all, the
# CPU family, the box). Written by the image, not a package: the folders differ per box.
# In our private opkg folder /etc/nonameos/opkg (DECISIONS "User feeds in the Store"): only our
# updater reads it, so the box's normal /etc/opkg holds only feeds the user adds.
# SECURITY-CRITICAL (update path): needs human review.
nonameos_feed_conf() {
	if [ "${NONAMEOS_SOFTWARE_UPDATE}" != "1" ]; then
		bbnote "NoNameOS: Software update off (NONAMEOS_SOFTWARE_UPDATE), no feed address in the image"
		rm -f ${IMAGE_ROOTFS}${sysconfdir}/nonameos/opkg/nonameos-feed.conf
		return 0
	fi
	url="${NONAMEOS_FEED_URL}"
	case "$url" in
		https://*) ;;
		*) bbfatal "NONAMEOS_FEED_URL must be https:// (layer.conf), got '$url'" ;;
	esac
	install -d ${IMAGE_ROOTFS}${sysconfdir}/nonameos/opkg
	{
		echo "# NoNameOS feed (signed, HTTPS). Written by the image (openpli-enigma2-image.bbappend)."
		for f in all ${TUNE_PKGARCH} ${MACHINE_ARCH}; do
			echo "src/gz nonameos-$f $url/$f"
		done
	} > ${IMAGE_ROOTFS}${sysconfdir}/nonameos/opkg/nonameos-feed.conf
	chmod 0644 ${IMAGE_ROOTFS}${sysconfdir}/nonameos/opkg/nonameos-feed.conf
}

# Stop the build unless opkg's key store holds exactly the pinned key, marked fully trusted, and
# the checks are on. A box that cannot check refuses every update, so this catches it here.
nonameos_check_feed_key() {
	fpr=${@d.getVar('NONAMEOS_IMAGE_KEY_FPR') or ''}
	[ -n "$fpr" ] || bbfatal "NONAMEOS_IMAGE_KEY_FPR not set for the image"
	# On a copy: gpg may rewrite its trust file while reading, and the image's must stay as built.
	h=${WORKDIR}/nonameos-feed-key-check
	rm -rf $h && cp -a ${IMAGE_ROOTFS}${sysconfdir}/opkg/gpg $h || bbfatal "image has no /etc/opkg/gpg"
	keys=$(gpg --homedir $h --batch --no-autostart --with-colons --list-keys | awk -F: '$1 == "pub" {p = 1; next} p && $1 == "fpr" {print $10; p = 0}')
	[ "$keys" = "$fpr" ] || bbfatal "opkg key store holds '$keys', expected $fpr"
	gpg --homedir $h --batch --no-autostart --export-ownertrust | grep -qx "$fpr:5:" || bbfatal "feed key not marked fully trusted"
	rm -rf $h
	o=${IMAGE_ROOTFS}${sysconfdir}/nonameos/opkg
	e=${IMAGE_ROOTFS}${sysconfdir}/opkg
	# HTTPS trust: the box's public certificate list, in every image (the LAN test feed's own CA was
	# removed on 10 Dec).
	cafile=/etc/ssl/certs/ca-certificates.crt
	for opt in "check_signature 1" "check_pkg_signature 1" "signature_type gpg" "ssl_ca_file $cafile"; do
		grep -qx "option $opt" $o/nonameos-signing.conf || bbfatal "opkg option missing: $opt"
	done
	# The public list is there and full; the old test CA file is not in the image.
	n=$(grep -c 'BEGIN CERTIFICATE' ${IMAGE_ROOTFS}$cafile 2>/dev/null || true)
	[ "${n:-0}" -gt 50 ] || bbfatal "public certificate list $cafile missing or short (${n:-0} certificates)"
	[ ! -e $e/nonameos-feed-ca.crt ] || bbfatal "old LAN test CA file /etc/opkg/nonameos-feed-ca.crt is in the image"
	# Our private folder: no config turns a check off or adds trust, exactly one ssl_ca_file.
	# compress_list_files: opkg 0.6.3 appends ".gz" to a buffer with no room for it (docs/SECURITY.md).
	if grep -hE '^[[:space:]]*option[[:space:]]+(ssl_dont_verify_peer|ssl_ca_path|compress_list_files|check_signature[[:space:]]+0|check_pkg_signature[[:space:]]+0)' $o/*.conf; then
		bbfatal "our private opkg config turns a signature or certificate check off (lines above)"
	fi
	[ "$(cat $o/*.conf | grep -cE '^[[:space:]]*option[[:space:]]+ssl_ca_file')" = 1 ] || bbfatal "expected exactly one ssl_ca_file in /etc/nonameos/opkg"
	# The box's normal settings (DECISIONS "User feeds in the Store"): signature checks may be off only
	# here, for the feeds the user adds. No feed at all in the image (legal rule: no third-party feed is
	# ever shipped; ours is in the private folder), none of our files, and nothing that weakens HTTPS.
	if grep -hE '^[[:space:]]*(src|src/gz|dist)[[:space:]]' $e/*.conf; then
		bbfatal "a feed address is in /etc/opkg (lines above): the image ships no feed there"
	fi
	for f in nonameos-feed.conf nonameos-signing.conf; do
		[ ! -e $e/$f ] || bbfatal "/etc/opkg/$f: our feed and signing rules belong in /etc/nonameos/opkg"
	done
	if grep -hE '^[[:space:]]*option[[:space:]]+(ssl_dont_verify_peer|ssl_ca_path|compress_list_files|check_signature[[:space:]]+1|check_pkg_signature[[:space:]]+1|gpg_dir)' $e/*.conf; then
		bbfatal "/etc/opkg has an option that weakens HTTPS, would refuse user feeds or moves the key store (lines above)"
	fi
}

# The R2 test bucket's r2.dev address is for the owner's test box only (docs/DECISIONS.md "Owner
# decisions, 24 Nov (seventh session)"): every other image stops here if it names r2.dev anywhere in
# its opkg settings or in its feed address.
# SECURITY-CRITICAL (update path): needs human review.
nonameos_no_test_bucket() {
	[ "${NONAMEOS_TEST_IMAGE}" = "1" ] && return 0
	case "${NONAMEOS_FEED_URL}" in
		*r2.dev*) bbfatal "NONAMEOS_FEED_URL is an r2.dev address (test bucket); only TEST_IMAGE=1 images may use it" ;;
	esac
	if grep -rqiF "r2.dev" ${IMAGE_ROOTFS}${sysconfdir}/opkg/ ${IMAGE_ROOTFS}${sysconfdir}/nonameos/opkg/; then
		bbfatal "an r2.dev address (test bucket) is in /etc/opkg of an image that is not a test image"
	fi
}

# The two test-mode files are made by hand on the owner's box only (owner, 7 Dec, docs/SECURITY.md
# "Step 1b read"): update-test-mode makes Software update stop after its trial run (nothing is ever
# installed), security-test-mode makes the wizard's Password step change nothing. Every image that is
# not a test image stops here if either is in it.
# SECURITY-CRITICAL (update path, wizard security): needs human review.
nonameos_no_test_mode_files() {
	[ "${NONAMEOS_TEST_IMAGE}" = "1" ] && return 0
	for f in update-test-mode security-test-mode; do
		if [ -e ${IMAGE_ROOTFS}${sysconfdir}/enigma2/nonameos/$f ] || [ -L ${IMAGE_ROOTFS}${sysconfdir}/enigma2/nonameos/$f ]; then
			bbfatal "test-mode file /etc/enigma2/nonameos/$f is in an image that is not a test image"
		fi
	done
}

# Only the owner's test images may trust the test signing key (owner, 7 Dec, docs/DECISIONS.md
# "Signed feed"; the home-network test CA is gone from every image since 10 Dec, nonameos_check_feed_key). Every other image stops here, so no public image can be
# built until the release key exists. Checked on the image's own key store, not only the setting.
# SECURITY-CRITICAL (trusted key): needs human review.
nonameos_no_test_trust() {
	[ "${NONAMEOS_TEST_IMAGE}" = "1" ] && return 0
	test_fpr=${@d.getVar('NONAMEOS_FEED_TEST_KEY_FPR') or ''}
	[ -n "$test_fpr" ] || bbfatal "NONAMEOS_FEED_TEST_KEY_FPR not set (conf/layer.conf)"
	[ "${NONAMEOS_IMAGE_KEY_FPR}" != "$test_fpr" ] || bbfatal "this image is not a test image but trusts the TEST feed key ($test_fpr); public images need the release key (docs/DECISIONS.md Signed feed)"
	# And it trusts the pinned release key, nothing else (owner, 7 Dec).
	rel_fpr=${@d.getVar('NONAMEOS_FEED_RELEASE_KEY_FPR') or ''}
	[ -n "$rel_fpr" ] || bbfatal "NONAMEOS_FEED_RELEASE_KEY_FPR not set (build/tools/feed_key.py create --release)"
	[ "${NONAMEOS_IMAGE_KEY_FPR}" = "$rel_fpr" ] || bbfatal "this public image trusts ${NONAMEOS_IMAGE_KEY_FPR}, not the release key $rel_fpr"
	h=${WORKDIR}/nonameos-test-trust-check
	rm -rf $h && cp -a ${IMAGE_ROOTFS}${sysconfdir}/opkg/gpg $h || bbfatal "image has no /etc/opkg/gpg"
	keys=$(gpg --homedir $h --batch --no-autostart --with-colons --list-keys | awk -F: '$1 == "fpr" {print $10}')
	rm -rf $h
	if echo "$keys" | grep -qx "$test_fpr"; then
		bbfatal "the TEST feed key is in /etc/opkg/gpg of an image that is not a test image"
	fi
}

# System locked (docs/DECISIONS.md "User feeds in the Store"): every package in the image is held in
# opkg, so a feed the user adds can bring plugins but never replace Enigma2, our packages, OpenPLi parts,
# libraries or kernel modules (opkg's solver locks held packages: build/tools/test_opkg_hold.py, run on
# the build server and the Trio). Our Software update lifts the hold only for what it upgrades, for its
# run (bridge updates.py). Same mark as "opkg flag hold"; runs after every package step of the image.
# SECURITY-CRITICAL (system lock): needs human review.
nonameos_hold_image_packages() {
	st=${IMAGE_ROOTFS}${localstatedir}/lib/opkg/status
	[ -s $st ] || bbfatal "no opkg status file $st to hold the image packages in"
	sed -i -E 's/^Status: install (ok|user) /Status: install hold /' $st
	n=$(grep -c '^Package: ' $st)
	h=$(grep -cE '^Status: install hold (installed|unpacked)$' $st)
	if grep -E '^Status: ' $st | grep -vE '^Status: install hold (installed|unpacked)$'; then
		bbfatal "image packages not held (status lines above)"
	fi
	[ "$n" = "$h" ] && [ "$n" -gt 100 ] || bbfatal "held $h of $n image packages"
	bbnote "NoNameOS: all $n image packages held in opkg"
}

# Keep a copy of the image's package list for build/tools/check_image.py. Some machines' image steps
# delete every *.manifest in the image folder (GigaBlue's gigablueemmc, found 28 Nov for gbtrio4k), so
# build.sh reads this copy: <image folder>/nonameos/<image>.manifest.
ROOTFS_POSTUNINSTALL_COMMAND += "nonameos_keep_manifest; "
nonameos_keep_manifest() {
	m=${IMAGE_MANIFEST}
	[ -e $m ] || bbfatal "no package list $m for the image check"
	install -d ${DEPLOY_DIR_IMAGE}/nonameos
	cp $m ${DEPLOY_DIR_IMAGE}/nonameos/${IMAGE_NAME}.manifest
}

# GigaBlue UHD Trio 4K: its image step makes a file system of IMAGE_ROOTFS_SIZE (machine default 512 MB,
# a soft "?=") and copies the image into it. Ours (Qt + UI) is about 490 MB of files and did not fit
# ("Could not allocate block", 28 Nov). 768 MB; slots live in the large userdata area of the eMMC.
IMAGE_ROOTFS_SIZE:gbtrio4k = "786432"
# The blind HiSilicon beta models (owner 15 Dec) have the same image step and 512 MB default.
IMAGE_ROOTFS_SIZE:sf8008 = "786432"
IMAGE_ROOTFS_SIZE:sf8008m = "786432"
IMAGE_ROOTFS_SIZE:ustym4kpro = "786432"
# Zgemma H9SE (trial, owner 20 Dec): the same kind of image step, 600 MB default.
IMAGE_ROOTFS_SIZE:h9se = "786432"
# Novaler Multibox SE and 4K Pro (Maxytec, trial, owner 20 Dec): the same image step.
IMAGE_ROOTFS_SIZE:multiboxse = "786432"
IMAGE_ROOTFS_SIZE:multiboxpro = "786432"
