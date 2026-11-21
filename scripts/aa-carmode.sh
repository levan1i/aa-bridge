#!/bin/bash
# For boards whose AP interface is also their normal Wi-Fi (e.g. a Raspberry Pi's wlan0): start the Android Auto access
# point only once the car's USB host has configured our gadget. Until then the interface stays on its usual network, so
# the board is reachable at home. NetworkManager lets go of the interface for this boot only.
IFACE="${AA_AP_IFACE:-wlan0}"
i=0
while true; do
  for p in /sys/class/udc/*/state; do
    if [ "$(cat "$p" 2>/dev/null)" = configured ]; then
      echo "$(date '+%F %T') car USB configured after ${i}s: starting the access point on $IFACE"
      command -v nmcli >/dev/null && nmcli device set "$IFACE" managed no 2>/dev/null
      sleep 1
      systemctl start aa-hostapd aa-dnsmasq
      systemctl restart aa-bt
      exit 0
    fi
  done
  i=$((i + 1))
  sleep 1
done
