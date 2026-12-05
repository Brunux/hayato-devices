#!/bin/sh
# Board hardware checks for google-asurada (Google Hayato, MT8192).
# Sourced by /usr/libexec/hayato/check-system.sh (provides section/ok/warn/fail/skip/info/have/asroot/check_svc).

# ---------------------------------------------------------------------------
section "Device: google-asurada (Boot & DTB)"
# ---------------------------------------------------------------------------
CMDLINE="$(cat /proc/cmdline 2>/dev/null || true)"
case "$CMDLINE" in
	*kern_guid=%U*)
		fail "kern_guid=%U was not substituted: depthcharge did not boot this kpart" ;;
	*kern_guid=*)
		ok "depthcharge substituted kern_guid" ;;
	*)
		warn "no kern_guid in the kernel command line" ;;
esac

_guid=""
for _x in $CMDLINE; do
	case "$_x" in
		kern_guid=*) _guid="${_x#kern_guid=}" ;;
	esac
done
if [ -n "$_guid" ]; then
	_kpart_part="$(findfs PARTUUID="$_guid" 2>/dev/null || true)"
	if [ -z "$_kpart_part" ]; then
		fail "kern_guid=$_guid names no partition: nothing to boot from next time"
	else
		ok "kernel partition $_kpart_part (kern_guid=$_guid)"
		if ! have futility; then
			skip "futility not installed (package vboot-kernel-utils): kernel partition not verified"
		elif [ "${PRIV:-no}" != yes ]; then
			skip "sudo -n does not work: futility cannot read $_kpart_part, so the FIT is unverified"
		else
			_fv="$(asroot futility show "$_kpart_part" 2>/dev/null || true)"
			case "$_fv" in
				*'Body verification succeeded'*)
					ok "the kernel partition holds a dev-signed FIT" ;;
				*)
					fail "futility cannot verify a signed kpart in $_kpart_part" ;;
			esac
		fi
	fi
fi

if [ -r /sys/firmware/devicetree/base/model ]; then
	_model="$(tr -d '\0' </sys/firmware/devicetree/base/model)"
	_compat="$(tr '\0' ' ' </sys/firmware/devicetree/base/compatible)"
	case "$_compat" in
		*google,*) ok "device tree: $_model" ;;
		*)         fail "device tree is not a Google Chromebook DTB: $_model ($_compat)" ;;
	esac
else
	fail "/sys/firmware/devicetree/base is missing (booted without a device tree?)"
fi

# ---------------------------------------------------------------------------
section "Device: MT8192 Display, GPU & Type-C Mux"
# ---------------------------------------------------------------------------
if [ -d /sys/module/panfrost ]; then
	ok "panfrost loaded (GPU acceleration available)"
else
	warn "panfrost is not loaded: no GPU acceleration"
fi

_dp=""
for _s in /sys/class/drm/card*-DP-*/status; do
	[ -e "$_s" ] || continue
	_dp="${_s%/status}"
	_dp="${_dp##*/}"
	break
done
if [ -n "$_dp" ]; then
	ok "external display connector $_dp present (DPI and ANX7625 in the DTB)"
else
	fail "no DP connector: the DTB describes no DPI output (mt8192-asurada-external-display.patch)"
fi

if [ -x /usr/local/sbin/hayato-dp-mux ]; then
	ok "hayato-dp-mux is executable"
else
	fail "/usr/local/sbin/hayato-dp-mux is missing or not executable: the Type-C crosspoint is never set"
fi
if grep -qs hayato-dp-mux /etc/udev/rules.d/90-hayato-dp-mux.rules 2>/dev/null; then
	ok "udev runs hayato-dp-mux when a port enters DisplayPort alt mode"
else
	fail "/etc/udev/rules.d/90-hayato-dp-mux.rules is missing: only the left-hand port reaches the monitor"
fi
if have i2cset; then
	ok "i2cset is installed"
else
	fail "i2cset is missing (i2c-tools): hayato-dp-mux cannot write the crosspoint"
fi

for _alt in /sys/class/typec/port*-partner/port*-partner.*/; do
	[ -r "$_alt/active" ] || continue
	[ "$(cat "$_alt/active" 2>/dev/null)" = yes ] || continue
	_port="${_alt#/sys/class/typec/}"
	_port="${_port%%-*}"
	case $_port in
		port0) _want=0x21 ;;
		port1) _want=0x12 ;;
		*) continue ;;
	esac
	_bus=""
	for _c in /sys/bus/i2c/devices/*-0058; do
		[ -e "$_c/of_node/ports/port@0/endpoint/bus-type" ] || continue
		_bus="${_c##*/}"
		_bus="${_bus%%-*}"
		break
	done
	_got=0x
	if [ -n "$_bus" ] && have i2cget; then
		if [ "${PRIV:-no}" != yes ]; then
			skip "Type-C crosspoint on $_port (i2cget needs root and sudo -n does not work)"
			continue
		fi
		_got="$(asroot i2cget -f -y "$_bus" 0x2c 0xb4 2>/dev/null || echo 0x)"
	fi
	case $_got in
		"$_want") ok "Type-C crosspoint on $_port ($_got)" ;;
		0x) skip "Type-C crosspoint on $_port (no i2c bus or i2cget here)" ;;
		*) fail "Type-C crosspoint is $_got, not $_want: a monitor on $_port gets no picture" ;;
	esac
done

_dpr=""
for _cand in /usr/local/bin/hayato-dp-resume; do
	[ -x "$_cand" ] && _dpr="$_cand" && break
done
if [ -x /usr/lib/systemd/system-sleep/hayato-dp-mux ]; then
	ok "system-sleep hook restores the Type-C crosspoint after resume"
else
	fail "/usr/lib/systemd/system-sleep/hayato-dp-mux is missing: the crosspoint is not restored when no sway session resumes"
fi
if [ -n "$_dpr" ]; then
	ok "hayato-dp-resume is executable ($_dpr)"
	if grep -qs 'resolution' "$_dpr"; then
		ok "hayato-dp-resume retrains the link after writing the crosspoint"
	else
		fail "$_dpr lost its modeset: the crosspoint would be right and the link still dead"
	fi
else
	fail "hayato-dp-resume is missing or not executable: the monitor keeps its picture only until the first suspend"
fi

# ---------------------------------------------------------------------------
section "Device: MT8192 Input, Sensors, Wireless & Audio"
# ---------------------------------------------------------------------------
if have keyd || have keyd.rvaiya; then
	check_svc keyd "keyd.service is active"
	if grep -rqsE '^[[:space:]]*sleep[[:space:]]*=' /etc/keyd/ 2>/dev/null; then
		fail "keyd maps the sleep key: logind never sees KEY_SLEEP and the Lock key cannot suspend"
	else
		ok "keyd leaves the sleep key alone"
	fi
	if grep -qs '^leftmeta = f20$' /etc/keyd/default.conf 2>/dev/null; then
		ok "keyd maps Alt+Search to F20"
	else
		fail "/etc/keyd/default.conf does not map leftmeta = f20: holding Alt and tapping Search does nothing"
	fi
	# The [ids] exclusions are hashes that change with the kernel: if they stop
	# matching, keyd grabs cros_ec_buttons and drops the lid and tablet-mode
	# switch events. Re-validate them after every kernel bump.
	if [ -r /proc/bus/input/devices ]; then
		if awk 'BEGIN{RS="";FS="\n"} /cros_ec_buttons/ {f=1} END{exit !f}' /proc/bus/input/devices 2>/dev/null; then
			if awk 'BEGIN{RS="";FS="\n"} /cros_ec_buttons/ && /B: SW=/ {f=1} END{exit !f}' /proc/bus/input/devices 2>/dev/null; then
				ok "cros_ec_buttons still reports its lid/tablet switch (keyd [ids] hashes hold)"
			else
				fail "cros_ec_buttons reports no switch (SW=): the keyd [ids] hashes are stale (re-validate after a kernel bump)"
			fi
		fi
	fi
	if [ "${PRIV:-no}" = yes ]; then
		_match="$(asroot journalctl -u keyd -b --no-pager 2>/dev/null | grep 'DEVICE: match' | tail -1 || true)"
		if [ -n "$_match" ]; then
			ok "keyd matched its keyboard: $(printf '%s' "$_match" | sed 's/.*DEVICE: match *//')"
		else
			warn "keyd logged no 'DEVICE: match' this boot"
		fi
	else
		skip "keyd's journal needs sudo -n here: the matched keyboard is not read"
	fi
else
	fail "keyd is missing: MT8192 top row has no F-keys or VT switching"
fi

_accel=""
for _d in /sys/bus/iio/devices/iio:device*; do
	[ -r "$_d/name" ] || continue
	[ "$(cat "$_d/name" 2>/dev/null)" = cros-ec-accel ] || continue
	[ -r "$_d/in_accel_x_raw" ] && _accel="$_d" && break
done
if [ -n "$_accel" ]; then
	ok "accelerometer present ($_accel, cros-ec-accel) for tablet rotation"
else
	warn "no cros-ec-accel with in_accel_*_raw: tablet mode starts without rotation"
fi

if [ -r /proc/asound/cards ]; then
	_codec="$(grep -oE 'mt[0-9]+[a-z0-9_]*' /proc/asound/cards 2>/dev/null | sort -u | tr '\n' ' ')"
	[ -n "$_codec" ] && ok "ALSA codec: $(printf '%s' "$_codec" | sed 's/ $//')" ||
		warn "no MediaTek codec name in /proc/asound/cards"
fi

# ---------------------------------------------------------------------------
section "Device: MT8192 Storage & IRQ Tuning"
# ---------------------------------------------------------------------------
if [ -r /sys/block/mmcblk0/queue/scheduler ]; then
	case "$(cat /sys/block/mmcblk0/queue/scheduler 2>/dev/null)" in
		*'[kyber]'*) ok "eMMC I/O scheduler: kyber" ;;
		*) warn "eMMC I/O scheduler: $(cat /sys/block/mmcblk0/queue/scheduler 2>/dev/null) (expected [kyber])" ;;
	esac
fi

if [ -f /etc/systemd/system/hayato-irq-balance.service ] || systemctl list-unit-files hayato-irq-balance.service >/dev/null 2>&1; then
	check_svc hayato-irq-balance
else
	fail "hayato-irq-balance.service is not installed: storage IRQs stay on CPU0 and the touchpad lags"
fi
if [ -x /usr/lib/systemd/system-sleep/hayato-irq-balance ]; then
	ok "system-sleep hook re-applies IRQ affinity after resume"
else
	fail "/usr/lib/systemd/system-sleep/hayato-irq-balance is missing or not executable: IRQs fall back to CPU0 after suspend"
fi

# hayato-irq-balance routes the eMMC (11f60000, root device), the microSD slot
# (11f70000) and every xhci controller; each group is asserted on its own so
# an idle SD slot cannot hide an unrouted eMMC.
_irq_group() {
	_label="$1"
	_pat="$2"
	_found=0
	for _irq in $(awk -v pat="$_pat" '$NF ~ pat {print $1}' /proc/interrupts 2>/dev/null | tr -d ':'); do
		[ -r "/proc/irq/$_irq/smp_affinity_list" ] || continue
		_found=1
		_aff=$(cat "/proc/irq/$_irq/smp_affinity_list" 2>/dev/null)
		case "$_aff" in
			0|0-*) fail "$_label IRQ $_irq affinity is $_aff (storage/USB traffic will starve CPU0 input processing)" ;;
			*) ok "$_label IRQ $_irq routed to CPU $_aff (CPU0 input handling protected)" ;;
		esac
	done
	[ "$_found" = 1 ] || warn "no $_label IRQ found in /proc/interrupts"
}
_irq_group "eMMC (11f60000.mmc)" '^11f60000\\.mmc$'
_irq_group "microSD (11f70000.mmc)" '^11f70000\\.mmc$'
_irq_group "USB xhci" '^xhci-hcd:usb'

# ---------------------------------------------------------------------------
section "Device: google-asurada Kernel Optimizations"
# ---------------------------------------------------------------------------
_govs="$(cat /sys/devices/system/cpu/cpufreq/policy*/scaling_governor 2>/dev/null | sort -u | tr '\n' ' ')"
case "$_govs" in
	"schedutil ") ok "cpufreq governor is schedutil on every policy" ;;
	"") skip "no cpufreq scaling_governor sysfs nodes" ;;
	*) warn "cpufreq governor is '${_govs% }', not schedutil" ;;
esac

if [ -r /sys/kernel/mm/lru_gen/enabled ]; then
	_lru="$(cat /sys/kernel/mm/lru_gen/enabled)"
	case "$_lru" in
		0x0000) fail "MGLRU is built in but disabled (lru_gen/enabled=$_lru)" ;;
		*) ok "MGLRU enabled ($_lru)" ;;
	esac
else
	fail "no /sys/kernel/mm/lru_gen: mediatek-mt81 was built without CONFIG_LRU_GEN"
fi

_kcfg="/boot/config-$(uname -r)"
if [ -r "$_kcfg" ]; then
	_missing_cfg=""
	[ -n "$(grep -x 'CONFIG_HZ=1000' "$_kcfg" 2>/dev/null)" ] || _missing_cfg="$_missing_cfg HZ=1000"
	[ -n "$(grep -x 'CONFIG_LRU_GEN=y' "$_kcfg" 2>/dev/null)" ] || _missing_cfg="$_missing_cfg LRU_GEN"
	[ -n "$(grep -x 'CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y' "$_kcfg" 2>/dev/null)" ] || _missing_cfg="$_missing_cfg governor=schedutil"
	[ -z "$_missing_cfg" ] && ok "Hayato kernel config carries tuning ($(basename "$_kcfg"))" ||
		fail "Hayato kernel config lacks:$_missing_cfg"
	grep -qx 'CONFIG_TRANSPARENT_HUGEPAGE_MADVISE=y' "$_kcfg" 2>/dev/null ||
		warn "$_kcfg does not default THP to madvise (only the kernel command line compensates)"
else
	skip "no $_kcfg to verify the running kernel's Hayato options"
fi

if have systemctl; then
	case "$(systemctl is-enabled serial-getty@ttyS0.service 2>/dev/null || true)" in
		masked) ok "serial-getty@ttyS0.service is masked (no exposed UART)" ;;
		*) warn "serial-getty@ttyS0.service is not masked (DT stdout-path would stall graphical.target)" ;;
	esac
fi

if [ -r /sys/kernel/mm/transparent_hugepage/enabled ]; then
	case "$(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null)" in
		*'[madvise]'*) ok "transparent hugepages: madvise" ;;
		*) warn "transparent hugepages are not [madvise]: $(cat /sys/kernel/mm/transparent_hugepage/enabled) (compaction stalls on a 4 GB zram device)" ;;
	esac
fi
