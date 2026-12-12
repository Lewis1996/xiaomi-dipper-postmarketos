#!/bin/bash
# apply-overlay.sh — 把 overlay/ 里的全部修复应用到一张 rootfs 镜像上
# 用法: ./apply-overlay.sh <rootfs.img> [输出镜像路径]
set -euo pipefail

SRC=${1:?用法: apply-overlay.sh <rootfs.img> [out.img]}
OUT=${2:-}
HERE=$(cd "$(dirname "$0")" && pwd)
OV=$HERE/overlay
M=$(mktemp -d /tmp/mi8ov.XXXXXX)

[ -d "$OV" ] || { echo "缺少 overlay 目录"; exit 1; }

cleanup() { umount "$M" 2>/dev/null || true; rmdir "$M" 2>/dev/null || true; }
trap cleanup EXIT

echo "== 挂载 $SRC =="
mount -o loop "$SRC" "$M"

echo "== 复制文件 =="
# /lib 在镜像里是 -> usr/lib 的软链，直接 cp 会报错，先排除再单独落到 usr/lib
tar -C "$OV" -cf - --exclude=./lib . | tar -C "$M" -xf -
if [ -d "$OV/lib/firmware" ]; then
    mkdir -p "$M/usr/lib/firmware"
    cp -a "$OV/lib/firmware/." "$M/usr/lib/firmware/"
fi

# Mi 8 boots from an Android boot.img, there is no ext2 /boot partition.
# pmOS --split images add a /boot fstab line that makes systemd enter emergency.
# 删掉 pmOS --split 生成的假 /boot 行，并把根分区 UUID 改成镜像真实 UUID
if [ -f "$M/etc/fstab" ]; then
    UUID=$(tune2fs -l "$SRC" 2>/dev/null | awk '/^Filesystem UUID/{print $3}')
    grep -v ' /boot ' "$M/etc/fstab" > /tmp/mi8.fstab || true
    [ -n "$UUID" ] && sed -i "s|^UUID=[0-9a-f-]* / ext4|UUID=$UUID / ext4|" /tmp/mi8.fstab
    cat /tmp/mi8.fstab > "$M/etc/fstab"
fi

echo "== 系统级 enable 链接 =="
SYS=$M/etc/systemd/system
mkdir -p "$SYS/multi-user.target.wants" "$SYS/timers.target.wants"
for u in mi8-telnetd.service mi8-charge-limit.service mi8-mic-route.service mi8-firstboot.service mi8-resize-root.service mi8-audio-route.service mi8-desktop-clean.service; do
    [ -f "$SYS/$u" ] && ln -sf "/etc/systemd/system/$u" "$SYS/multi-user.target.wants/$u"
done
for u in iio-sensor-proxy.service; do
    [ -f "$SYS/$u" ] && ln -sf "/etc/systemd/system/$u" "$SYS/multi-user.target.wants/$u"
    [ -f "$M/usr/lib/systemd/system/$u" ] && ln -sf "/usr/lib/systemd/system/$u" "$SYS/multi-user.target.wants/$u"
done
ln -sf /dev/null "$SYS/gdm.service" 2>/dev/null || true
# gdm 被屏蔽，display-manager 必须指向 greetd
ln -sf /usr/lib/systemd/system/plasma-mobile.service "$SYS/display-manager.service"

for t in mi8-charge-limit.timer usb-gadget-fixup.timer; do
    [ -f "$SYS/$t" ] && ln -sf "/etc/systemd/system/$t" "$SYS/timers.target.wants/$t"
done

echo "== 屏蔽 usb-signaller（否则 Windows 看不到 RNDIS）=="
for u in usb-signaller.service usb-signaller-developer-mode.service \
         usb-signaller-mtp-mode.service usb-signaller-tethering-mode.service; do
    ln -sf /dev/null "$SYS/$u"
done

echo "== 用户级 enable 链接 =="
UD=$M/home/user/.config/systemd/user
mkdir -p "$UD/graphical-session.target.wants" "$UD/default.target.wants"
for u in mi8-ambient.service mi8-callaudio.service mi8-power.service; do
    [ -f "$UD/$u" ] && ln -sf "/home/user/.config/systemd/user/$u" "$UD/graphical-session.target.wants/$u"
done
[ -f "$UD/mi8-callaudio.service" ] && ln -sf "/home/user/.config/systemd/user/mi8-callaudio.service" "$UD/default.target.wants/mi8-callaudio.service"

# 去掉刘海遮罩（用户要求）
rm -f "$UD/mi8-notch-mask.service" "$UD/graphical-session.target.wants/mi8-notch-mask.service" 2>/dev/null || true
rm -f "$M/usr/bin/mi8-notch-mask" 2>/dev/null || true

# 桌面只保留 Plasma 应用
for d in org.gnome.Settings.desktop org.gnome.Contacts.desktop org.gnome.clocks.desktop \
         mobi.phosh.MobileSettings.desktop mobi.phosh.MobileSettings.nobuiltins.desktop \
         org.gnome.Calls.desktop; do
    rm -f "$M/usr/share/applications/$d" 2>/dev/null || true
done
# 其余 GNOME / phosh 启动项一律去掉，桌面只保留 Plasma
rm -f "$M"/usr/share/applications/gnome-*.desktop \
      "$M"/usr/share/applications/org.gnome.*.desktop \
      "$M"/usr/share/applications/mobi.phosh*.desktop \
      "$M"/usr/share/applications/xdg-desktop-portal-gnome.desktop \
      "$M"/usr/share/applications/xdg-desktop-portal-phosh.desktop 2>/dev/null || true

echo "== 属主/权限 =="
chown -R 10000:10000 "$M/home/user/.config" 2>/dev/null || true
chown 10000:0 "$M/home/user" 2>/dev/null || true
chmod 755 "$M"/usr/local/bin/mi8-*.sh 2>/dev/null || true
# environment.d 不接受空的 LC_ALL
[ -f "$M/usr/lib/environment.d/99-environment.conf" ] && sed -i '/^LC_ALL=/d' "$M/usr/lib/environment.d/99-environment.conf"
chmod 644 "$M"/etc/systemd/system/mi8-*.service 2>/dev/null || true
chmod 644 "$M"/etc/pulse/default.pa.d/*.pa 2>/dev/null || true

echo "== 校验 =="
test -f "$M/usr/local/bin/mi8-charge-limit.sh" && echo "  ok charge-limit"
test -f "$M/usr/share/alsa/ucm2/Xiaomi/dipper/HiFi.conf" && echo "  ok UCM"
test -f "$M/lib/firmware/tas2557_uCDSP.bin" && echo "  ok tas2557 firmware"
test -f "$M/etc/phrog/greetd-config.toml" && echo "  ok greetd config"

sync
umount "$M"
trap - EXIT
rmdir "$M" 2>/dev/null || true

if [ -n "$OUT" ]; then
    echo "== 输出 $OUT =="
    cp "$SRC" "$OUT"
fi
echo DONE
