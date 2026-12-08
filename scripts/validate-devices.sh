#!/bin/bash
# Validate device manifests, kernel flavors, fragment syntax, patches, and shell syntax.
set -euo pipefail

export LIB_DEVICES_NO_AUTOLOAD=1
. "$(dirname "$0")/lib-devices.sh"

FAIL=0
pass() { printf '  OK    %s\n' "$*"; }
err()  { printf '  FAIL  %s\n' "$*" >&2; FAIL=1; }

# check_patch_series KDIR KNAME: dry-run the series against a pristine kernel
# tree. The tree comes from HAYATO_KERNEL_SRC (any directory holding the
# pristine sources for kernels/<flavor>/version) or from the build cache
# ($SRC_DIR/linux-<version>) when that tree has not been patched yet. Only the
# files the series touches are copied, then the patches are applied in order
# with `git apply` (no fuzz, all-or-nothing per patch) so a hunk that lands at the wrong place fails here, not
# 40 minutes into a kernel build. Without a tree the step is skipped loudly.
check_patch_series() {
	local kdir="$1" kname="$2" ver src tree p f sv pl sl
	ver="$(tr -d ' \t\r\n' <"$kdir/version")"
	command -v git >/dev/null 2>&1 || { printf '  SKIP  kernels/%s: git missing: patches not dry-run\n' "$kname"; return 0; }
	src="${HAYATO_KERNEL_SRC:-$SRC_DIR/linux-$ver}"
	if [ ! -f "$src/Makefile" ]; then
		printf '  SKIP  kernels/%s: no kernel tree for %s (set HAYATO_KERNEL_SRC): patches not dry-run\n' "$kname" "$ver"
		return 0
	fi
	if [ -e "$src/.prepared" ]; then
		printf '  SKIP  kernels/%s: %s is already patched (.prepared): patches not dry-run\n' "$kname" "$src"
		return 0
	fi
	sv="$(sed -n 's/^VERSION = //p' "$src/Makefile" | head -n1)"
	pl="$(sed -n 's/^PATCHLEVEL = //p' "$src/Makefile" | head -n1)"
	sl="$(sed -n 's/^SUBLEVEL = //p' "$src/Makefile" | head -n1)"
	if [ "$sv.$pl.$sl" != "$ver" ] && [ "$sv.$pl" != "$ver" ]; then
		err "kernels/$kname: tree $src is $sv.$pl.$sl, version file says $ver"
		return 0
	fi
	tree="$(mktemp -d)"
	while read -r p; do
		case "$p" in '' | '#'*) continue ;; esac
		[ -f "$kdir/patches/$p" ] || continue
		while read -r f; do
			[ -f "$src/$f" ] && [ ! -e "$tree/$f" ] || continue
			mkdir -p "$tree/$(dirname "$f")"
			cp "$src/$f" "$tree/$f"
		done < <(sed -n 's|^--- a/||p' "$kdir/patches/$p")
	done <"$kdir/patches/series"
	while read -r p; do
		case "$p" in '' | '#'*) continue ;; esac
		[ -f "$kdir/patches/$p" ] || continue
		if (cd "$tree" && git apply -p1 --whitespace=nowarn "$kdir/patches/$p") >/dev/null 2>&1; then
			pass "kernels/$kname: $p applies cleanly to $ver (no fuzz)"
		else
			err "kernels/$kname: $p does not apply cleanly (git apply) to $ver"
		fi
	done <"$kdir/patches/series"
	rm -rf "$tree"
}

log "Checking shell syntax"
while IFS= read -r sh_file; do
	if bash -n "$sh_file"; then
		pass "bash -n ${sh_file#"$DEVICES_REPO/"}"
	else
		err "bash -n failed: $sh_file"
	fi
done < <(find "$DEVICES_REPO/scripts" "$DEVICES_DIR" -type f -name '*.sh' | sort)

log "Checking Kconfig fragments and patch series"
for kdir in "$KERNELS_DIR"/*; do
	[ -d "$kdir" ] || continue
	kname="$(basename "$kdir")"
	[ -f "$kdir/version" ] || err "kernels/$kname: missing version file"
	if [ -f "$kdir/package" ]; then
		pkg_name="$(tr -d ' \t\r\n' <"$kdir/package")"
		[ -n "$pkg_name" ] || err "kernels/$kname/package is empty"
		pass "kernels/$kname: packaged Debian kernel ($pkg_name)"
		continue
	fi
	[ -f "$kdir/base.config" ] || ls "$kdir"/config.* >/dev/null 2>&1 ||
		err "kernels/$kname: needs package, base.config, or config.<arch>"
	if [ -f "$kdir/patches/series" ]; then
		while read -r p; do
			case "$p" in '' | '#'*) continue ;; esac
			[ -f "$kdir/patches/$p" ] || err "kernels/$kname/patches/series references missing patch: $p"
		done <"$kdir/patches/series"
		pass "kernels/$kname/patches/series verified"
		check_patch_series "$kdir" "$kname"
	fi
	for cfg in "$kdir/base.config" "$kdir/fragments"/*.config; do
		[ -e "$cfg" ] || continue
		bad="$(grep -nEv '^(#.*|[[:space:]]*|CONFIG_[A-Z0-9_]+=(y|m|[0-9]+|0x[0-9a-fA-F]+|"[^"]*"))[[:space:]]*$' "$cfg" || true)"
		if [ -n "$bad" ]; then
			err "invalid Kconfig line in ${cfg#"$DEVICES_REPO/"}: $bad"
		else
			pass "syntax valid: ${cfg#"$DEVICES_REPO/"}"
		fi
	done
done

log "Checking device definitions"
for dev_dir in "$DEVICES_DIR"/*; do
	[ -d "$dev_dir" ] || continue
	dev="$(basename "$dev_dir")"
	if [ "$dev" = "_common" ]; then
		while IFS= read -r binf; do
			[ -x "$binf" ] || err "_common: overlay binary not executable: ${binf#"$DEVICES_REPO/"}"
		done < <(find "$dev_dir/files/usr/local" "$dev_dir/files/usr/lib/systemd/system-sleep" -type f 2>/dev/null || true)
		pass "device _common overlay checked"
		continue
	fi
	if [ "$dev" = "_template" ]; then
		[ -f "$dev_dir/deviceinfo" ] && [ -f "$dev_dir/kernel" ] && [ -f "$dev_dir/check-device.sh" ] ||
			err "_template is incomplete"
		pass "device _template complete"
		# The template must itself load and carry a check that can fail.
		if (load_device_context "$dev" >/dev/null 2>&1); then
			pass "device _template loads through load_device_context"
		else
			err "_template failed load_device_context"
		fi
		grep -q '^[[:space:]]*fail ' "$dev_dir/check-device.sh" ||
			err "_template/check-device.sh has no fail path: a copied board check could never fail"
		continue
	fi

	# Clear per-device variables before loading
	unset deviceinfo_codename deviceinfo_arch deviceinfo_boot_type deviceinfo_dtb deviceinfo_kernel_fragments \
		deviceinfo_boot_size_mib deviceinfo_boot_filesystem deviceinfo_extlinux_start_mib \
		deviceinfo_image_size_mib deviceinfo_install_target
	if ! (load_device_context "$dev" >/dev/null 2>&1); then
		err "device $dev failed load_device_context"
		continue
	fi
	load_device_context "$dev"
	[ "${deviceinfo_codename:-}" = "$dev" ] || err "$dev: deviceinfo_codename='${deviceinfo_codename:-}' does not match directory '$dev'"
	case "${deviceinfo_boot_type:-}" in
		depthcharge|uefi|extlinux) pass "$dev: boot_type=${deviceinfo_boot_type}" ;;
		*) err "$dev: unsupported deviceinfo_boot_type='${deviceinfo_boot_type:-}'" ;;
	esac
	[ -f "$dev_dir/check-device.sh" ] || err "$dev: missing check-device.sh"
	[ -x "$dev_dir/check-device.sh" ] || err "$dev: check-device.sh is not executable"
	if [ -d "$dev_dir/files/usr/local/sbin" ] || [ -d "$dev_dir/files/usr/local/bin" ]; then
		while IFS= read -r binf; do
			[ -x "$binf" ] || err "$dev: overlay binary not executable: ${binf#"$DEVICES_REPO/"}"
		done < <(find "$dev_dir/files/usr/local" -type f 2>/dev/null || true)
	fi
	if [ -d "$dev_dir/files/usr/lib/systemd/system-sleep" ]; then
		while IFS= read -r binf; do
			[ -x "$binf" ] || err "$dev: system-sleep hook not executable: ${binf#"$DEVICES_REPO/"}"
		done < <(find "$dev_dir/files/usr/lib/systemd/system-sleep" -type f 2>/dev/null || true)
	fi
	if [ -f "$dev_dir/no-common" ]; then
		while read -r skip; do
			case "$skip" in '' | '#'*) continue ;; esac
			[ -e "$DEVICES_DIR/_common/files/$skip" ] || err "$dev: no-common lists '$skip', which _common does not ship"
		done <"$dev_dir/no-common"
	fi
	pass "device $dev validated ($KERNEL_FLAVOR $KERNEL_VERSION, $ARCH, mode=$KERNEL_CONFIG_MODE)"
done

[ "$FAIL" -eq 0 ] || exit 1
log "All hayato-devices checks passed"
