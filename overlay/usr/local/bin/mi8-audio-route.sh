#!/bin/sh
# Route MultiMedia1 (hw:0,0) to the speaker amp via QUAT_MI2S_RX.
# Needed because UCM cannot import on this kernel/driver combo.
i=0
while [ ! -e /dev/snd/controlC0 ] && [ $i -lt 15 ]; do sleep 1; i=$((i+1)); done
[ -e /dev/snd/controlC0 ] || exit 0
amixer -c 0 cset "name='QUAT_MI2S_RX Audio Mixer MultiMedia1'" 1 >/dev/null 2>&1
exit 0
