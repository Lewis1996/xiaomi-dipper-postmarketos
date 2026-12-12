#!/bin/sh
# 只保留 Plasma 桌面：清掉 phosh/GNOME 残留和重复输入法
# 新装镜像里通常已经没有这些包，这里是幂等兜底。
apk del \
    postmarketos-ui-phosh postmarketos-ui-gnome-mobile gnome-mobile-extensions-app \
    phosh-mobile-settings phosh-mobile-settings-lang phosh-mobile-settings-libs \
    phosh-tour phosh-tour-lang phosh-tour-systemd phosh-schemas stevia-schemas \
    chatty gnome-calculator gnome-calendar gnome-clocks gnome-console gnome-contacts \
    gnome-maps gnome-control-center gnome-initial-setup gnome-remote-desktop \
    gnome-browser-connector gnome-text-editor gnome-weather gnome-user-share \
    nautilus postmarketos-tweaks postmarketos-tweaks-setting-definitions \
    evolution-data-server msgraph \
    ibus ibus-gtk3 ibus-gtk4 ibus-lang ibus-libpinyin ibus-pyc \
    >/dev/null 2>&1 || true
exit 0
