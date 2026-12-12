#!/bin/sh
# mi8-firstboot.sh — 首次开机的一次性收尾（现在只做标记 + 自我禁用）。
# 早期版本在这里安装离线 ibus apk；UI 改为 Plasma Keyboard 后 apks/ 已移除。
set -u
STAMP=/var/lib/mi8-firstboot.done
[ -f "$STAMP" ] && exit 0

mkdir -p /var/lib && : > "$STAMP"
systemctl disable mi8-firstboot.service >/dev/null 2>&1 || true
logger -t mi8-firstboot "first boot housekeeping done"
exit 0
