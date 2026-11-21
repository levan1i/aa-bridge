# Using another board

Tested in the car:

* **BeagleY-AI**, with a TP-Link UB500 Bluetooth adapter and a TP-Link Archer T2U Nano Wi-Fi adapter (its on-board Wi-Fi is
  2.4 GHz and its on-board Bluetooth is BLE-only).
* **Raspberry Pi 4 Model B** (4 GB, Raspberry Pi OS 12 "bookworm", 64-bit) with nothing added: on-board Wi-Fi and Bluetooth,
  USB-C to the car. See [below](#raspberry-pi-4b).

The other boards in the list are unverified.

## Requirements

1. **USB device mode** on a connector you can plug into the car, with Linux gadget support (`libcomposite`, FunctionFS).
2. **Wi-Fi: 5 GHz + AP mode.** Check with `iw phy <phy> info`: "Supported interface modes" must list `AP`, and 5 GHz
   channels must be present and not "no IR" in your regulatory domain. Without 5 GHz the phone refuses 1080p (docs/wifi.md).
3. **Bluetooth classic (BR/EDR)** with HFP; BLE-only controllers do not work for wireless Android Auto.
4. **Power**: the car's USB port gives ~5 V at a limited current. Boards that peak above it brown out and reboot.
5. CPU is not critical: video is forwarded without transcoding.

## Boards that may fit (unverified)

| Board | Wi-Fi / Bluetooth | Notes |
|---|---|---|
| Radxa Zero 3W | AP6256: dual-band, BT 5.0 | USB-C OTG |
| Raspberry Pi CM4 (wireless) + IO board | CYW43455: dual-band, BT 5.0 | same chip as the Pi 4B; gadget mode on the OTG port |
| Orange Pi Zero 2W | AP6256: dual-band, BT 5.0 | USB-C OTG, vendor kernel |
| Raspberry Pi Zero 2 W | 2.4 GHz only, BT 4.2 | lowest power; 720p only |

## What to change

| Setting | Where | BeagleY-AI value |
|---|---|---|
| USB device controller | found by itself when the board has only one; otherwise `AA_UDC=<name>` in `env` (list: `ls /sys/class/udc`) | `31000000.usb` |
| AP interface | `AA_AP_IFACE` in `/etc/beagle-aa-bridge/env`, `--iface` for `install.sh` | `wlan2` (USB adapter) |
| AP adapter driver | `AA_AP_DRIVER` in `env`, `--driver` for `install.sh` | `rtw88` |
| Bluetooth name | `AA_ALIAS` in `env`, `--bt-name` for `install.sh` | `Beagle Auto` |
| Bluetooth adapter | the code uses `hci0`; make sure the right controller is `hci0` | UB500 (RTL8761B) |

On boards with built-in Wi-Fi the `aa-mkap.sh` / `aa-iwd.sh` helpers (they work around `iwd` and a USB adapter at boot) are
usually unnecessary: skip `config/iwd-override.conf` and, if the interface already exists, `aa-mkap.sh` does nothing.
Please report what you had to change, and which parts of the install worked, so this list can become verified.

## Raspberry Pi 4B

Tested in an IM L6: phone video at 30 fps (1920x1080 frame), touch, media audio and track details, with the Pi powered by
the car's USB port alone (it did not reboot during the test).

1. USB device mode on the USB-C port: add `dtoverlay=dwc2,dr_mode=peripheral` under `[all]` in `/boot/firmware/config.txt`
   and reboot. `ls /sys/class/udc` then shows `fe980000.usb`; the bridge picks it up by itself.
2. Install with the on-board Wi-Fi as the access point:

   ```bash
   sudo scripts/install.sh --iface wlan0 --driver brcmfmac --bt-name "Pi Auto" --ap-in-car-only
   ```

* **USB-C is both power and data.** The Pi draws its power from the car through the same cable. It was enough on the test
  car; if the Pi reboots in the car, run `vcgencmd get_throttled` (anything but `0x0` means undervoltage) and feed 5 V into
  the GPIO header instead, with the cable's VBUS line to the car cut.
* **`--ap-in-car-only`.** The on-board Wi-Fi can only run one network at a time (one channel), and it is usually also how the
  Pi reaches the internet. With this option `aa-hostapd` and `aa-dnsmasq` do not start at boot. `aa-carmode` waits until the car's
  USB host has set up the gadget, then takes `wlan0` away from NetworkManager for that boot and starts the access point.
  At home (no car on the USB port) `wlan0` stays on its usual network, so the Pi can still be reached. Log: `/var/log/aa_carmode.log`.
* **5 GHz.** The CYW43455 runs the access point on channels 36-48 at 80 MHz (`iw list`: "AP" in the interface modes);
  52-64 need radar detection and the rest are off in most regulatory domains.
* **Desktop images.** PipeWire's WirePlumber registers the hands-free Bluetooth profiles itself, and `aa_bt.log` then shows
  `UUID already registered`. `install.sh` turns WirePlumber's Bluetooth support off (in `/etc/wireplumber`); log out or
  reboot afterwards.
