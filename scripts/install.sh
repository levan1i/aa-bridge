#!/bin/bash
# Install the bridge (tested on a BeagleY-AI and a Raspberry Pi 4B, Debian 12). Run as root from a checkout of this repo:
#   sudo scripts/install.sh [--iface wlan2] [--driver rtw88] [--ssid WirelessAADongle] [--channel 36] [--country GE]
#                           [--bt-name "Beagle Auto"] [--ap-in-car-only]
#   Raspberry Pi 4B, on-board Wi-Fi:  sudo scripts/install.sh --iface wlan0 --driver brcmfmac --bt-name "Pi Auto" --ap-in-car-only
#   --ap-in-car-only  the AP interface is also the board's normal Wi-Fi: start the AP only when the car is on USB
#   sudo scripts/install.sh --update     new code only: no packages, no network or Wi-Fi changes, restarts aa-bt and standalone
# Re-running is safe: an existing /etc/beagle-aa-bridge/env (and its Wi-Fi password) is kept, so --iface, --driver,
# --ssid and --bt-name only take effect on the first install; edit the env file to change them later.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run as root (sudo)"; exit 1; }
SRC=$(cd "$(dirname "$0")/.." && pwd)
DEST=/opt/beagle-aa-bridge
CONF=/etc/beagle-aa-bridge
IFACE=wlan2; DRIVER=rtw88; SSID=WirelessAADongle; CHANNEL=36; COUNTRY=GE; BTNAME="Beagle Auto"; CARONLY=0; UPDATE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --iface) IFACE=$2; shift 2;; --driver) DRIVER=$2; shift 2;; --ssid) SSID=$2; shift 2;;
    --bt-name) BTNAME=$2; shift 2;; --ap-in-car-only) CARONLY=1; shift;;
    --channel) CHANNEL=$2; shift 2;; --country) COUNTRY=$2; shift 2;;
    --update) UPDATE=1; shift;;
    *) echo "unknown option $1"; exit 1;;
  esac
done
if [ "$UPDATE" = 1 ]; then
  [ -f "$CONF/env" ] && [ -d "$DEST/gen" ] || { echo "not installed yet: run without --update"; exit 1; }
  cp -a "$SRC/src" "$SRC/data" "$SRC/scripts" "$SRC/tools" "$DEST/"
  install -m 755 "$SRC/scripts/aa-mkap.sh" "$SRC/scripts/aa-iwd.sh" "$SRC/scripts/aa-carmode.sh" /usr/local/sbin/
  cp "$SRC"/systemd/*.service /etc/systemd/system/
  [ -f /etc/systemd/system/aa-carmode.service ] && cp "$SRC/systemd/optional/aa-carmode.service" /etc/systemd/system/
  systemctl daemon-reload
  systemctl restart aa-bt standalone
  systemctl --no-pager --lines=0 status aa-bt standalone | grep -E "^●|Active:" || true
  exit 0
fi
# centre channel of the 80 MHz block that contains the primary channel (UNII-1: 36-48 -> 42, UNII-3: 149-161 -> 155)
case "$CHANNEL" in 36|40|44|48) VHT=42;; 52|56|60|64) VHT=58;; 100|104|108|112) VHT=106;; 149|153|157|161) VHT=155;; *) echo "use a 5 GHz channel (36-48, 52-64, 100-112, 149-161)"; exit 1;; esac

echo "== packages"
apt-get update -qq
apt-get install -y python3-protobuf protobuf-compiler python3-cryptography python3-dbus-next \
    hostapd dnsmasq bluez bluez-tools iw git openssl python3-usb libspeexdsp1
systemctl disable --now hostapd dnsmasq 2>/dev/null || true   # the stock services would fight ours

echo "== files -> $DEST"
mkdir -p "$DEST"
cp -a "$SRC/src" "$SRC/data" "$SRC/scripts" "$SRC/tools" "$DEST/"
[ -d "$DEST/gen" ] && [ -f "$DEST/certs/hu_key.pem" ] || {
  [ -d "$SRC/gen" ] && [ -f "$SRC/certs/hu_key.pem" ] || "$SRC/scripts/fetch-assets.sh"
  cp -a "$SRC/gen" "$SRC/certs" "$DEST/"
}
install -m 755 "$SRC/scripts/aa-mkap.sh" "$SRC/scripts/aa-iwd.sh" "$SRC/scripts/aa-carmode.sh" /usr/local/sbin/

echo "== config -> $CONF"
mkdir -p "$CONF"
if [ ! -f "$CONF/env" ]; then
  PSK=$(openssl rand -hex 12)
  cat > "$CONF/env" <<ENV
# Read by the services. The phone learns SSID/password over Bluetooth, you never type them on the phone.
AA_SSID=$SSID
AA_KEY=$PSK
AA_AP_IFACE=$IFACE
AA_AP_DRIVER=$DRIVER
AA_ALIAS="$BTNAME"
# AA_DPI=160
# AA_CALLS=1    # phone calls through the car, see docs/calls.md
# AA_TEST=1     # accept test frames from tools/carpoke.py
# AA_RES=3      # force an Android Auto video size instead of following the car (1/2/3 landscape, 5/6/7 portrait)
ENV
  chmod 600 "$CONF/env"
fi
set -a; . "$CONF/env"; set +a
sed -e "s/@IFACE@/$AA_AP_IFACE/" -e "s/@COUNTRY@/$COUNTRY/" -e "s/@CHANNEL@/$CHANNEL/" \
    -e "s/@VHT_CENTER@/$VHT/" -e "s/@SSID@/$AA_SSID/" -e "s/@PSK@/$AA_KEY/" \
    "$SRC/config/hostapd-aa.conf.in" > "$CONF/hostapd.conf"
chmod 600 "$CONF/hostapd.conf"
sed -e "s/^interface=.*/interface=$AA_AP_IFACE/" "$SRC/config/dnsmasq-aa.conf" > "$CONF/dnsmasq.conf"
mkdir -p /etc/systemd/network
sed -e "s/^Name=.*/Name=$AA_AP_IFACE/" "$SRC/config/00-aa-unmanaged.network" > /etc/systemd/network/00-aa-unmanaged.network
mkdir -p /etc/systemd/system/bluetooth.service.d
cp "$SRC/config/bluetooth-override.conf" /etc/systemd/system/bluetooth.service.d/aa-override.conf
if command -v wireplumber >/dev/null; then
  # a desktop's PipeWire/WirePlumber registers the HFP/HSP profiles itself ("UUID already registered" in aa_bt.log)
  mkdir -p /etc/wireplumber/bluetooth.lua.d /etc/wireplumber/wireplumber.conf.d
  echo "bluez_monitor.enabled = false" > /etc/wireplumber/bluetooth.lua.d/80-aa-bridge-no-bt.lua                 # 0.4
  printf 'wireplumber.profiles = {\n  main = {\n    monitor.bluez = disabled\n  }\n}\n' \
      > /etc/wireplumber/wireplumber.conf.d/80-aa-bridge-no-bt.conf                                              # 0.5
  echo "WirePlumber: Bluetooth audio turned off (it takes the hands-free profiles); log out or reboot to apply"
fi
if [ "$CARONLY" = 0 ] && command -v nmcli >/dev/null; then
  mkdir -p /etc/NetworkManager/conf.d       # NetworkManager must leave a dedicated AP interface alone
  printf '[keyfile]\nunmanaged-devices=interface-name:%s\n' "$AA_AP_IFACE" > /etc/NetworkManager/conf.d/aa-unmanaged.conf
  nmcli general reload 2>/dev/null || true
elif [ -f /etc/NetworkManager/conf.d/aa-unmanaged.conf ]; then
  rm -f /etc/NetworkManager/conf.d/aa-unmanaged.conf; nmcli general reload 2>/dev/null || true
fi

echo "== services"
cp "$SRC"/systemd/*.service /etc/systemd/system/
if [ "$CARONLY" = 1 ]; then
  cp "$SRC/systemd/optional/aa-carmode.service" /etc/systemd/system/
  AP="aa-carmode"
else
  rm -f /etc/systemd/system/aa-carmode.service
  AP="aa-hostapd aa-dnsmasq"
fi
systemctl daemon-reload
systemctl restart bluetooth
[ "$CARONLY" = 1 ] && systemctl disable aa-hostapd aa-dnsmasq 2>/dev/null || true   # aa-carmode starts them in the car
systemctl enable $AP aa-bt-agent aa-bt standalone
systemctl restart $AP aa-bt-agent aa-bt standalone     # restart: picks up new config/password on re-runs
sleep 3
systemctl --no-pager --lines=0 status $AP aa-bt-agent aa-bt standalone | grep -E "^●|Active:" || true
echo
echo "Done. Wi-Fi SSID: $AA_SSID   password: $AA_KEY   (kept in $CONF/env)"
echo "Pair the phone with Bluetooth device '${AA_ALIAS:-Beagle Auto}', plug the board into the car's USB port."
if [ "$CARONLY" = 1 ]; then
  echo "The access point on $AA_AP_IFACE starts only when the car is on USB (log: /var/log/aa_carmode.log)."
fi
echo "Logs: /var/log/standalone.log  /var/log/aa_bt.log"
