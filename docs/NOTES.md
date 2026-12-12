# Hard-won notes

Things that cost days. Read before changing anything.

## 1. Touch is not a stock `stmfts`

- Controller: ST FTS5 at `i2c14 0x49`, INT = GPIO31 (level low), RST = GPIO32,
  AVDD = PM8998 **L28**, VDDIO = GPIO23 fixed regulator.
- The controller **does not accept a plain GPIO reset pulse and then answers**.
  It needs the vendor "sense-on" sequence (`0xa0 0x00 0x01`, plus writes to
  `0x002c`) before it reports touches, otherwise you get a pointer that jumps and
  lags. `stmfts-touch.patch` implements that plus the firmware flash path.
- `reset_ms = 0` in the DTS means "do not pulse reset on power-on" — the firmware
  loaded at cold boot is preserved. Pulsing it without re-flashing leaves the
  controller uninitialised.

## 2. Suspend kills the I2C controller, not the touch chip

After s2idle resume the touch is dead, `chip_id` reads `0x0` and the interrupt
counter stops. The real error is:

```
geni_i2c a98000.i2c: DMA txn failed:3
geni_i2c a98000.i2c: GPI transfer failed: -5
```

The GENI SE's GPI/DMA engine is not restored by the driver's resume path, so *all*
I²C transfers fail. Two defences are in place:

1. **L28 `regulator-always-on`** — without it the controller loses power during
   s2idle and even a re-probe can't read the chip.
2. **`usr/lib/systemd/system-sleep/mi8-touch-resume`** — on `post|thaw` it re-binds
   `a98000.i2c` (which re-initialises GPI), then the touch driver, then restarts
   the USB gadget.

Historically (r27–r38) touch was moved to **i2c-gpio on GPIO33/34** to dodge this
entirely. That is the cleaner long-term fix; the DTS still carries the
`touch_i2c_gpio` pinctrl for it.

Watch out: `rtcwake -m freeze` bypasses systemd-sleep, so the hook does *not* run.
Test with `systemctl suspend` + a real power-key press.

## 3. Audio links — do not "improve" VoiceMMode1

```
dai-link-voicemmode1 { cpu { sound-dai = <&q6voicedai 1>; }; };
```

Adding a `platform` or `codec` subnode makes the whole card fail:

```
msm-snd-sdm845 sound: ASoC: failed to instantiate card -19
```

because `AIF1_PB` is already bound to `SLIM Playback 1` (and AIF2_PB to
`SLIM Playback 2`), so any codec reuse breaks registration. Leave it cpu-only.

`SLIMBUS_1_RX` cannot be started either: `AFE enable for port 0x4002 failed -22` —
this board only has the SLIMBUS_0 instance wired to the WCD9340.

## 4. Voice calls — solved in userspace

sdm845 calls go through `q6voiced`, not a normal PCM. It needs
`/usr/share/q6voiced/q6voiced.conf` (otherwise systemd skips it with
`ConditionPathExists=... was not met`). Correct content: `q6voice_card=0`,
`q6voice_device=4` (VoiceMMode1 = `hw:0,4`).

The earlier "no TX voice mixer" analysis was about the `VoiceMMode1` DPCM link —
that link stays **cpu-only** on purpose (never add platform/codec, see §3). Calls
are actually carried over **SLIMBUS_0 / AIF1** via `MultiMedia2` (`hw:0,1`), which
*does* have both directions:

- downlink: `SLIMBUS_0_RX Audio Mixer MultiMedia2 → SLIM RX0 MUX (AIF1_PB) → RX INT0_1 MIX1 INP0 (RX0) → earpiece`
- uplink: `AMIC → ADC3 → DEC0 → CDC_IF TX0 MUX → AIF1_CAP Mixer SLIM TX0 → SLIMBUS_0_TX → CS-VOICE → modem`

`mi8-callaudio-watch.service` polls `mmcli -m 0 --voice-list-calls` and calls
`mi8-callaudio.sh start|stop`. Two gotchas cost a lot of time:

1. **root cannot talk to the user's PulseAudio.** `pactl` must run as `user`
   (`runuser -u user -- env XDG_RUNTIME_DIR=/run/user/10000 ... pactl`).
   Otherwise it silently fails with `XDG_RUNTIME_DIR ... belongs to uid 10000`.
2. **Mixer control names** are `DEC0`, `ADC3`, `RX0 Digital` (not `DEC0 Volume`,
   `ADC3 Volume`, `RX0 Digital Volume`). Wrong names are swallowed by `|| true`.

Also note the service must **not** declare `Requires=modemmanager.service` — there
is no unit with that name on this system, so start fails with rc=5.

## 9. Discover / AppStream

- `libAppStreamQt.so.3` needs appstream 1.2.3 symbols; pmOS edge ships 1.2.1, so
  the backend fails to load. The device package pins `appstream=1.2.3-r0`.
- The AppStream catalog lives at `https://appstream.alpinelinux.org/data/edge/<repo>/Components-aarch64.xml.gz`.
  `main` is tiny (~8 KB); `community` is the real catalog (~5.7 MB). Put both under
  `/var/lib/swcatalog/xml/`. `appstream.alpinelinux.org` may be unreachable from the
  device; fetch on the host and push via SSH.
- Discover's apk backend calls `apk` through a KAuth helper, which returns non-zero
  if any apk trigger fails. On split images `postmarketos-mkinitfs` fails because
  `/boot` is empty (`boot-deploy: No kernel found`). The empty `/in-pmbootstrap`
  marker makes the trigger skip and `apk` return 0.
- Flatpak system operations need polkit authorization for the single `user` account
  (rule `49-mi8-flatpak.rules`), otherwise `Deploy not allowed for user`.

## 10. WPS Office on aarch64

The Flatpak `cn.wps.wps_365` (stable) SIGSEGVs immediately on this device.
Attempts that did not help: `QT_QPA_PLATFORM=xcb`, `QT_X11_NO_MITSHM=1`,
`QT_IM_MODULE=simple`, `--unshare=network`, exposing host fonts. strace shows the
crash after `/etc/resolv.conf` / `/etc/hosts` reads; gdb could not resolve the
stripped stack. Likely an upstream Flatpak/old-Qt5 incompatibility on ARM. Not fixed.

## 5. Charge limit is a moving target

Writing `0` to `pmi8998-charger/current_max` pauses charging, but the charger
driver **restores the default on every USB re-negotiation** (observed 1.4 A →
525 mA → back). A state-file based "I already paused" logic silently stops
working. The script therefore re-reads `current_max` on every timer tick and
re-asserts `0`. Note `status` still reads `Charging` — check `current_max`.

## 6. Suspend, wake sources and USB

- `pwrkey` and `rtc` are wake sources, but the RTC clock is at 1970, so
  `rtcwake` alarms do not fire reliably. Wake by power key.
- After s2idle the RNDIS gadget often does not come back; `mi8-touch-resume`
  restarts `usb-gadget-fixup.service` and the boot hook covers the rest.
- nftables input policy is `drop` and only `usb*` may reach 2323. To debug over
  Wi-Fi: `nft add rule inet filter input iifname "wlan*" tcp dport 2323 accept`.

## 7. Display brightness

AMOLED, no backlight class device. Brightness is DCS `0x51` via the panel driver;
`sd-bright` (or `brightnessctl`) writes it. The `clk-branch` WARNING during
brightness changes is expected noise.

## 8. Initramfs tweak

`postmarketos-initramfs` waits 10 s per attempt while scanning dynamic
partitions; on this device that is pure boot delay. The patch drops it to 1 s.
Remember to `pmbootstrap checksum postmarketos-initramfs` after patching or the
build aborts on a checksum mismatch.
