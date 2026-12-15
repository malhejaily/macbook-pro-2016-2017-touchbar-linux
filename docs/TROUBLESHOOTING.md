# Troubleshooting

Start with the diagnostic. It is read-only and needs no root:

```
./tools/t1-check.sh
```

Each `[FAIL]` line names the scenario and points to a section below.

## Contents

- [The bar is dark and the package is not installed](#the-bar-is-dark-and-the-package-is-not-installed)
- [`lsusb` shows "Recovery Mode"](#lsusb-shows-recovery-mode)
- [The bar stays dark](#the-bar-stays-dark)
- [Fn does not switch to the function keys](#fn-does-not-switch-to-the-function-keys)
- [It stopped working after a kernel update](#it-stopped-working-after-a-kernel-update)
- [The build fails](#the-build-fails)
- [The bar is dim after boot](#the-bar-is-dim-after-boot)
- [The bar stops responding, Fn freezes the system, or suspend hangs (on battery)](#the-bar-stops-responding-fn-freezes-the-system-or-suspend-hangs-on-battery)
- [The bar is dark after suspend](#the-bar-is-dark-after-suspend)
- [The laptop wakes by itself right after suspending](#the-laptop-wakes-by-itself-right-after-suspending)
- [The laptop does not wake from suspend](#the-laptop-does-not-wake-from-suspend)
- [The bar switches off by itself](#the-bar-switches-off-by-itself)
- [Automatic screen brightness stopped working](#automatic-screen-brightness-stopped-working)
- [Collecting information for a bug report](#collecting-information-for-a-bug-report)

## The bar is dark and the package is not installed

`lsusb | grep 05ac` shows `05ac:8600 … iBridge`. The T1 is healthy and waiting
for a driver to tell it what to display. Install the package as described in
the [README](../README.md#install).

## `lsusb` shows "Recovery Mode"

`05ac:1281 Apple Mobile Device [Recovery Mode]` means the T1 has no working
firmware. Installing or reinstalling this package cannot help. Follow
[`T1-FIRMWARE-RECOVERY.md`](T1-FIRMWARE-RECOVERY.md).

## The bar stays dark

The package is installed and the T1 is healthy, but nothing lights up.

**1. Are the modules loaded?**

```
lsmod | grep appletb
```

If not, load them and look at the kernel log:

```
sudo modprobe hid-appletb-bl
sudo modprobe hid-appletb-kbd
sudo dmesg | grep -i appletb
```

**2. Which driver holds each interface?**

```
for h in /sys/bus/hid/devices/*05AC:8600*; do
    echo "$(basename $h) -> $(basename $(readlink $h/driver))"
done
```

Expected:

```
0003:05AC:8600.0003 -> hid-appletb-kbd
0003:05AC:8600.0004 -> hid-appletb-bl
```

If `…8600.0004` is bound to **`hid-sensor-hub`**, that driver loaded first and
took the interface that carries the Touch Bar's display control. Hand it over
by hand (use the device name from your output):

```
dev=0003:05AC:8600.0004
echo $dev | sudo tee /sys/bus/hid/drivers/hid-sensor-hub/unbind
echo $dev | sudo tee /sys/bus/hid/drivers/hid-appletb-bl/bind
sudo modprobe -r hid-appletb-kbd && sudo modprobe hid-appletb-kbd
```

If that lights the bar, the load-order rule is not taking effect at boot.
Check that it is installed and that the initramfs contains it:

```
cat /etc/modprobe.d/t1-touchbar.conf
sudo lsinitrd | grep -E 'hid-appletb|t1-touchbar'      # Fedora (dracut)
```

Then rebuild the initramfs and reboot:

```
sudo dracut -f                 # Fedora
sudo update-initramfs -u       # Debian, Ubuntu
sudo mkinitcpio -P             # Arch
```

**3. Is the installed driver the patched one?**

```
modinfo hid_appletb_kbd | grep -i 8600
```

No output means `modprobe` is picking up your distribution's unpatched in-tree
module. Run `./install.sh` again, then check `modinfo -n hid_appletb_kbd`: the
path should be under `extra/` or `updates/`, not `kernel/drivers/hid/`.

**4. Is the backlight simply off?**

```
cat /sys/class/backlight/appletb_backlight/brightness
echo 2 | sudo tee /sys/class/backlight/appletb_backlight/brightness
cat /sys/bus/hid/drivers/hid-appletb-kbd/*05AC:8600*/mode      # 3 means "off"
```

## Fn does not switch to the function keys

The bar shows the media keys and they work, but holding Fn changes nothing.

**Cause 1: a key remapper has grabbed the keyboard.** Tools such as keyd,
kmonad, kanata, xremap and the interception tools take exclusive ownership of
the keyboard so they can rewrite its events. While a keyboard is grabbed, the
kernel delivers its events only to the grabbing program, so the Touch Bar
driver never sees the Fn key.

Test it by stopping the remapper for a moment:

```
sudo systemctl stop keyd      # or whichever tool you use
```

If Fn now works, your options are:

- do without the remapper;
- exclude the internal keyboard ("Apple SPI Keyboard") from the remapper's
  configuration and apply it only to external keyboards;
- for simple one-to-one remaps such as Caps Lock to Esc, use a method that
  does not grab the device, for example a udev `hwdb` keymap or your desktop's
  keyboard options;
- set `options hid-appletb-kbd mode=1` to show the function keys permanently,
  and give up the media keys on the bar.

**Cause 2: the driver is not attached to the internal keyboard.**

```
grep -A4 'Name="Apple SPI Keyboard"' /proc/bus/input/devices | grep Handlers
```

The line must contain `tbkbd`. If it does not, the installed
`hid-appletb-kbd` lacks patch 0002, or the internal keyboard is not driven by
`applespi`. Reinstall with `./install.sh` and check again.

**Cause 3: the Fn switch is turned off.**

```
cat /sys/module/hid_appletb_kbd/parameters/fntoggle      # must be Y
```

## It stopped working after a kernel update

DKMS rebuilds the drivers for each new kernel. That build needs to download
the matching kernel source, so it fails without network access.

```
dkms status                       # is t1-touchbar "installed" for the running kernel?
sudo dkms autoinstall             # rebuild for the running kernel, with network up
sudo reboot
```

If the build fails, see the next section.

## The build fails

Read the build log. DKMS prints its path when a build fails; it is normally:

```
sudo cat /var/lib/dkms/t1-touchbar/0.1.3/build/make.log
```

Messages from `prepare.sh` (the download and patch step) are in that log too.
Running the step by hand shows them directly:

```
sudo /usr/src/t1-touchbar-0.1.3/prepare.sh $(uname -r)
```

| Message | Cause and fix |
|---|---|
| `prepare.sh: checksum mismatch or not listed for linux-X.Y.Z.tar.xz` | kernel.org has no tarball with that exact version. Your distribution's kernel release string does not match an upstream release. Set `T1TB_KSRC_VERSION` to the upstream version your kernel is based on. |
| `prepare.sh: cannot derive an upstream version …` | Same cause, same fix. |
| `curl: (6) Could not resolve host` | No network during the build. Connect and run `sudo dkms autoinstall`. |
| `prepare.sh: linux-X.Y.Z has no hid-appletb drivers; this kernel is too old` | The kernel predates the in-tree Touch Bar drivers. Use a newer kernel. |
| `patch: **** … FAILED` or `Hunk … FAILED` | The in-tree drivers changed in a newer kernel and the patches need updating. Please open an issue with your kernel version. |
| Compiler errors in `hid-appletb-*.c` | The kernel headers do not match the downloaded source (for example a heavily patched distribution kernel). Please open an issue. |

To pass `T1TB_KSRC_VERSION` to DKMS:

```
sudo env T1TB_KSRC_VERSION=6.12.9 dkms build -m t1-touchbar -v 0.1.3 --force
sudo dkms install -m t1-touchbar -v 0.1.3 --force
```

## The bar is dim after boot

Fixed in 0.1.1. Two things caused it: systemd restored the brightness level
saved at the last shutdown (which may have been "dim" or "off"), and the key
driver had started without its backlight partner, so nothing raised it again.
Update and reinstall. To set the level by hand:

```
echo 2 | sudo tee /sys/class/backlight/appletb_backlight/brightness
```

## The bar stops responding, Fn freezes the system, or suspend hangs (on battery)

All three are one bug in version 0.1.0, fixed in 0.1.1. With USB autosuspend
enabled for the T1 (power-saving profiles do this on battery), the driver
deadlocked the first time the T1's USB link went to sleep. To confirm:

```
cat /sys/bus/usb/devices/1-3/power/runtime_status      # "suspending" = stuck
```

A stuck system needs a reboot, and the shutdown may hang too; hold the power
button if it does. Then update: `git pull && ./install.sh`, and reboot.

## The bar is dark after suspend

Fixed in 0.1.1. The T1 has to be told that the host is awake after a system
sleep; version 0.1.0 did not do that, and the bar stayed dark until a reboot
while every setting read "on". Update and reinstall.

If it still happens, look for a warning from the wake call:

```
sudo dmesg | grep -i SOCW
```

## The laptop wakes by itself right after suspending

Fixed in 0.1.2. With 0.1.1 the T1 woke the laptop a few seconds after every
suspend (the keyboard backlight comes back on; with the lid closed it
suspends and wakes in a loop). To confirm that the T1 is the source:

```
sudo grep -E '^(name|1-3) ' /sys/kernel/debug/wakeup_sources     # event_count grows per wake-up
cat /sys/bus/usb/devices/1-3/power/wakeup                        # should read "disabled"
```

As a stop-gap until you update:

```
echo disabled | sudo tee /sys/bus/usb/devices/1-3/power/wakeup
```

## The laptop does not wake from suspend

This is outside the Touch Bar driver, but anyone running Linux on these Macs
meets it. What we found on a MacBookPro14,2 with kernel 7.3.8:

- **The Apple SSD must not enter its deepest power state.** Otherwise the
  laptop goes to sleep and never comes back. A udev rule fixes it:

  ```
  # /etc/udev/rules.d/99-nvme-no-d3cold.rules
  ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x106b", ATTR{device}=="0x2003", ATTR{d3cold_allowed}="0"
  ```

- **The Thunderbolt controllers often fail to resume**, and the kernel can
  stall or crash while trying to recover them. We do not have a reliable fix
  for this yet.
- **Version 0.1.0 of this package could itself block suspend** on battery
  (see [above](#the-bar-stops-responding-fn-freezes-the-system-or-suspend-hangs-on-battery)).
  Update to 0.1.1.

## The bar switches off by itself

That is the automatic dimming: after 60 seconds without keyboard or trackpad
activity the bar dims, and 15 seconds later it switches off. Any key press or
trackpad touch wakes it. To change or disable it:

```
echo N   | sudo tee /sys/module/hid_appletb_kbd/parameters/autodim
echo 300 | sudo tee /sys/module/hid_appletb_kbd/parameters/dim_timeout
```

To make it permanent, put `options hid-appletb-kbd autodim=N` in a file under
`/etc/modprobe.d/`.

## Automatic screen brightness stopped working

Fixed in 0.1.3. The ambient light sensor shares a HID interface with the
Touch Bar's display control, and up to 0.1.2 this package took the interface
away from the sensor. Update with `git pull && ./install.sh` and reboot.

To check the sensor:

```sh
grep -l appletb-als /sys/bus/iio/devices/*/name        # the device exists
cat /sys/bus/iio/devices/iio:device0/in_illuminance_input   # lux; use the device found above
monitor-sensor                                         # from iio-sensor-proxy
```

The value should fall to about 0 when you cover the sensor next to the camera.
If there is no `appletb-als` device, check that the display-control interface
is bound to `hid-appletb-bl` (see
[The bar stays dark](#the-bar-stays-dark)).

## Collecting information for a bug report

Please include the output of:

```
./tools/t1-check.sh
uname -r
cat /sys/class/dmi/id/product_name
dkms status
sudo dmesg | grep -iE 'appletb|ibridge|05ac'
```

Check the output for serial numbers before you post it. `dmesg` prints the
T1's serial number on the line that starts with `SerialNumber:`; remove it.
