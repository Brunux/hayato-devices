# Porting Devices from postmarketOS & Nura Linux to Hayato (0.8.0)

Checklist and verified porting notes from bringing up `google-asurada` (MT8192) and `google-kukui` (MT8183) on Hayato OS `0.8.0` using upstream postmarketOS (`pmaports`), Nura Linux, and `depthcharge-tools` metadata.

## At a Glance

| Upstream Artifact (`pmaports`) | Hayato Destination (`devices/<codename>/`) |
|---|---|
| `deviceinfo` | `deviceinfo` (double quotes only; parsed by Bash and Rust) |
| `APKBUILD` dependencies | `packages.list` (mapped to Debian `forky` package names) |
| `modules-initfs` | `modules-initfs` (early-boot modules injected into initramfs) |
| Kernel config + `*.patch` | `kernels/arm64-mainline/` fragments or dedicated `kernels/<flavor>/` |
| Board udev, `keyd`, UCM2, firmware, sleep hooks | `files/` overlay (plus shared quirks in `devices/_common/files/`) |
| Post-install verification | `check-device.sh` (`0755`, installed as `/usr/libexec/hayato/check/20-device.sh`) |

## 1. Upstream Sources to Inspect First

For a target board `<vendor>-<codename>` in `pmaports` (postmarketOS / Nura):

1. **`device/community/device-<vendor>-<codename>/`** (or `device/testing/`):
   - `deviceinfo`: architecture, DTB glob, image sizes, and Depthcharge/bootloader settings.
   - `APKBUILD`: firmware packages, `alsa-ucm-conf*`, `keyd`, initramfs hooks, udev rules, and systemd units.
   - `modules-initfs`: early-boot modules (panels, bridges, touchscreens, Type-C/EC, remoteproc, USB storage).
2. **Shared SoC packages**: `device/community/soc-<vendor>-<soc>/` and `postmarketos-cros-common` (for Chromebooks).
3. **Kernel recipe**: `main/linux-postmarketos-<family>/` for `config.<arch>` and out-of-tree `*.patch` fixes.
4. **`depthcharge-tools` board database** (`/usr/lib/python3/dist-packages/depthcharge_tools/boards.ini`): confirms `codename`, `dt-compatible`, `hwid-match`, and `image-max-size`.

> [!NOTE]
> When auditing Nura's `ondev2` (`src/install_steps.c`), `od2_install_step_create_partition_table_cgpt()` was unimplemented (`return -1`). For standalone GPT partitioning on Depthcharge Chromebooks, both `pmbootstrap` (`pmb/install/partition.py`) and Hayato (`core/scripts/lib-cgpt.sh`, `hayato installer`) use the 3-partition layout (`pmOS_kernel`, `pmOS_boot`, `pmOS_root`) with `-S 1 -T 5 -P 10`.

## 2. Creating `devices/<codename>/`

Start from `devices/_template/` for `extlinux`/`uefi` boards, or copy `devices/google-asurada/` for ChromeOS `depthcharge` boards.

| File | Purpose |
|---|---|
| `deviceinfo` | Hardware and bootloader metadata (double quotes only) |
| `kernel` | Kernel flavor under `kernels/` (`debian-arm64`, `arm64-mainline`, or `mediatek-mt81`) |
| `kernel-fragments` | Optional lines naming `kernels/<flavor>/fragments/<name>.config` (omit `.config`) |
| `kernel.config` | Optional board-only Kconfig delta merged after fragments |
| `kernel-cmdline.conf` | Kernel command-line tokens appended before `root=UUID=...` |
| `modules-initfs` | Early-boot module list (`#` comments allowed) |
| `packages.list` | Debian `forky` packages (firmware, boot tools, `keyd`, `i2c-tools`, etc.) |
| `no-common` | Optional list of paths (relative to `files/`) to opt out of `devices/_common/files/` |
| `check-device.sh` | Executable (`0755`) runtime hardware witness |
| `files/` | Target `/` overlay for board-only udev rules, `keyd` maps, UCM2/firmware links, and hooks |

### Key `deviceinfo` Rules

- `deviceinfo_codename` **must match** the directory name under `devices/devices/`.
- `deviceinfo_boot_type` selects one of `core/boot/{depthcharge,uefi,extlinux}.sh`:
  - `"depthcharge"`: ChromeOS `cgpt` + `depthchargectl`.
  - `"uefi"`: GPT `hayato_efi` (`vfat`) + `systemd-boot` with `hayato-prev.conf` rollback slot.
  - `"extlinux"`: GPT `hayato_boot` starting at `deviceinfo_extlinux_start_mib` (default `16`).
- `deviceinfo_dtb` accepts globs with or without `.dtb` (e.g., `"mediatek/mt8183-kukui*"`). Leave `""` for ACPI-only UEFI targets (`arm64-uefi`) or multi-DTB generic targets using `/boot/dtbs/` syncing (`arm64-extlinux`).
- On dual-MMC Chromebooks where both eMMC and SD readers report `RM=0`, set `deviceinfo_install_target="/dev/mmcblk0"` so the installer defaults to internal storage while still blocking active media via `check_machine_safety()`.

## 3. Kernel Recipe & Kconfig Decisions

| Recipe | Version / Source | Notes |
|---|---|---|
| `debian-arm64` | Debian `forky` `linux-image-arm64` | Zero-compile kernel upgraded in-place via `apt` + `zz-hayato-boot` |
| `arm64-mainline` | `6.12.28` LTS | Preferred for new boards; merges `defconfig` + `base.config` + `fragments/{chromebook-ec,qcom-laptop,rockchip-rk3588,rpi5}.config` + board `kernel.config` |
| `mediatek-mt81` | `7.2.7` + 10 patches in `patches/series` | Shared by `google-asurada` and `google-kukui`; includes `mt8183-fix-bluetooth.patch`, `mt8192-asurada-external-display.patch`, `mtk-pmdomain.patch`, two bounded `sbs-battery-*` patches, and five reserved `mt8186-*` patches |

Before building, verify:

1. **USB live-boot support** on detachables/tablets lacking microSD (e.g., Kukui `krane`, `kodama`): confirm SoC xHCI driver (`CONFIG_USB_XHCI_MTK=y`), `CONFIG_USB_STORAGE=m`, `CONFIG_USB_UAS=m`, and `CONFIG_EXT4_FS=y`.
2. **Early display, input, EC, Type-C, battery, and remoteproc** modules in `modules-initfs` (`drm`, panels, bridges, `atmel_mxt_ts`, `elan_i2c`, `goodix_ts`, `i2c_hid_of*`, `cros_ec_typec`, `mtk_scp`, `sbs_battery`).

## 4. Mapping Alpine/pmOS Concepts to Debian `forky`

### Depthcharge Bootloader Packages

Alpine's `vboot-utils` + `depthcharge-tools` split across three Debian `forky` packages. Include all three in `packages.list`:

- `cgpt`
- `vboot-kernel-utils` (provides `futility`; `vboot-utils` alone omits both `futility` and `cgpt`)
- `depthcharge-tools` (provides `depthchargectl`)

### SoC Family `deviceinfo_depthcharge_board`

In `depthcharge-tools/boards.ini`, individual boards can enforce tighter `image-max-size` limits or have root DT compatibles that differ from the board codename. Setting `deviceinfo_depthcharge_board` to the SoC family (`"mt8183"` or `"mt8192"`) covers every variant (`kukui`, `krane`, `kodama`, `kakadu`, `katsu`, `jacuzzi-*`), while `core/scripts/make-kpart.sh` packages only the DTBs matched by `deviceinfo_dtb`.

### Firmware Filenames (`non-free-firmware`)

Compare DT `firmware-name` strings and `dmesg` `request_firmware()` messages against Debian packages (`firmware-mediatek`, `firmware-atheros`, `firmware-realtek`, `firmware-qcom-soc`, etc.).

- **`google-kukui` case study**: Debian's `firmware-atheros` ships `qca/nvm_00440302_i2s_eu.bin` without `qca/nvm_00440302_i2s.bin`. The fix lives as a relative symlink inside `devices/google-kukui/files/usr/lib/firmware/qca/nvm_00440302_i2s.bin`.

### ALSA UCM2 15-Character Card Name Truncation

ALSA card shortnames truncate at 15 bytes (e.g., `mt8183_da7219_max98357` becomes `mt8183_da7219_m`). Ship relative symlinks under `devices/<codename>/files/usr/share/alsa/ucm2/conf.d/` matching the truncated kernel card IDs, and assert them in `check-device.sh`.

- **`google-kukui` case study**: `devices/google-kukui/files/usr/share/alsa/ucm2/conf.d/mt8183_da7219_m` provides the missing symlink alongside Debian's `mt8183_da7219_r`.

### Keyboard (`keyd`), Detachables & Switch Exclusions

Inspect `evtest` / `libinput list-devices` on hardware to verify:

1. USB/pogo detachable VID:PIDs (e.g., Google Hammer bases such as `18d1:503c`, `503d`, `5044`, `5050`, `5057`).
2. Non-keyboard `cros_ec` event nodes sharing `0000:0000` (lid switch `EV_SW`, tablet-mode switch, power/volume buttons, headset jack). Exclude their `keyd` ID hashes (for example `-0000:0000:c68a2d8e` and `-0000:0000:3c5e67dc` on `google-kukui`) so `keyd` never swallows switch events. Re-check hashes after kernel bumps.
3. Keep `KEY_SLEEP` ungrabbed so `systemd-logind` / `swaylock` handles suspend cleanly.

### Shared Overlays, Panels, Serial Console & IRQ Affinity

- **Shared helpers** (`devices/_common/files/`): `hayato-irq-balance` (script, unit, and `system-sleep/` hook) reads each board's `files/etc/hayato/irq-balance.conf` table to steer high-throughput storage IRQs off CPU0. `keyd.service.d/10-clean-stop.conf` sets `SuccessExitStatus=15` to silence SIGTERM shutdown warnings.
- **Board-specific hooks**: `google-asurada` ships `90-hayato-dp-mux.rules`, `hayato-dp-mux`, `hayato-dp-resume`, and `system-sleep/hayato-dp-mux` for the ANX7625 Type-C DisplayPort mux. Both `google-asurada` and `google-kukui` mask `serial-getty@ttyS0.service` so DT `stdout-path` does not stall `graphical.target`.
- **Internal panels**: clamshells expose `eDP-*` and tablets expose `DSI-*`; keep panel handling generic in `hayato-desktop`.

## 5. Bootloader & Pure-Rust Installer Contract

Verify both layers match the new board's geometry:

1. **Depthcharge GPT (`core/scripts/lib-cgpt.sh`)**:
   - Zeros the first 34 and last 33 sectors before `parted -s <disk> mktable gpt` (protective MBR) and `cgpt create`.
   - `p1` `pmOS_kernel` (`-t kernel -S 1 -T 5 -P 10`, default `262144` sectors / `128 MiB`).
   - `p2` `pmOS_boot` (`-t efi`, `ext2`, minimum `512 MiB`).
   - `p3` `pmOS_root` (`-t data`, `ext4`, size `TOTAL - ROOT_START - 33` to preserve the secondary GPT).
   - `core/scripts/make-kpart.sh` invokes `depthchargectl build --root none` (`depthchargectl` prepends `kern_guid=%U` itself).
   - All writes are read back and verified (`kpart_write_verified`). Refuses mounted targets via `findmnt -rn -S` and requires stopping `udisks2`.

2. **Pure-Rust `hayato installer` (`desktop/rust/crates/hayato-cli/src/installer/`)**:
   - `preflight::detect_power_from` scans `/sys/class/power_supply/*` by `type` (`"Mains"` / `"USB"` + `online == "1"`, `"Battery"` ignoring `scope == "Device"` stylus/HID batteries) with `AC`/`ADP`/`BAT` fallback for ChromeOS `CROS_USBPD_CHARGER*` and `sbs-*-000b`.
   - `preflight::check_machine_safety` blocks installation onto any disk hosting `/`, `/boot`, `/boot/efi`, or the active `kern_guid` partition.
   - `ui.rs` dynamically reads `deviceinfo` geometry and covers both `"internal disk"` menus (MT8192) and legacy `Ctrl+D` screens (MT8183).

## 6. Validation Workflow

```sh
# 1. Validate board definitions, Kconfig syntax, permissions, and patch series
./devices/scripts/validate-devices.sh

# 2. Validate full umbrella integration (core + devices + desktop)
./build.sh validate

# 3. Build rootfs and compressed release image for hardware testing
DEVICE=<codename> ./build.sh all
DEVICE=<codename> ./build.sh release /tmp/release-<codename>
```

Boot the resulting image from microSD or USB (`Ctrl+U` / `"external disk"`), run `hayato installer --check` and `/usr/local/sbin/check-system.sh` (which invokes `20-device.sh`), inspect `dmesg` for missing firmware or UCM2 errors, and record the hardware report under `reports/` in the umbrella repository.
