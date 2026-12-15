# macbook-pro-2016-2017-touchbar-linux

Linux support for the Touch Bar of the 2016 and 2017 MacBook Pros, the models
whose Touch Bar is driven by the Apple **T1** chip.

The Linux kernel already has Touch Bar drivers (`hid-appletb-kbd` and
`hid-appletb-bl`), but they only recognise the later **T2** chip. This project
adds eight small patches for the T1 and packages the result with DKMS, so the
drivers are built for your kernel and rebuilt on every kernel update.

| | |
|---|---|
| **What works** | Touch Bar lights up; media and brightness keys; Esc and F1–F12 while Fn is held; automatic dimming; mode and brightness control from sysfs; the bar comes back after suspend and hibernation; the ambient light sensor (automatic screen brightness) |
| **What does not** | Touch ID; custom graphics on the bar (see [Limitations](#limitations)) |
| **Tested on** | MacBookPro14,2 (13-inch, 2017), Fedora 45, kernel 7.3.8, on AC and on battery |
| **Expected to work, untested** | MacBookPro13,2, 13,3 and 14,3; other distributions with DKMS |
| **License** | GPL-2.0 |

The FaceTime camera on these models is also connected through the T1. It needs
no driver from this project: once the T1 is healthy, the standard `uvcvideo`
driver handles it.

## Contents

- [Which scenario are you in?](#which-scenario-are-you-in)
- [Requirements](#requirements)
- [Install](#install)
- [Verify](#verify)
- [Using the Touch Bar](#using-the-touch-bar)
- [Uninstall](#uninstall)
- [Limitations](#limitations)
- [How it works](#how-it-works)
- [Changelog](#changelog)
- [Credits and license](#credits-and-license)

More detail is in [`docs/`](docs):

- [`T1-FIRMWARE-RECOVERY.md`](docs/T1-FIRMWARE-RECOVERY.md): what to do when the T1 is stuck in recovery mode
- [`TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md): symptoms, causes and fixes
- [`HOW-IT-WORKS.md`](docs/HOW-IT-WORKS.md): the hardware, the patches and the packaging

## Which scenario are you in?

Run this first. It changes nothing and needs no root:

```
lsusb | grep 05ac
```

Or run the bundled diagnostic, which checks the same thing and more:

```
./tools/t1-check.sh
```

| | What you see | What it means | What to do |
|---|---|---|---|
| **A** | `05ac:8600 Apple, Inc. iBridge`, Touch Bar dark | The T1 is healthy. Only the driver is missing. | [Install](#install) this package. |
| **B** | `05ac:1281 Apple Mobile Device [Recovery Mode]` | The T1 has no working firmware. The Touch Bar and the camera are both dead. **No driver can fix this.** | Restore the firmware with macOS: [`T1-FIRMWARE-RECOVERY.md`](docs/T1-FIRMWARE-RECOVERY.md). Then you are in scenario A. |
| **C** | No Apple iBridge device at all | Not a T1 Mac, or a hardware fault. | This project cannot help. |
| **D** | `05ac:8102` and `05ac:8302` | A T2 Mac (2018 or later). | You do not need this package. The in-tree drivers already support the T2; see the [t2linux](https://t2linux.org) project. |
| **E** | Bar works, but holding Fn does not show F1–F12 | A key remapper (keyd, kmonad, kanata, …) has grabbed the keyboard and hides Fn from the driver. | [`TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md#fn-does-not-switch-to-the-function-keys) |
| **F** | Package installed, bar still dark | Another driver claimed the T1's control interface first, or the modules did not load. | [`TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md#the-bar-stays-dark) |
| **G** | Bar stopped working after a kernel update | DKMS could not rebuild the drivers (no network, or the patches no longer apply). | [`TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md#it-stopped-working-after-a-kernel-update) |

> **Before you install Linux on one of these Macs:** keep macOS, or at least a
> small macOS partition. In our case the T1 ended up in recovery mode
> (scenario B) after macOS was removed from the disk completely, and macOS was
> the only way we found to bring it back.

## Requirements

- A T1 MacBook Pro (see the table above) with the T1 in the healthy state
  (scenario A).
- A kernel that contains the in-tree Touch Bar drivers. They were added in the
  6.15 development cycle as far as we know; `prepare.sh` stops with a clear
  message if your kernel's source does not have them. Tested with 7.3.8 only.
- `dkms`, the kernel headers for your running kernel, `make`, `gcc`, `patch`,
  `curl`, `tar` and `xz`.
- Network access during the build. The build downloads the kernel source that
  matches your kernel (about 155 MB, once per kernel version) from
  `cdn.kernel.org` and checks it against kernel.org's published SHA-256 list.

Fedora:

```
sudo dnf install dkms kernel-devel-$(uname -r) make gcc patch curl tar xz
```

Debian and Ubuntu (untested):

```
sudo apt install dkms linux-headers-$(uname -r) build-essential patch curl xz-utils
```

Arch (untested):

```
sudo pacman -S dkms linux-headers base-devel curl
```

## Install

```
git clone https://github.com/malhejaily/macbook-pro-2016-2017-touchbar-linux.git
cd macbook-pro-2016-2017-touchbar-linux
./install.sh
sudo reboot
```

`install.sh` asks for your password through `sudo`. It:

1. copies the package to `/usr/src/t1-touchbar-0.1.3`;
2. installs `/etc/modprobe.d/t1-touchbar.conf` (a module load-order rule);
3. masks `systemd-backlight@backlight:appletb_backlight.service`, so systemd
   does not restore an old "dim" or "off" level at boot;
4. runs `dkms add`, `dkms build` and `dkms install`.

DKMS then rebuilds the drivers automatically whenever a new kernel is
installed.

If your distribution's kernel release string does not start with the upstream
version (for example some Debian kernels), tell the build which source to use:

```
sudo env T1TB_KSRC_VERSION=6.12.9 dkms build -m t1-touchbar -v 0.1.3
```

## Verify

After the reboot:

```
./tools/t1-check.sh
```

A healthy system prints `[ ok ]` on every line. By hand, the same checks are:

```
# both interfaces of the iBridge are bound to our drivers
for h in /sys/bus/hid/devices/*05AC:8600*; do
    echo "$(basename $h) -> $(basename $(readlink $h/driver))"
done
# expected:  ...8600.0003 -> hid-appletb-kbd
#            ...8600.0004 -> hid-appletb-bl

cat /sys/class/backlight/appletb_backlight/brightness     # 2 = on
```

Then look at the bar: it shows media and brightness keys, and switches to Esc
and F1–F12 while you hold Fn.

## Using the Touch Bar

### Modes

| Mode | Shows |
|---|---|
| `0` | Esc only |
| `1` | Esc and F1–F12 |
| `2` | Esc, brightness and media keys (default) |
| `3` | Off |

Holding **Fn** switches between modes 1 and 2 for as long as it is held.

Change the mode at runtime (replace the device name with yours; it is the
`...8600.0003` entry):

```
echo 1 | sudo tee /sys/bus/hid/drivers/hid-appletb-kbd/*05AC:8600*/mode
```

### Options

Set these in a file such as `/etc/modprobe.d/t1-touchbar-options.conf`, then
reboot:

```
# function keys by default, media keys while Fn is held
options hid-appletb-kbd mode=1
```

| Option | Default | Meaning |
|---|---|---|
| `hid-appletb-kbd mode` | `2` | Mode at start-up (table above) |
| `hid-appletb-kbd fntoggle` | `Y` | Fn switches between function and media keys |
| `hid-appletb-kbd autodim` | `Y` | Dim, then switch off, when idle |
| `hid-appletb-kbd dim_timeout` | `60` | Seconds of inactivity before the bar dims |
| `hid-appletb-kbd idle_timeout` | `15` | Seconds after dimming before the bar switches off |
| `hid-appletb-bl brightness` | `2` | Brightness at start-up: `0` off, `1` dim, `2` on |

`fntoggle`, `autodim` and the two timeouts can also be changed at runtime in
`/sys/module/hid_appletb_kbd/parameters/`.

### Brightness

```
echo 1 | sudo tee /sys/class/backlight/appletb_backlight/brightness   # 0 off, 1 dim, 2 on
```

Any key press or trackpad touch wakes the bar after it has dimmed.

## Uninstall

```
./install.sh --remove
sudo reboot
```

This removes the DKMS package, the modules and the modprobe rule, and unmasks
the systemd backlight service. The download
cache in `/var/cache/t1-touchbar` can be deleted by hand.

## Limitations

- **Ambient light sensor: polled only.** On the T1, the light sensor and the
  Touch Bar's display control share one HID interface, and only one driver
  can own it. Since 0.1.3 `hid-appletb-bl` exposes the sensor itself, as an
  IIO light device that is read on request (`in_illuminance_input`).
  `iio-sensor-proxy` uses it for automatic screen brightness. There is no
  IIO buffer or trigger, and the kernel's generic `hid-sensor-als` driver is
  not involved.
- **Touch ID** is not supported and is not expected to be. The T1 exposes no
  fingerprint device to the host: capture and matching happen inside the
  chip, behind Apple's private protocol.
- **No custom graphics.** The T1 draws the bar itself; the host can only pick
  one of the built-in layouts listed under [Modes](#modes).
- **Key remappers that grab the keyboard** (keyd and similar) stop the Fn
  switch from working. See
  [`TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md#fn-does-not-switch-to-the-function-keys).
- **Tested on one machine.** Reports from the other T1 models, other
  distributions and other kernel versions are welcome.
- **Suspend** is tested as far as the Touch Bar goes: it is blanked before a
  system sleep and restored after it. Getting these Macs to suspend and
  resume at all needs more than this package; see
  [`TROUBLESHOOTING.md`](docs/TROUBLESHOOTING.md#the-laptop-does-not-wake-from-suspend).
  The bar also came back after a hibernation (tested once, with 0.1.2).

## How it works

Eight patches on top of the in-tree drivers of your kernel:

1. [`0001`](patches/0001-HID-appletb-add-the-T1-iBridge.patch) adds the T1's
   USB ID (`05ac:8600`) to `hid-appletb-kbd` and `hid-appletb-bl`. The T1
   exposes the same HID controls as the T2, so no other change is needed to
   light the bar and make its keys work.
2. [`0002`](patches/0002-HID-appletb-kbd-watch-the-applespi-keyboard-for-Fn.patch)
   makes `hid-appletb-kbd` watch the internal SPI keyboard (`applespi`) for the
   Fn key. The in-tree driver only watches Apple USB keyboards, which is what
   T2 Macs have.

3. [`0003`](patches/0003-HID-appletb-kbd-do-not-switch-modes-from-the-input-handler.patch)
   moves the Fn layout switch out of the keyboard's input handler into a work
   item. Switching wakes the T1's USB link first, which can sleep, and an
   input handler must not sleep. Without this, pressing Fn while the link is
   runtime suspended freezes the system.

4. [`0004`](patches/0004-HID-appletb-kbd-leave-the-mode-alone-on-runtime-suspend.patch)
   stops the driver from changing the bar's mode when the T1's USB link is
   merely runtime suspended. Doing so deadlocked: the suspend routine asked
   to resume the device it was suspending.

5. [`0005`](patches/0005-HID-appletb-kbd-keep-looking-for-the-backlight-device.patch)
   makes the key driver retry its lookup of the backlight device. On the T1
   the backlight interface is probed after the key interface, so a single
   lookup at start-up usually fails.

6. [`0006`](patches/0006-HID-appletb-kbd-tell-the-T1-the-host-is-awake-after-system-sleep.patch)
   calls the T1's ACPI method `SOCW(1)` ("host is awake") on resume from
   system sleep and then sends the mode and brightness again. Without it the
   T1 keeps the bar dark after a suspend.

7. [`0007`](patches/0007-HID-appletb-kbd-do-not-let-the-T1-wake-the-system.patch)
   disables USB wake-up for the T1, which would otherwise wake the laptop
   again right after every suspend.

8. [`0008`](patches/0008-HID-appletb-bl-expose-the-T1-ambient-light-sensor.patch)
   exposes the ambient light sensor, which sits on the same interface as the
   display control, as a polled IIO light device.

A `modprobe` rule makes `hid-appletb-bl` load before `hid-sensor-hub`, which
would otherwise claim the shared interface.

[`HOW-IT-WORKS.md`](docs/HOW-IT-WORKS.md) has the details, including the HID
report descriptors of the T1.

## Changelog

### 0.1.3

- **The ambient light sensor is back.** Until now, installing this package
  cost you the sensor, because it shares a HID interface with the Touch Bar's
  display control. `hid-appletb-bl` now exposes it as an IIO light device
  ([`0008`](patches/0008-HID-appletb-bl-expose-the-T1-ambient-light-sensor.patch)),
  and `iio-sensor-proxy` picks it up, so automatic screen brightness works
  again. The sensor is read on request and sends nothing by itself.
  The modules now depend on the kernel's IIO core (`industrialio`), which
  distribution kernels provide.
  Tested on AC and on battery, after suspend and after a reboot.

### 0.1.2

- **Fixes the laptop waking itself a few seconds after every suspend.** With
  0.1.1 the T1 is told that the host is awake after a sleep, and it then used
  USB remote wake-up to bring the host back whenever it suspended, in a loop
  if the lid was closed. The driver now switches off wake-up for the T1
  ([`0007`](patches/0007-HID-appletb-kbd-do-not-let-the-T1-wake-the-system.patch)).
  The lid, the keyboard and the power button still wake the laptop.
  If you installed 0.1.1, update: `git pull && ./install.sh`, then reboot.

### 0.1.1

**If you installed 0.1.0, update:** `git pull && ./install.sh`, then reboot.
Version 0.1.0 can hang the Touch Bar, freeze the system and block suspend
when the laptop runs on battery with a power-saving profile, because that is
when USB autosuspend is enabled for the T1.

- **Fixes a deadlock when the T1's USB link is runtime suspended.** The
  driver's suspend routine tried to wake the link it was suspending and never
  returned. Afterwards the Touch Bar stopped responding and system suspend
  hung
  ([`0004`](patches/0004-HID-appletb-kbd-leave-the-mode-alone-on-runtime-suspend.patch)).
- **Fixes a system freeze when Fn was pressed in that state.** The Fn handler
  switched the bar's layout from a context where the kernel must not wait; it
  now hands the switch to a work item
  ([`0003`](patches/0003-HID-appletb-kbd-do-not-switch-modes-from-the-input-handler.patch)).
- **The Touch Bar now comes back after suspend.** It used to stay dark until
  a reboot. The T1 has to be told that the host is awake, through a firmware
  (ACPI) method that nothing in Linux called
  ([`0006`](patches/0006-HID-appletb-kbd-tell-the-T1-the-host-is-awake-after-system-sleep.patch)).
- **Fixes a dim or dark bar after boot.** The key driver gave up if the
  backlight driver had not started yet, which is the normal order on the T1;
  it now keeps looking for it
  ([`0005`](patches/0005-HID-appletb-kbd-keep-looking-for-the-backlight-device.patch)).
  The installer also stops systemd from saving and restoring the bar's
  brightness across reboots.
- `install.sh` now removes older installed versions of the package first.

### 0.1.0

- First release: T1 device ID, Fn switching through the SPI keyboard, DKMS
  packaging.

## Credits and license

The Touch Bar drivers are part of the Linux kernel and were written by Ronald
Tschalär, Kerem Karabay and Aditya Garg (see `MODULE_AUTHOR` in the driver
sources). This project only adds T1 support and packaging on top of their work.

Everything in this repository is licensed under the GNU General Public
License, version 2. See [`LICENSE`](LICENSE).

Apple, MacBook Pro, Touch Bar, Touch ID and FaceTime are trademarks of Apple
Inc. This project is not affiliated with or endorsed by Apple.
