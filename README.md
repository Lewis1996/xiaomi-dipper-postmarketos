# Xiaomi Mi 8 (dipper) — postmarketOS mainline port

A working mainline Linux port of the **Xiaomi Mi 8 (dipper, SDM845)** for postmarketOS,
plus the kernel/device fixes that are not (yet) upstream.

This repo is meant to be *cloned and built*, not just read: the kernel package,
the device package and a rootfs overlay together reproduce the current state of the port.

```
Device:  Xiaomi Mi 8 (dipper)  ·  SoC: Qualcomm SDM845  ·  Display: Samsung EA8074 AMOLED
OS:      postmarketOS edge (systemd, Plasma Mobile, Simplified Chinese)
Kernel:  7.1.0-rc1-sdm845 (linux-postmarketos-qcom-sdm845-dipper, pkgrel 110)
```

## What works

| Feature | Status | Notes |
|---|---|---|
| Display + brightness | ✅ | EA8074 panel driver, DCS brightness |
| Touchscreen | ✅ | ST FTS5 on I2C-14, custom STMFTS patch (sense-on, fw flash) |
| Touch after suspend | ✅ | resume hook rebuilds the GENI I2C controller |
| Auto-rotation | ✅ | accelerometer mount matrix + iio-sensor-proxy |
| Speaker | ✅ | TAS2557 smart amp (needs vendor `tas2557_uCDSP.bin`) |
| Microphone | ✅ | bottom mic via DMIC/ADC path, `mi8-mic-route.service` |
| **Voice calls (both directions)** | ✅ | see [Voice calls](#voice-calls) below |
| Wi-Fi | ✅ | WCN3990 / ath10k |
| LTE data + SMS | ✅ | IPA + ModemManager, Spacebar dialer/phonebook |
| GPU | ✅ | freedreno (a630) + `a630_zap.mbn` |
| USB networking | ✅ | RNDIS, `172.16.42.1` (Windows friendly) |
| Charge limit | ✅ | keeps 60–80 %, `mi8-charge-limit.timer` |
| Chinese UI + input | ✅ | zh_CN locale, Noto CJK, Plasma Keyboard (no ibus) |
| Discover (GUI app install) | ✅ | apk + Flatpak backends, AppStream catalog bundled |
| Auto-suspend + power key | ✅ | suspend, resume hook restores touch/USB |
| Camera | ❌ | not configured yet |
| GPS | ⚠️ | partially working, untested |
| WPS Office (Flatpak) | ⚠️ | upstream aarch64 SIGSEGV, see NOTES |

## Quick start

Requirements: a Linux x86_64 host with `pmbootstrap` installed (see
[docs/BUILD.md](docs/BUILD.md)), ~25 GB free disk.

```bash
git clone https://github.com/Lewis1996/xiaomi-dipper-postmarketos.git
cd xiaomi-dipper-postmarketos
sudo ./scripts/build.sh
```

`build.sh` will:

1. copy the two packages into your local `pmaports` checkout
2. apply the initramfs patch
3. build the kernel + device package
4. create the rootfs image and `boot.img`
5. inject the rootfs overlay (UCM, services, scripts, firmware)
6. print the two files to flash

Flash (bootloader unlocked):

```bash
fastboot flash boot   out/nura-boot.img
fastboot flash userdata out/nura-rootfs.img   # destructive, wipes data
fastboot reboot
```

## Voice calls

Calls work in both directions. The audio path is set up by
`mi8-callaudio-watch.service`, which polls ModemManager call state and switches
PulseAudio between the normal media devices and the call devices:

- **downlink** → earpiece: `MultiMedia2(hw:0,1) → SLIMBUS_0_RX → AIF1_PB → SLIM RX0 → RX INT0`
- **uplink** → bottom mic: `AMIC → ADC3 → DEC0 → SLIM TX0 → AIF1_CAP → SLIMBUS_0_TX` (CS-VOICE to modem)

Three things were required, all in `overlay/`:

1. `etc/systemd/system/mi8-callaudio-watch.service` — enables the watcher on boot.
   Do **not** add `Requires=modemmanager.service`: the device has no unit by that name.
2. `usr/local/bin/mi8-callaudio.sh` — all `pactl` calls go through a `PA()` wrapper
   that runs as `user`; root cannot connect to the user's PulseAudio (`XDG_RUNTIME_DIR`
   belongs to uid 10000). Mixer control names are `DEC0`, `ADC3`, `RX0 Digital`.
3. `usr/local/bin/mi8-mic-route.sh` — capture route, applied before PulseAudio probes `hw:0,2`.

## Discover

`discover-backend-apk` is the default applications backend; an AppStream snapshot
(`overlay/var/lib/swcatalog/xml/`) is bundled so the app list is populated offline.
Flatpak is kept (both system and user installation). Two polkit rules under
`overlay/etc/polkit-1/rules.d/` grant the single `user` account package-management
and Flatpak permissions — on a multi-user install, narrow these.

A note: the Discover "Home" page shows "无法加载应用程序" because the apk backend
has no *featured* content; this is cosmetic. Search / Installed / Updates all work.

## Repository layout

```
pmaports/device/testing/
  linux-postmarketos-qcom-sdm845-dipper/   kernel package: DTS, config, patches
  device-xiaomi-dipper/                    device package: deviceinfo, firmware, USB gadget
patches/
  postmarketos-initramfs-fast-partscan.patch   faster dynamic-partition scan (10 s → 1 s)
overlay/                                   rootfs files not (yet) part of a package
  usr/share/alsa/ucm2/Xiaomi/dipper/       UCM (speaker, earpiece, mics)
  usr/local/bin/mi8-*.sh                   call audio, charge limit, mic routing, resume hook
  etc/systemd/system/…                     services/timers
  etc/polkit-1/rules.d/…                   Discover / Flatpak authorization
  var/lib/swcatalog/xml/…                  AppStream catalog for Discover
  home/user/.config/…                      Plasma Mobile settings, user services
scripts/
  build.sh                                 one-command build
  apply-overlay.sh                         inject overlay/ into a rootfs image
docs/
  BUILD.md   detailed build & flash instructions
  STATUS.md  feature matrix with what exactly was fixed and where
  NOTES.md   hard-won kernel/DTS knowledge (read this before hacking)
```

## The interesting parts

- **Touch is not a plain stmfts**: the controller needs a specific sense-on
  command sequence and its firmware is flashed at probe time — see
  `stmfts-touch.patch`.
- **Suspend kills the GENI I2C controller**, not the touch chip: after s2idle the
  GPI/DMA engine is dead (`GPI transfer failed: -5`). `mi8-touch-resume` re-binds
  `geni_i2c` and the touch controller after resume.
- **Charge limit is a software clamp** on `pmi8998-charger/current_max`; the
  driver resets it on USB re-negotiation, so the timer re-asserts it every 2 min.
- **mkinitfs trigger** fails on split images because `/boot` is empty. The overlay
  ships an empty `/in-pmbootstrap` marker so the trigger skips; kernel/initramfs
  are built on the host, not on the device.

## Firmware / licensing

- Code is licensed **GPL-2.0-only** (see [LICENSE](LICENSE)).
- `a630_zap.mbn`, `st_fts_e1.ftb`, `tas2557_uCDSP.bin` are **vendor blobs**
  extracted from the device / stock firmware. They are *not* covered by the GPL
  and are included only to make the build self-contained for owners of the
  device. Remove them if you redistribute for other purposes.
- The AppStream XML under `overlay/var/lib/swcatalog/xml/` is generated from
  Alpine's public AppStream service (`appstream.alpinelinux.org`).

## Credits

- postmarketOS / sdm845-mainline communities for the base port and kernel work
- The [Mechres/xiaomi-mi8-dipper](https://github.com/Mechres/xiaomi-mi8-dipper)
  bring-up notes, which this port started from
- Everyone who filed the sdm845 call-audio issues upstream
