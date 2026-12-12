# Port status — what was fixed and where

Kernel: `linux-postmarketos-qcom-sdm845-dipper` **7.1_rc1-r110**
Device: `device-xiaomi-dipper` **r11**
Rootfs: `overlay/`

## Kernel package

### `sdm845-xiaomi-dipper.dts`

| Area | Change |
|---|---|
| Panel | `samsung,ea8074` compatible, DSI command mode, no WLED backlight (DCS 0x51 brightness) |
| Touch | `st,stmfts5` on `i2c14 @ 0x49`, `avdd` = PM8998 **L28** (2.856–3.312 V), `vdd` = GPIO23 fixed reg, reset GPIO32, INT GPIO31 level-low |
| Touch power | **L28 has `regulator-always-on`** — otherwise s2idle switches the controller off |
| Hall sensor | `gpio-hall` → `SW_LID` |
| Speaker amp | `ti,tas2557` + `ti,tas2559-reset-gpio` = GPIO76 |
| Sensors | **not available on mainline** — ICM20690 (accel/gyro) and TMD2725 (ALS/prox) are wired to the SLPI sensor DSP, not to any AP I2C bus. Verified 2026-11-26: downstream LineageOS `dipper-p0.dtsi` has no sensor nodes (only NCI / tas2557 / lm3644 / FTS / atmel / GPS), and i2c5+i2c14 are the only enabled AP buses. Android reaches them through SSC (`sensors.ssc.so` + signed SLPI firmware). No auto-rotate, no auto-brightness. |
| USB | peripheral mode, RNDIS by default |
| Audio links | `SLIM Playback 1 / SLIM Capture 1` (SLIMBUS_0 + AIF1/AIF1_CAP), `VoiceMMode1` **cpu-only** (never add platform/codec — see NOTES) |

### Patches

| File | Purpose |
|---|---|
| `stmfts-touch.patch` | ST FTS5 support: sense-on command sequence (`0xa0 0x00 0x01`), CONTROL_READY polling, firmware flash helpers. This is what makes the stock `stmfts` driver work on this panel. |
| `rpmh-aggregate-enable.patch` | RPMh aggregate enable workaround (needed for the regulator votes on dipper) |
| `geni-i2c-no-dma.patch` | Adds an optional `qcom,no-dma` DT property. **Not applied by default** — kept for experiments; the touch bus still uses GPI DMA. |

### `config-postmarketos-qcom-sdm845-dipper.aarch64`

Notable deltas from the upstream sdm845 config: `CONFIG_QCOM_IPA`, `CONFIG_ATH10K_SNOC`,
`CONFIG_DRM_MSM`, `CONFIG_QCOM_Q6V5_MSS/PAS`, `CONFIG_SND_SOC_WCD934X`,
`CONFIG_SND_SOC_TAS2557`, and **module signature enforcement / lockdown disabled**
(so a new `boot.img` works with an older rootfs).

### `panel-samsung-ea8074.c`

EA8074 panel driver (DSI command mode, DCS brightness, no backlight class device).

## Device package (r11)

Adds the Plasma Mobile / Discover / Chinese-input dependencies to the base list:
`gtk-layer-shell`, `font-noto-cjk`, `*-lang` packages for Plasma apps,
`discover-backend-apk`, pinned `appstream=1.2.3-r0` (the pmOS default 1.2.1 is
ABI-incompatible with `libAppStreamQt.so.3`), `systemd-logind` (without it logind
ABRTs), and `calindori` (calendar).

## Rootfs overlay (`overlay/`)

| Path | Purpose |
|---|---|
| `usr/share/alsa/ucm2/Xiaomi/dipper/HiFi.conf` | UCM: speaker (TAS2557), earpiece, both mics, headset jack |
| `usr/share/alsa/ucm2/conf.d/…` | UCM card hooks so PulseAudio finds the verb |
| `lib/firmware/tas2557_uCDSP.bin` | TAS2557 DSP firmware (vendor blob) |
| `usr/local/bin/mi8-charge-limit.sh` + `etc/systemd/system/mi8-charge-limit.{service,timer}` | battery clamp 60–80 % |
| `usr/local/bin/mi8-mic-route.sh` + `mi8-mic-route.service` | bottom-mic capture route (AMIC→ADC3→DEC0→SLIM TX0→MM3) |
| `usr/local/bin/mi8-callaudio.sh` | call audio on/off: ALSA mixer setup + PA sink/source switch; `pactl` runs as `user` via `PA()` |
| `etc/systemd/system/mi8-callaudio-watch.service` | polls ModemManager, toggles call audio. No `Requires=modemmanager.service`. |
| `etc/pulse/default.pa.d/50-mi8-mic.pa`, `60-mi8-alsa.pa` | PulseAudio source/sink defaults |
| `usr/local/bin/mi8-power.sh` + `home/user/.config/systemd/user/mi8-power.service` | first-login auto-suspend policy |
| `home/user/.config/systemd/user/mi8-ambient.service` | auto-brightness via gsettings (where the sensor exists) |
| `usr/lib/systemd/system-sleep/mi8-touch-resume` | after resume: re-bind `geni_i2c` + touch, restart USB gadget |
| `usr/share/q6voiced/q6voiced.conf` | `card=0, device=4` for q6voiced |
| `etc/polkit-1/rules.d/49-mi8-discover.rules`, `49-mi8-flatpak.rules` | authorize single `user` for Discover apk backend / Flatpak system ops |
| `var/lib/swcatalog/xml/*.xml.gz` | AppStream catalog (Alpine edge main + community, aarch64) for Discover |
| `etc/locale.conf`, `etc/fonts/conf.d/69-mi8-zh.conf` | zh_CN locale + Noto CJK font config |
| `home/user/.config/{kwinrc,plasmashellrc,plasmakeyboardrc}` | Plasma Mobile shell/keyboard settings |
| `etc/phrog/greetd-config.toml` | greeter config for the Plasma session |
| `usr/lib/libgtk-layer-shell.so.0*` | layer-shell library required by phrog |
| `in-pmbootstrap` | empty marker: makes mkinitfs trigger skip on the device (split image has empty `/boot`) |
| `usr/local/bin/mi8-desktop-clean.sh` + service | idempotent `apk del` of phosh/GNOME/ibus leftovers at boot |
| `usr/local/bin/mi8-telnetd.service` etc. | debug access on `:2323` |

## Known issues

### Discover Home page

"无法加载应用程序/请检查网络连接" is shown on the Home tab. This is not a network
problem: the apk backend has no *featured* content, and the UI reports the empty
model as an error. Search / Installed / Updates work normally.

### WPS Office (Flatpak `cn.wps.wps_365`)

Starts and immediately SIGSEGVs on aarch64. Tried without success: `QT_QPA_PLATFORM=xcb`,
`QT_X11_NO_MITSHM=1`, `QT_IM_MODULE=simple`, `--unshare=network`, exposing host fonts.
strace shows the crash after DNS config reads; community reports point to the bundled
old Qt5/fcitx stack and Flatpak incompatibility. Upstream issue, not fixed here.

### Camera
Not configured. The IMX363 module builds, but no CSID/CCI/regulator setup is done.

### GPS
The GNSS stack is present but untested; expect partial functionality.

### Cosmetic
`clk-branch.c:88 WARNING` from `sd-bright` while toggling display clocks — harmless.
