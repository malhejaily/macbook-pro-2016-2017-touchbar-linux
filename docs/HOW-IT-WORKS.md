# How it works

Background for anyone who wants to review, extend or upstream this work.
Everything here was observed on a MacBookPro14,2 with kernel 7.3.8.

## Contents

- [The hardware](#the-hardware)
- [The HID interfaces](#the-hid-interfaces)
- [What the in-tree drivers do](#what-the-in-tree-drivers-do)
- [Patch 0001: the device ID](#patch-0001-the-device-id)
- [Patch 0002: the Fn key](#patch-0002-the-fn-key)
- [Patch 0003: no mode switch in atomic context](#patch-0003-no-mode-switch-in-atomic-context)
- [Patch 0004: no mode change on runtime suspend](#patch-0004-no-mode-change-on-runtime-suspend)
- [Patch 0006: the wake handshake with the T1](#patch-0006-the-wake-handshake-with-the-t1)
- [Patch 0007: the T1 must not wake the host](#patch-0007-the-t1-must-not-wake-the-host)
- [Patch 0008: the ambient light sensor](#patch-0008-the-ambient-light-sensor)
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

## Patch 0003: no mode switch in atomic context

[`0003-HID-appletb-kbd-do-not-switch-modes-from-the-input-handler.patch`](../patches/0003-HID-appletb-kbd-do-not-switch-modes-from-the-input-handler.patch)

`appletb_kbd_set_mode()` begins with `hid_hw_power(hdev, PM_HINT_FULLON)`,
which calls `usb_autopm_get_interface()`. If the iBridge is runtime suspended,
that call waits for it to resume. The in-tree driver calls `set_mode` straight
from its input handler's `event` callback when Fn changes state, and input
handler callbacks run in atomic context. The result, seen on battery with USB
autosuspend enabled:

```
BUG: scheduling while atomic: spi2/357/0x00000002
 rpm_resume
 __pm_runtime_resume
 usb_autopm_get_interface
 appletb_kbd_set_mode [hid_appletb_kbd]
 input_handle_events_default
 input_event
 applespi_handle_keyboard_event [applespi]
rcu: INFO: rcu_preempt detected stalls on CPUs/tasks
```

and a frozen machine. The call chain is the same for T2 machines; patch 0002
is what made it reachable on the T1.

The patch makes the handler record whether Fn is held and schedule a work
item. The work item does the switch, and is cancelled on remove, on a failed
probe and on suspend.

## Patch 0004: no mode change on runtime suspend

[`0004-HID-appletb-kbd-leave-the-mode-alone-on-runtime-suspend.patch`](../patches/0004-HID-appletb-kbd-leave-the-mode-alone-on-runtime-suspend.patch)

The HID core calls a driver's `suspend` callback for runtime (auto) suspend
as well as for system sleep. The in-tree `appletb_kbd_suspend()` switches the
bar off in both cases, through `appletb_kbd_set_mode()`, and that function
first asks the USB core to resume the device. During runtime suspend this is
a request to resume the device from inside its own suspend callback:

```
kworker/u16:8+pm
 rpm_resume
 usb_autopm_get_interface
 appletb_kbd_set_mode [hid_appletb_kbd]
 appletb_kbd_suspend [hid_appletb_kbd]
 hid_suspend
 usb_suspend_both
 usb_runtime_suspend
 rpm_suspend
```

It waits for itself. `/sys/bus/usb/devices/1-3/power/runtime_status` then
reads `suspending` for ever, every later Touch Bar request blocks behind it,
and a system suspend hangs before reaching sleep. Patch 0003's bug is the
same wait, hit from atomic context.

USB autosuspend for the iBridge is off by default and is switched on by
power-saving profiles (for example tuned's `powersave` on battery), which is
why the problem does not show on AC power.

The patch returns early for `PMSG_IS_AUTO(msg)` and remembers whether a
system sleep is in progress, so `resume` only restores the mode after one.

To check for the stuck state on an unpatched driver:

```
cat /sys/bus/usb/devices/1-3/power/runtime_status      # "suspending" = stuck
```

## Patch 0006: the wake handshake with the T1

[`0006-HID-appletb-kbd-tell-the-T1-the-host-is-awake-after-system-sleep.patch`](../patches/0006-HID-appletb-kbd-tell-the-T1-the-host-is-awake-after-system-sleep.patch)

After a resume from suspend the Touch Bar stayed dark until the next reboot,
although everything looked healthy: both drivers bound, brightness and mode
reading "on", the T1's camera streaming, and mode and brightness requests
accepted without error.

The Mac's firmware describes the T1 as an ACPI device, `APP7777`, at
`\_SB.PCI0.XHC1.RHUB.ASOC`. No Linux driver binds to it. Decompiling the
tables (`acpidump`, `iasl`) shows these methods:

| Method | What it does |
|---|---|
| `SOCW(0)` | `MBOX(1)`: the host is going to sleep |
| `SOCW(1)` | `MBOX(6)`, then `MBOX(2)`: the host is awake |
| `MBOX(cmd)` | writes the command to the embedded controller, waits for it, then does a GPIO handshake with the T1 (timeouts of 1 s and 4 s) |
| `FRST()` | resets the T1 through the embedded controller |
| `FDFU()`, `DFU1()`, `DFU2()` | reset the T1 into DFU (firmware update) mode |

So the operating system is expected to tell the T1 when the host sleeps and
wakes. Linux never did, and after a sleep the T1 went on treating the host as
asleep. Calling `SOCW(1)` by hand on a machine with the bar dark returned 0,
and the bar lit up as soon as mode and brightness were sent again.

The patch looks the device up when the driver is probed and, on resume from a
system sleep, calls `SOCW(1)`, sets the mode, and half a second later (from a
work item, when every interface of the USB device is back) sends the mode
again and switches the backlight on. Machines without `APP7777`, such as the
T2 models, are not affected. `SOCW(0)` is not called before sleep yet; only
the wake call has been tested.

The `DFU` methods are also the likely reason a T1 in recovery mode cannot be
reached from Linux: the firmware has its own way of forcing the chip into
update mode, which macOS uses. See
[`T1-FIRMWARE-RECOVERY.md`](T1-FIRMWARE-RECOVERY.md).

## Patch 0007: the T1 must not wake the host

[`0007-HID-appletb-kbd-do-not-let-the-T1-wake-the-system.patch`](../patches/0007-HID-appletb-kbd-do-not-let-the-T1-wake-the-system.patch)

`usbhid` enables USB remote wake-up for keyboard interfaces, and the Touch
Bar's key interface is one. After patch 0006 the T1 knows the host is awake,
and when the host then suspends without telling it (`SOCW(0)` is not called),
the T1 wakes it up again within seconds:

```
22:56:46 PM: suspend entry (deep)
22:56:55 PM: suspend exit            <- lid still closed
22:57:19 PM: suspend entry (deep)
22:57:27 PM: suspend exit
```

`/sys/kernel/debug/wakeup_sources` shows one event on the iBridge USB device
(`1-3`) for each of these wake-ups.

The patch calls `device_set_wakeup_enable(..., false)` on the USB device when
the driver binds on a machine that has the `APP7777` ACPI device. To check:

```
cat /sys/bus/usb/devices/1-3/power/wakeup      # disabled
```

This is probably a stand-in for doing the handshake completely, with
`SOCW(0)` before sleep.

## Patch 0008: the ambient light sensor

[`0008-HID-appletb-bl-expose-the-T1-ambient-light-sensor.patch`](../patches/0008-HID-appletb-bl-expose-the-T1-ambient-light-sensor.patch)

Interface 3 carries two things (see the table above): the vendor collection
with the backlight reports, and a standard HID sensor collection with one
ambient light sensor. One HID driver binds one interface, so once
`hid-appletb-bl` owns it, `hid-sensor-hub` and `hid-sensor-als` cannot.

Instead of splitting the interface, the patch lets `hid-appletb-bl` serve the
sensor too:

| Report | Content used |
|---|---|
| Feature report 1 | the sensor properties; the driver changes only the **power state** (enumerated usage `0x200851`, "D0 full power") |
| Input report 1 | sensor state (8 bits) and **illuminance** (32 bits, usage `0x2004d1`, logical range 0 to 5000) |

- At probe the driver looks for the illuminance field and the power-state
  field. If both exist it registers an IIO device named `appletb-als` with
  one channel, `in_illuminance_input`.
- A read sets power state D0 if that has not been done since the last
  resume (after reading feature report 1 first, because the report holds
  other properties that must be written back unchanged), then asks for input
  report 1 with `GET_REPORT` and waits for it. The value arrives through the
  driver's `.event` callback.
- The sensor stays in its default "no events" reporting state. It never
  sends data on its own, so it does not keep the T1's USB link busy.
- The power state is set again after a system resume, and once more if a
  read times out.

`iio-sensor-proxy` recognises the device as a polled light sensor
(`iio-poll-als`), which is all a desktop needs for automatic brightness.
Measured on a MacBookPro14,2: about 13 in a lit room, 0 with the sensor
covered, about 150 under a phone torch.

The modules now need the kernel's IIO core (`industrialio`). For upstream
this means a Kconfig dependency, or building the sensor part only when IIO
is enabled.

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

`hid-appletb-kbd` declares `MODULE_SOFTDEP("pre: hid_appletb_bl")`, but that
only loads the backlight *module* first. Both functions are interfaces of one
USB device on the T1, and interface 2 (keys) is probed before interface 3
(backlight) every time the device is configured, so the keyboard driver's
single lookup of `appletb_backlight` usually fails and it runs without
auto-dim. Patch
[`0005`](../patches/0005-HID-appletb-kbd-keep-looking-for-the-backlight-device.patch)
makes it retry for ten seconds. Re-configuration is common: `usbmuxd`'s udev
rule for `05ac:8600` (written for the T2) sets the configuration again at
every boot.

Interface 2 needs no rule: it is first bound by `hid-generic`, which the HID
core automatically replaces when a specific driver appears.

Up to 0.1.2 the price was the ambient light sensor. Since 0.1.3
`hid-appletb-bl` serves the sensor as well, see
[Patch 0008](#patch-0008-the-ambient-light-sensor). An alternative would be a
small parent driver that splits the interface into two virtual HID devices,
so that the generic `hid-sensor-hub` could keep the sensor.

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

The patches are small and self-contained, and the right long-term home for
them is the kernel itself. Once they are merged, a distribution only has to
enable `CONFIG_HID_APPLETB_KBD` and `CONFIG_HID_APPLETB_BL`, and this package
is no longer needed.

Open points before submitting:

- testing on the other T1 models (MacBookPro13,2, 13,3 and 14,3);
- a solution for the `hid-sensor-hub` conflict that does not rely on a
  userspace `modprobe` rule;
- whether `SOCW(0)` should be called before sleep, and hibernation testing.

Patches 0003 and 0004 fix bugs that also exist for T2 machines and could be
submitted on their own.

## Prior work

Before the in-tree drivers existed, T1 Touch Bar support was available out of
tree in the `apple-ibridge` and `apple-ib-tb` drivers from Ronald Tschalär's
`macbook12-spi-driver` repository. The in-tree `hid-appletb-*` drivers descend
from that work, which is why they fit the T1 with so few changes.
