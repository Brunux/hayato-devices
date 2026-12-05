# AGENTS.md — `hayato-devices`

## Scope
Hardware board definitions (`devices/<codename>/`) and Linux kernel families (`kernels/<flavor>/`).
Kept independent of OS userland assembly (`hayato-core`) and desktop UI (`hayato-desktop`) so an
LLM or contributor can add or update a board inside a small, self-contained repository.

## Names
`Hayato` is the distribution. `google-asurada` is the **Hayato Chromebook** — that is Google's
hardware codename and it stays exactly as it is: the brand never names a device, a kernel family or
a board. Prose may say "the Hayato Chromebook" for the hardware and "Hayato" for the OS, and a
`deviceinfo` never carries the brand.

## Kernel Families (`kernels/`)
- **`debian-arm64`**: Uses Debian `forky`'s stock `linux-image-arm64` package (`kernels/debian-arm64/package` -> `KERNEL_SOURCE_TYPE="debian-pkg"`). Used by generic `arm64-uefi` and `arm64-extlinux` targets: skips kernel compilation (`build-kernel.sh` exits `0`), resolves `KERNEL_RELEASE` from installed `/lib/modules/*`, syncs DTBs from `/usr/lib/linux-image-*` to `/boot/dtbs/`, and stays updated on live devices via `apt upgrade` + `/etc/kernel/postinst.d/zz-hayato-boot`.
- **`arm64-mainline`**: Preferred source-built target for custom mainline ARM64 boards needing bespoke config fragments or out-of-tree patches.
  - Never copy a 250 KB full `.config` per new board.
  - Put shared Hayato OS requirements in `kernels/arm64-mainline/base.config` (`HZ_1000`, `PREEMPT`,
    `LTO_CLANG_THIN`, `ENERGY_MODEL`, `UCLAMP_TASK*`, `SCHED_AUTOGROUP`/`HRTICK`/`CLUSTER`,
    `CPU_IDLE_GOV_TEO`, `LRU_GEN_ENABLED`/`WALKS_MMU`, `SCHEDUTIL`, `ZRAM`+`LZ4`/`ZSTD`, `KYBER`,
    `BLK_WBT`/`BLK_WBT_MQ`, `BPF_JIT_ALWAYS_ON`, `THP=madvise`, `systemd` cgroups/PSI; `PM_DEBUG` off).
  - Put SoC/vendor drivers in reusable `kernels/arm64-mainline/fragments/<soc>.config`.
  - List fragment names (without `.config`) in `devices/<board>/kernel-fragments` and optional
    board-specific toggles in `devices/<board>/kernel.config`.
  - `scripts/build-kernel.sh` merges `defconfig` + `base.config` + fragments via
    `scripts/kconfig/merge_config.sh`, then runs `olddefconfig` and checks for config drift.
- **`mediatek-mt81`**: Custom source config (`7.2.7` + the out-of-tree patches listed in `patches/series`, currently 10, including `mt8183-fix-bluetooth.patch`; Clang ThinLTO, `NR_CPUS=8`, NUMA/ftrace/kprobes/uprobes/BTF/slub-debug/kexec stripped while keeping `FRAME_POINTER`/`KALLSYMS_ALL`/`DEBUG_FS`/`BPF_SYSCALL`, `CPU_IDLE_GOV_TEO`, `ARM_MEDIATEK_CPUFREQ_HW=y`, `ZRAM_DEF_COMP_LZ4` without `ACTIME`, `BLK_WBT`/`BLK_WBT_MQ`, `BPF_JIT_ALWAYS_ON`, THP defaults to `madvise` + strict `HZ=1000` / `MGLRU` / `schedutil` assertions in `check-device.sh`) shared by `google-asurada` (MT8192) and `google-kukui` (MT8183) ChromeOS families. Generic Debian-kernel boards (`arm64-uefi`, `arm64-extlinux`) pass `transparent_hugepage=madvise` via `kernel-cmdline.conf`.
- **Debian Packaging (`package_kernel_deb` & `package_device_deb` in `scripts/lib-devices.sh`)**:
  Source-built kernels default to `BUILD_DEB=yes` in `scripts/build-kernel.sh`, staging
  `linux-image-hayato-<flavor>_<kver>+hayato<ver>-1hayato1_<arch>.deb` (with DTBs in both `/boot/dtbs/`
  and `/usr/lib/linux-image-<release>/`, host `build`/`source` symlinks stripped, and a `postinst`
  running `depmod`, `update-initramfs`, and `zz-hayato-boot`). Board overlays and `/etc/hayato/*`
  metadata are packaged into `hayato-device-<codename>_<ver>-1hayato1_<arch>.deb` via
  `scripts/build-device-deb.sh`.
  - Because Debian `firmware-atheros` packages `qca/nvm_00440302_i2s_eu.bin` without `qca/nvm_00440302_i2s.bin` and `alsa-ucm-conf` ships `conf.d/mt8183_da7219_r` without the 15-char truncated `conf.d/mt8183_da7219_m` entry (`mt8183_da7219_max98357`), `devices/google-kukui/files/` supplies both relative symlinks rather than pushing board quirks into `hayato-core` or `hayato-desktop`.
  - The MT8192 EC answers `EIO` for the SBS properties it does not implement
    (`time_to_empty_now`, `charge_full`, `temp`, ...). UPower polls
    `time_to_empty_now` every few seconds and the power-supply core logs every
    failed read, which put ~1,300 lines per boot in the journal.
    `patches/sbs-battery-eio-is-no-data.patch` returns `-ENODATA` for that
    tunnel, which the core logs at debug level only; a real failure still
    surfaces through `present`/`health`. `patches/sbs-battery-cache-unsupported.patch`
    then remembers the property, so UPower's poll stops talking to the EC: the EC
    also serves input, and with a charger plugged in the repeated SBS transactions
    made the touchpad lag. The cache is bounded: a property is cached only after 3
    consecutive EIOs (a success resets the count), `capacity` is never cached, and
    the whole cache expires after 5 minutes, so one transient EIO cannot silence a
    property for the rest of the boot. Rule: a kernel patch that changes a generic
    driver (the sbs-battery patches also hit `google-kukui`) must be gated to the
    known-bad properties or board, must be bounded or self-clearing, and its commit
    text states the symptom, the boards it was tested on and when to drop it.

- **Kernel patch provenance** (`mediatek-mt81`): every patch states in its header the symptom it fixes,
  the boards it was tested on and when to drop it. Known gaps, to document when verified on hardware:
  `mtk-pmdomain.patch` sets `GENPD_FLAG_NO_STAY_ON` on every MediaTek power domain (reason and tested
  boards unrecorded; re-test display/audio probe on asurada and kukui after each version bump), and the
  five `mt8186-*` patches serve no shipped board (corsola) yet still must be re-resolved on every rebase.
- **anx7625 boot-time i2c write errors** (`dummy 7-003f ... anx7625_reg_write`, B-015): the bridge probes
  secondary addresses while `reset-gpios` is held low by `anx7625_dp_pins` in
  `mt8192-asurada-external-display.patch`. Unverified fix (needs a kernel build and hardware): do not hold
  reset low in `pinctrl-0`, or add a power-up delay as ChromeOS does; then confirm `dmesg` has no
  `anx7625_reg_write` errors and `card*-DP-1` still appears.
- **Shared overlay** (`devices/_common/files/`, B-011): files common to two or more boards (today the
  `hayato-irq-balance` script, unit, and `system-sleep/hayato-irq-balance` resume hook driven by each
  board's `files/etc/hayato/irq-balance.conf` table, plus `keyd.service.d/10-clean-stop.conf` with
  `SuccessExitStatus=15` so SIGTERM during shutdown does not log a unit failure) live
  there. `stage_device_files DEST` (lib-devices.sh, used by `package_device_deb`) copies `_common` first and
  the board's `files/` over it, so board files win; a board drops a shared file by listing its path relative
  to `files/` in `devices/<board>/no-common`. Board-specific data (keyd `[ids]`, IRQ tables — keep USB
  `~^xhci-hcd:usb` on little core `1`, not big cores) stays per board.
  hayato-core must stage via `stage_device_files` instead of copying `$DEVICE_DIR/files`.
- **MT8186/corsola patches are kept on purpose**: the five `mt8186-*` patches are reserved for a future
  `google-corsola` board (no board ships them yet); re-resolve them on every kernel rebase.
- **keyd `[ids]` hashes** in `google-asurada/files/etc/keyd/default.conf` change with the kernel: re-validate
  them (`check-device.sh` asserts `cros_ec_buttons` keeps its switch events) on every kernel bump.
- **Device deb**: `package_device_deb` declares every `/etc` overlay file as a conffile, derives `Depends:`
  from `packages.list` (keyd, i2c-tools, firmware-*), restarts keyd and refreshes the initramfs in `postinst`
  and undoes the initramfs module lines in `postrm`. Board hardware resets after resume belong in
  `files/usr/lib/systemd/system-sleep/` (root, `0755`), not in a user idle chain. Boards without an
  exposed serial console mask `serial-getty@ttyS0.service` (`-> /dev/null`) so DT `stdout-path` does not
  stall `graphical.target`; `hayato-irq-balance.service` uses full systemd sandboxing (except
  `ProtectKernelTunables=no` to write `/proc/irq/*/smp_affinity_list`).
- **Checks must be able to fail**: every script shipped in `files/` has a `check-device.sh` assertion that
  fails when its effect is missing (e.g. `hayato-irq-balance` is asserted per IRQ group), and kernel options
  are read from `/boot/config-$(uname -r)`, never from the first glob match.
- **Version**: `devices/VERSION` follows the umbrella `VERSION`; `resolve_hayato_version` fails rather than
  stamping a stale default.

## How to Add a New Mainline Board (6 Steps)
See [`PORTING-PMOS-NURA.md`](PORTING-PMOS-NURA.md) for the complete postmarketOS / Nura Linux porting checklist (`pmaports`, `depthcharge-tools` `boards.ini`, Debian `forky` firmware/UCM2 pitfalls, and `hayato installer` compatibility).

> A **depthcharge** (ChromeOS) board: copy `devices/google-asurada/` instead of the template and use the
> `mediatek-mt81`-style monolithic kernel; the steps below describe the fragment-based `arm64-mainline` path.
> Paths are `devices/devices/<codename>/` from the repository root.

1. Copy `devices/_template/` to `devices/<codename>/` (match `deviceinfo_codename`).
2. Fill `deviceinfo`:
   - `deviceinfo_arch="aarch64"` (or `x86_64`)
   - `deviceinfo_boot_type="extlinux"` | `"uefi"` | `"depthcharge"`
   - `deviceinfo_dtb="<vendor>/<board>*"` or `"<vendor>/<board>*.dtb"` (both forms work; `lib.sh` strips a
     trailing `.dtb`, and empty means ACPI-only UEFI)
   - For Depthcharge Chromebooks also set `deviceinfo_cgpt_kpart_start`,
     `deviceinfo_cgpt_kpart_size`, `deviceinfo_depthcharge_arch`, `deviceinfo_depthcharge_board`,
     `deviceinfo_depthcharge_compression`.
3. Keep `devices/<codename>/kernel` set to `arm64-mainline` and list required SoC fragments in
   `devices/<codename>/kernel-fragments` (or add a minimal fragment under
   `kernels/arm64-mainline/fragments/`).
4. Add early boot modules to `modules-initfs`, cmdline flags to `kernel-cmdline.conf`, and firmware /
   boot packages to `packages.list`.
5. Place any board-only udev rules, systemd services, keyd maps, ALSA UCM configs, or resume hooks
   under `devices/<codename>/files/` matching target `/` paths (generic quirks shared with another board go
   in `devices/_common/files/`; opt out of one with `devices/<codename>/no-common`). Do **not** push hardware workarounds
   into `hayato-desktop` or `hayato-core`.
6. Write hardware verification checks in `devices/<codename>/check-device.sh` (`chmod +x`), using
   the helper API (`section`, `ok`, `warn`, `fail`, `skip`, `info`, `have`, `asroot`, `check_svc`)
   installed as `/usr/libexec/hayato/check/20-device.sh`.

## Rules
- Every patch listed in `kernels/<flavor>/patches/series` must exist on disk and apply cleanly.
  `validate-devices.sh` dry-runs the series (`git apply`, no fuzz) against a pristine tree given by
  `HAYATO_KERNEL_SRC` or found at `$SRC_DIR/linux-<version>`; without a tree it prints `SKIP`, so run it
  with a tree after every `kernels/*/version` bump.
- All files under `devices/<board>/files/usr/local/{bin,sbin}` and `check-device.sh` must be `0755`.
- Run `./scripts/validate-devices.sh` before committing; `.github/workflows/devices.yml` enforces it.
- Keep commits and docs in English. Never embed hardcoded home paths inside `devices/<board>/files/`.

## Tests (`tests/`)
- `bash tests/run.sh` covers `scripts/lib-devices.sh` (monolithic, fragment and Debian-package kernel
  context, architecture mapping, missing-piece errors) and the negative cases of
  `scripts/validate-devices.sh` (Kconfig syntax, patch series, codename, boot type, permissions,
  `_template`, shell syntax, overlay binaries). Trees are throwaway copies, so the checkout is safe.
- `.github/workflows/devices.yml` and `./build.sh validate` run it; add a case when the loader or the
  validator learns a new rule.
