# `hayato-devices`

Declarative hardware definitions, board overlays, and Linux kernel recipes for
[Hayato](https://github.com/Brunux/Hayato). All board-specific quirks (kernel configs, DTBs,
udev rules, keyd maps, audio UCM/ALSA configs, IRQ affinity, and sleep hooks) live here—never
in `hayato-core` or `hayato-desktop`.

## Supported Targets

| Target (`DEVICE=`) | Hardware / Platform | Kernel Recipe | Boot Backend |
|---|---|---|---|
| `google-asurada` | Google Asurada Chromebooks (MT8192: Acer Spin 513 `hayato`, `spherion`) | `mediatek-mt81` (`7.2.7`) | `depthcharge` |
| `google-kukui` | Google Kukui Chromebooks (MT8183: Lenovo Duet `krane`, `kodama`, `kakadu`, `katsu`, `jacuzzi`) | `mediatek-mt81` (`7.2.7`) | `depthcharge` |
| `arm64-uefi` | Generic ARM64 UEFI laptops, desktops & VMs | `debian-arm64` (`linux-image-arm64`) | `uefi` (`systemd-boot`) |
| `arm64-extlinux` | Generic ARM64 U-Boot SBCs | `debian-arm64` (`linux-image-arm64`) | `extlinux` |

## Repository Structure

- `kernels/debian-arm64/` — Debian `forky` packaged `linux-image-arm64` (`KERNEL_SOURCE_TYPE="debian-pkg"`); skips kernel compilation and upgrades cleanly via `apt` + `/etc/kernel/postinst.d/zz-hayato-boot`.
- `kernels/arm64-mainline/` — Pinned Linux mainline LTS recipe with modular `base.config` and composable SoC `fragments/*.config` (`chromebook-ec`, `rockchip-rk3588`, `qcom-laptop`, `rpi5`) for new ARM64 boards.
- `kernels/mediatek-mt81/` — Kernel `7.2.7` config and MediaTek MT8192/MT8186/MT8183 patch series shared by `google-asurada` and `google-kukui`.
- `devices/_common/` — Shared overlay files staged into boards unless opted out via `no-common`.
- `devices/_template/` — Copy-ready starter template for bringing up a new ARM64 board.
- `devices/<codename>/` — Per-board `deviceinfo`, `kernel` pointer, `packages.list`, `files/` overlay, and executable `check-device.sh` witness.
- `scripts/build-kernel.sh` — Builds and stages a source kernel (pass `BUILD_DEB=yes` to also build `linux-image-hayato-<flavor>.deb`), or exits `0` for `debian-pkg` targets.
- `scripts/build-device-deb.sh` — Packages the board overlay as `hayato-device-<codename>.deb` for in-place `apt` upgrades.
- `scripts/validate-devices.sh` — Validates manifests, shell syntax, Kconfig fragment syntax, and patch series.
- `PORTING-PMOS-NURA.md` — Porting playbook and verified postmarketOS / Nura Linux (`pmaports`, `depthcharge-tools`, Debian `forky` mapping) notes.

## Adding a New Board

1. Copy `devices/_template/` to `devices/<codename>/`.
2. Fill in `deviceinfo` (`deviceinfo_codename`, `deviceinfo_arch`, `deviceinfo_boot_type`, `deviceinfo_dtb`, `deviceinfo_image_size_mib`).
3. Point `kernel` to `debian-arm64` (fast Debian packaged kernel) or `arm64-mainline` + matching Kconfig fragments.
4. Put board-specific udev rules, `keyd` maps, audio configs, or sleep hooks under `devices/<codename>/files/` and hardware assertions in `check-device.sh`.
5. Validate with `./scripts/validate-devices.sh` and `./tests/run.sh`.

## Usage & Verification

```sh
# Validate all device definitions, Kconfig fragments, and patch series
./scripts/validate-devices.sh

# Run devices unit tests (manifest validation, lib-devices, kernel/device .deb packaging)
./tests/run.sh

# Lint shell scripts
shellcheck -S error scripts/*.sh devices/*/check-device.sh

# Build kernel (and kernel .deb with BUILD_DEB=yes) for a source-built board
DEVICE=google-asurada BUILD_DEB=yes ./scripts/build-kernel.sh

# Package board overlay as hayato-device-<codename>.deb
DEVICE=google-asurada ./scripts/build-device-deb.sh
```
