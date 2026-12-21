# `hayato-devices` (Hayato OS 0.8.0)

Declarative board definitions, hardware overlays, and Linux kernel recipes for [Hayato](https://github.com/Brunux/Hayato). All board-specific quirks—kernel configs, patches, DTBs, udev rules, `keyd` maps, ALSA UCM2 symlinks, firmware links, IRQ affinity, and resume hooks—live here, never in `hayato-core` or `hayato-desktop`.

## Supported Targets

| Target (`DEVICE=`) | Hardware / Platform | Kernel Recipe | Boot Backend | Image / Boot Defaults |
|---|---|---|---|---|
| `google-asurada` | Google Asurada Chromebooks (MT8192) | `mediatek-mt81` (`7.2.7`) | `depthcharge` | `6144 MiB` image, `512 MiB` `ext2` boot, `128 MiB` kpart |
| `google-kukui` | Google Kukui Chromebooks (MT8183: `krane`, `kodama`, `kakadu`, `katsu`, `jacuzzi`) | `mediatek-mt81` (`7.2.7`) | `depthcharge` | `6144 MiB` image, `512 MiB` `ext2` boot, `128 MiB` kpart |
| `arm64-uefi` | Generic ARM64 UEFI laptops, desktops & VMs | `debian-arm64` (`linux-image-arm64`) | `uefi` (`systemd-boot`) | `8192 MiB` image, `512 MiB` `vfat` ESP |
| `arm64-extlinux` | Generic ARM64 U-Boot SBCs | `debian-arm64` (`linux-image-arm64`) | `extlinux` | `8192 MiB` image, `512 MiB` `ext2` boot at `16 MiB` |

## Kernel Recipes (`kernels/`)

| Recipe | Version / Package | Config Mode | Purpose |
|---|---|---|---|
| `debian-arm64` | `linux-image-arm64` (`debian-pkg`) | Debian packaged | Zero-compile kernel for generic `arm64-uefi` and `arm64-extlinux`; updated via `apt upgrade` + `zz-hayato-boot` |
| `arm64-mainline` | `6.12.28` (LTS tarball) | `defconfig` + `base.config` + fragments | Preferred source-built recipe for new ARM64 boards without copying a 250 KB `.config` |
| `mediatek-mt81` | `7.2.7` | Monolithic `config.aarch64` + 10 patches | Shared MediaTek MT8192/MT8183 (and reserved MT8186) kernel for `google-asurada` and `google-kukui` |

- **`arm64-mainline/fragments/`** provides composable SoC slices: `chromebook-ec.config`, `qcom-laptop.config`, `rockchip-rk3588.config`, and `rpi5.config`. `scripts/build-kernel.sh` merges `defconfig`, `base.config`, entries from `devices/<codename>/kernel-fragments`, and optional board `kernel.config` via `scripts/kconfig/merge_config.sh`, then runs `make olddefconfig`.
- **`mediatek-mt81/patches/series`** carries **10 patches**: `mt8183-fix-bluetooth.patch`, five reserved `mt8186-*` patches (for future `google-corsola` support), `mtk-pmdomain.patch`, `mt8192-asurada-external-display.patch`, `sbs-battery-eio-is-no-data.patch`, and `sbs-battery-cache-unsupported.patch`.

## Repository Layout

| Path | Description |
|---|---|
| `devices/_common/files/` | Shared overlay staged into boards (`hayato-irq-balance` script/unit/resume hook, `keyd.service.d/10-clean-stop.conf`); opt out per path via `devices/<codename>/no-common` |
| `devices/_template/` | Copy-ready starter template for new mainline ARM64 boards (`extlinux` / `uefi`) |
| `devices/<codename>/` | Per-board `deviceinfo`, `kernel`, optional `kernel-fragments`/`kernel.config`, `kernel-cmdline.conf`, `modules-initfs`, `packages.list`, `files/`, and executable `check-device.sh` |
| `scripts/build-kernel.sh` | Builds and stages source kernels (`BUILD_DEB` defaults to `yes`, producing `linux-image-hayato-<flavor>.deb`); exits `0` for `debian-pkg` targets |
| `scripts/build-device-deb.sh` | Packages `devices/_common/files/` + board `files/` + `/etc/hayato/*` metadata as `hayato-device-<codename>.deb` |
| `scripts/lib-devices.sh` | Shared metadata loader, overlay staging (`stage_device_files`), and Debian packaging helpers |
| `scripts/validate-devices.sh` | Validates manifests, codenames, permissions, shell syntax, Kconfig fragments, and patch series |
| `PORTING-PMOS-NURA.md` | Complete playbook for porting boards from postmarketOS / Nura Linux (`pmaports`) to Hayato |

> [!TIP]
> `build-kernel.sh` sets `BUILD_DEB=yes` by default. Set `BUILD_DEB=no` if you only want the staged kernel tree without building `linux-image-hayato-<flavor>.deb`.

## Adding a New ARM64 Board

For postmarketOS / Nura Linux ports and Depthcharge Chromebook details, follow [PORTING-PMOS-NURA.md](PORTING-PMOS-NURA.md).

1. **Copy the starter directory**: copy `devices/_template/` to `devices/<codename>/` (for a ChromeOS Depthcharge board, copy `devices/google-asurada/` instead so you inherit the `cgpt` and `depthchargectl` keys).
2. **Edit `deviceinfo`**: set `deviceinfo_codename` to match the directory name, `deviceinfo_arch` (`aarch64` or `x86_64`), `deviceinfo_boot_type` (`extlinux`, `uefi`, or `depthcharge`), and `deviceinfo_dtb` (glob relative to `/boot/dtbs/`; leave empty for ACPI-only UEFI).
3. **Select a kernel**: point `kernel` to `debian-arm64` (fast Debian package), or `arm64-mainline` with matching SoC fragment names in `kernel-fragments` (without `.config`).
4. **Declare boot & package needs**: populate `modules-initfs`, `kernel-cmdline.conf`, and `packages.list` (firmware, boot tools, `keyd`, `i2c-tools`).
5. **Stage board overlays**: place board-only udev rules, `keyd` maps, ALSA UCM2 links, firmware links, or `system-sleep/` hooks under `devices/<codename>/files/` matching target `/` paths.
6. **Add hardware witnesses**: implement executable `devices/<codename>/check-device.sh` (mode `0755`, installed as `/usr/libexec/hayato/check/20-device.sh`).

## Usage & Verification

```sh
# Validate all board definitions, Kconfig syntax, permissions, and patch series
./scripts/validate-devices.sh

# Dry-run patch series against a pristine kernel source tree (recommended after version bumps)
HAYATO_KERNEL_SRC=/path/to/linux-7.2.7 ./scripts/validate-devices.sh

# Run devices unit tests (lib-devices.sh and validate-devices.sh negative cases)
bash tests/run.sh

# Lint shell scripts (matches CI severity)
shellcheck -S warning scripts/*.sh devices/*/check-device.sh

# Build a source kernel (builds linux-image-hayato-<flavor>.deb by default)
DEVICE=google-asurada ./scripts/build-kernel.sh

# Package a board overlay as hayato-device-<codename>.deb
DEVICE=google-asurada ./scripts/build-device-deb.sh
```
