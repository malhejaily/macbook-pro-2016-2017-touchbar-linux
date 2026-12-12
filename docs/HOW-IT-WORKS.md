# How it works

Background for anyone who wants to review, extend or upstream this work.
Everything here was observed on a MacBookPro14,2 with kernel 7.3.8.

## Contents

- [The hardware](#the-hardware)
- [The HID interfaces](#the-hid-interfaces)
- [What the in-tree drivers do](#what-the-in-tree-drivers-do)
- [Patch 0001: the device ID](#patch-0001-the-device-id)
- [Patch 0002: the Fn key](#patch-0002-the-fn-key)
- [Binding order and `hid-sensor-hub`](#binding-order-and-hid-sensor-hub)
- [The build](#the-build)
- [Upstreaming](#upstreaming)
- [Prior work](#prior-work)

## The hardware

The 2016 and 2017 Touch Bar MacBook Pros contain an Apple **T1**, a small
ARM system that runs its own firmware and owns the Touch Bar, the Touch ID
sensor and the FaceTime camera. The main (Intel) system talks to it over an
internal USB connection. The T1 appears there as one composite device:

```
05ac:8600  Apple, Inc. iBridge
```

| Interface | Class | Linux driver | Purpose |
|---|---|---|---|
| 0, 1 | Video (UVC) | `uvcvideo` | FaceTime HD camera |
| 2 | HID | `hid-appletb-kbd` (this package) | Touch Bar keys and layout ("mode") |
| 3 | HID | `hid-appletb-bl` (this package) | Touch Bar display control; ambient light sensor |

The T1 draws the Touch Bar itself. The host cannot send pixels; it selects one
of a few built-in layouts and sets the brightness. Touches on the bar arrive as
ordinary key presses on interface 2.

If the T1 has no working firmware it enumerates as `05ac:1281` instead, with
none of these interfaces. See
[`T1-FIRMWARE-RECOVERY.md`](T1-FIRMWARE-RECOVERY.md).

For comparison, the later **T2** Macs expose the Touch Bar as two separate USB
devices, `05ac:8302` (keys and mode) and `05ac:8102` (backlight). Those are the
only IDs the in-tree drivers list.

## The HID interfaces

Summaries of the report descriptors
(`/sys/bus/hid/devices/*05AC:8600*/report_descriptor`).

**Interface 2** (HID device `…8600.0003`, 83 bytes): one application
collection, Generic Desktop / Keyboard.

| Report | Type | Content |
|---|---|---|
| 1 | Input | Standard boot-style keyboard report: 8 modifier bits, 6 key codes (usage page `0x07`) |
| 1 | Output | 5 LED bits |
| 2 | Output | 1 byte, usage `0x00ff0004`: the **Touch Bar mode** |

**Interface 3** (HID device `…8600.0004`, 634 bytes): two application
collections.

| Collection | Content |
|---|---|
| Sensor (`0x0020:0x0041`, ambient light) | A standard HID sensor collection with feature reports for reporting state, power state, change sensitivity and so on. This is what `hid-sensor-hub` binds to. |
| Vendor (`0xff12:0x0001`) | Feature reports 2 to 5 and input report 6. **Feature report 2** contains usages `0xff120020` and `0xff120021`, which the backlight driver uses. |

## What the in-tree drivers do

Both live in `drivers/hid/` and are enabled by `CONFIG_HID_APPLETB_KBD` and
`CONFIG_HID_APPLETB_BL`. Fedora 45 does not enable them.

**`hid-appletb-kbd`**

- At probe, looks up the mode field with
  `hid_find_field(hdev, HID_OUTPUT_REPORT, HID_GD_KEYBOARD, 0x00ff0004)` and
  returns `-ENODEV` if the device has none.
- Sets the mode (0 Esc, 1 function keys, 2 media keys, 3 off) by writing that
  output report. Exposes it as the sysfs attribute `mode`.
- Translates the function-key codes to media-key codes when the bar is in
  media mode.
- Registers an **input handler** on the Mac's internal keyboard and trackpad.
  It uses their events to reset the dimming timer, and it watches `KEY_FN` to
  switch between the function and media layouts while Fn is held.
- Dims and switches off the bar through the `appletb_backlight` device.

**`hid-appletb-bl`**

- At probe, looks up usages `0xff120020` and `0xff120021` in a feature report
  and returns `-ENODEV` if either is missing.
- Registers the backlight device `appletb_backlight` with three levels: off,
  dim and on.

Because both drivers find their controls by usage, they do not depend on the
T2's device layout. That is what makes T1 support a small change.

## Patch 0001: the device ID

[`0001-HID-appletb-add-the-T1-iBridge.patch`](../patches/0001-HID-appletb-add-the-T1-iBridge.patch)

- defines `USB_DEVICE_ID_APPLE_IBRIDGE` (`0x8600`) in `hid-ids.h`;
- adds it to the ID table of `hid-appletb-kbd`;
- adds it to the ID table of `hid-appletb-bl`.

The T1 presents both HID interfaces under one USB ID, so each driver is
offered both interfaces. Each one takes the interface that has its usages and
declines the other with `-ENODEV`:

| | Interface 2 (`.0003`) | Interface 3 (`.0004`) |
|---|---|---|
| `hid-appletb-kbd` | binds (has usage `0x00ff0004`) | declines |
| `hid-appletb-bl` | declines | binds (has `0xff120020/21`) |

With only this patch the bar lights up, shows the media layout and its keys
work.

## Patch 0002: the Fn key

[`0002-HID-appletb-kbd-watch-the-applespi-keyboard-for-Fn.patch`](../patches/0002-HID-appletb-kbd-watch-the-applespi-keyboard-for-Fn.patch)

The driver's input handler matches devices with `BUS_USB`, Apple's vendor ID
and the `KEY_FN` (keyboard) or `BTN_TOUCH` (trackpad) capability, and then
accepts only those whose USB product string contains "Internal Keyboard". That
describes the T2 Macs.

On the T1 Macs the internal keyboard and trackpad are SPI devices driven by
`applespi`. They report `BUS_SPI`, and the keyboard's vendor and product IDs
are zero:

```
I: Bus=001c Vendor=0000 Product=0000 Version=0000
N: Name="Apple SPI Keyboard"
```

So the handler never attached, Fn never reached the driver, and the bar could
not switch layouts. The patch:

- adds two `BUS_SPI` entries (keyboard and trackpad) to the handler's ID table;
- makes the "is this an internal device?" check accept `BUS_SPI` devices whose
  name starts with "Apple SPI ".

Afterwards `/proc/bus/input/devices` lists the handlers `tbkbd` on the
keyboard and `tbtpd` on the trackpad.

**A consequence worth knowing:** an input handler does not see events from a
device that a userspace program has grabbed with `EVIOCGRAB`. The input core
delivers a grabbed device's events only to the grabbing handle. Key remappers
such as keyd work that way, so they hide Fn from the driver. This is not
specific to the T1 or to this patch.

## Binding order and `hid-sensor-hub`

Interface 3 matches two drivers: `hid-sensor-hub`, because the interface has
a sensor collection, and (with patch 0001) `hid-appletb-bl`. Whichever driver
is registered first binds the interface, and the HID core does not move a
device from one specific driver to another afterwards.

If `hid-sensor-hub` wins, there is no `appletb_backlight` device and the bar
stays dark. The package therefore installs:

```
# /etc/modprobe.d/t1-touchbar.conf
softdep hid-sensor-hub pre: hid-appletb-bl
```

Whenever something loads `hid-sensor-hub`, `modprobe` loads `hid-appletb-bl`
first. On Fedora, dracut picks up both the rule and the module, so the order
also holds inside the initramfs.

`hid-appletb-kbd` already declares `MODULE_SOFTDEP("pre: hid_appletb_bl")`, so
the backlight device exists by the time the keyboard driver looks for it.
Interface 2 needs no rule: it is first bound by `hid-generic`, which the HID
core automatically replaces when a specific driver appears.

The price is the ambient light sensor. A cleaner solution would let both
functions share the interface, for example with a small parent driver that
splits it into two virtual HID devices. That is future work.

## The build

The in-tree drivers include a private kernel header (`hid-ids.h`) and follow
internal kernel APIs, so they have to be built from the source of the kernel
they will run on. The package does not ship a copy of the driver sources.
Instead, for each kernel, [`prepare.sh`](../prepare.sh):

1. derives the upstream version from the kernel release
   (`7.3.8-300.fc45.x86_64` → `7.3.8`), unless `T1TB_KSRC_VERSION` is set;
2. downloads `linux-X.Y.Z.tar.xz` from `cdn.kernel.org` into
   `/var/cache/t1-touchbar` and compares its SHA-256 with kernel.org's
   `sha256sums.asc` (the checksum list is fetched over HTTPS; its PGP
   signature is not verified);
3. extracts `hid-appletb-kbd.c`, `hid-appletb-bl.c` and `hid-ids.h`;
4. applies `patches/*.patch`;
5. writes a two-line kbuild `Makefile`.

DKMS runs it as `PRE_BUILD`, builds the two modules against the installed
kernel headers, and installs them where they take precedence over any in-tree
copies. `AUTOINSTALL="yes"` repeats this for every new kernel.

We checked that Fedora's own kernel patch for 7.3.8 does not touch these
files, so the kernel.org source matches what Fedora would build. Distribution
kernels that patch `drivers/hid` heavily may not build this way.

## Upstreaming

Both patches are small and self-contained, and the right long-term home for
them is the kernel itself. Once they are merged, a distribution only has to
enable `CONFIG_HID_APPLETB_KBD` and `CONFIG_HID_APPLETB_BL`, and this package
is no longer needed.

Open points before submitting:

- testing on the other T1 models (MacBookPro13,2, 13,3 and 14,3);
- a solution for the `hid-sensor-hub` conflict that does not rely on a
  userspace `modprobe` rule;
- suspend and resume testing.

## Prior work

Before the in-tree drivers existed, T1 Touch Bar support was available out of
tree in the `apple-ibridge` and `apple-ib-tb` drivers from Ronald Tschalär's
`macbook12-spi-driver` repository. The in-tree `hid-appletb-*` drivers descend
from that work, which is why they fit the T1 with so few changes.
