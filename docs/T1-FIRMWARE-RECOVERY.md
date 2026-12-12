# Recovering a T1 that is stuck in recovery mode

This is scenario B from the [README](../README.md). The Touch Bar is dark, the
camera is missing, and no driver can change that, because the T1 chip itself
is not running its firmware.

## Contents

- [How to recognise it](#how-to-recognise-it)
- [Why it happens](#why-it-happens)
- [The fix: let macOS restore the firmware](#the-fix-let-macos-restore-the-firmware)
  - [Route 1: macOS on a partition of the internal disk](#route-1-macos-on-a-partition-of-the-internal-disk-what-we-did)
  - [Route 2: macOS on an external drive](#route-2-macos-on-an-external-drive-untested)
  - [Route 3: an older macOS on a small drive](#route-3-an-older-macos-on-a-small-drive-untested)
- [After the restore](#after-the-restore)
- [What we tried that did not work](#what-we-tried-that-did-not-work)
- [Reference: what the T1 reports in recovery mode](#reference-what-the-t1-reports-in-recovery-mode)

## How to recognise it

```
$ lsusb | grep 05ac
Bus 001 Device 002: ID 05ac:1281 Apple, Inc. Apple Mobile Device [Recovery Mode]
```

A healthy T1 shows up as `05ac:8600 Apple, Inc. iBridge` instead.

Other signs:

- The Touch Bar is dark from power-on, before any operating system starts.
- There is no `/dev/video*` device. On these models the FaceTime camera is
  connected through the T1.
- The kernel log shows the recovery device within the first second of boot:

  ```
  usb 1-3: New USB device found, idVendor=05ac, idProduct=1281
  usb 1-3: Product: Apple Mobile Device (Recovery Mode)
  ```

- `lsusb -v -d 05ac:1281` lists a firmware-update interface (class 254,
  subclass 1) and no HID or video interfaces.

## Why it happens

The T1 is a separate computer inside the Mac, with its own firmware. macOS
checks that firmware and reinstalls it when needed. Linux has no equivalent.

On our machine the T1 was in recovery mode after the disk had been wiped
completely for a Linux-only install, which removed macOS and the Apple files
on the EFI system partition. We believe that is what left the T1 without
usable firmware, but we could not prove the cause.

The practical advice is: **keep macOS, or at least a small macOS partition,
when you install Linux on a T1 Mac.**

## The fix: let macOS restore the firmware

Installing macOS and starting it once brought our T1 back. The install does
not have to stay, and it does not have to replace Linux.

All three routes use **Internet Recovery**, which is built into the Mac's
firmware and downloads the installer from Apple. You need Wi-Fi and the
charger. Allow one to two hours.

### Route 1: macOS on a partition of the internal disk (what we did)

This needs no external drive. You shrink the Linux partition, install macOS
into the freed space, and keep both systems.

> **Back up first.** Resizing partitions can destroy data if a step goes
> wrong. Copy anything you cannot lose to another disk before you start.

**Step 1. Free about 50 GB at the end of the disk.**

The rule is: shrink the *file system* first, then the *partition*, then grow
the file system back to fill the smaller partition. Never make the partition
smaller than the file system inside it.

How you do that depends on your file system:

- **btrfs** can shrink while mounted. This is what we ran, on a disk where the
  Linux partition was the last one (`/dev/nvme0n1p3`, 231 GiB, 7 GiB used):

  ```
  # 1. shrink the file system to a bit less than the new partition size
  sudo btrfs filesystem resize 180G /

  # 2. shrink the partition (same start, new size in sectors), then tell the kernel
  echo 'size=<new size in sectors>' | sudo sfdisk --no-reread -N 3 /dev/nvme0n1
  sudo partx -u /dev/nvme0n1

  # 3. grow the file system to fill the partition exactly, then verify the data
  sudo btrfs filesystem resize max /
  sudo btrfs scrub start -B /
  ```

  The internal SSD of these Macs uses 4096-byte sectors, so 1 GiB is 262144
  sectors. `sudo sfdisk -d /dev/nvme0n1` prints the current start and size of
  every partition. "Re-reading the partition table failed: Device or resource
  busy" from `sfdisk` is expected on a disk that is in use; `partx -u` updates
  the kernel.

- **ext4** cannot shrink while mounted. Boot a live USB and use GParted or
  `resize2fs` from there.

**Step 2. Create a partition in the free space.**

Give it a label you will recognise in Apple's Disk Utility. We created a
50 GiB partition and formatted it as FAT32:

```
echo 'start=<first free sector>, size=<size in sectors>, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="MACOS"' \
    | sudo sfdisk --no-reread -a /dev/nvme0n1
sudo partx -u /dev/nvme0n1
sudo mkfs.vfat -F 32 -n MACOS /dev/nvme0n1p4
```

GParted can do steps 1 and 2 graphically.

**Step 3. Install macOS into that partition.**

1. Shut down. Press the power button, then immediately hold
   **Option + Command + R** until a spinning globe appears. Join your Wi-Fi.
2. In the macOS Utilities window, open **Disk Utility**.
3. Choose **View → Show All Devices**.
4. Select the **MACOS** volume. Do **not** select the top-level disk: erasing
   that destroys Linux.
5. Click **Erase**, choose the format **APFS** (or "Mac OS Extended
   (Journaled)" if APFS is not offered), and confirm.
6. Quit Disk Utility, choose **Reinstall macOS**, and pick the volume you just
   erased. The Mac restarts several times.
7. Go through the macOS setup. You can skip the Apple ID. The Touch Bar should
   light up in macOS; that is the sign the T1 has its firmware back.

**Step 4. Go back to Linux.**

Restart and hold **Option** right after power-on. Choose **EFI Boot**.

### Route 2: macOS on an external drive (untested)

If you do not want to change the internal disk, the same procedure should work
with an external drive of 64 GB or more: start Internet Recovery
(Option + Command + R), erase the **external** drive in Disk Utility (APFS,
GUID Partition Map), and install macOS onto it. Boot it once, then unplug it.

We did not test this route. We expect the installer to restore the T1 firmware
whichever disk macOS is installed on, but we have not confirmed it.

### Route 3: an older macOS on a small drive (untested)

**Shift + Option + Command + R** starts Internet Recovery with the macOS
version the Mac originally shipped with, or the closest one Apple still
offers. That version needs much less space than the current one and may fit on
a 32 GB drive.

We did not test this route either, and we do not know whether an old macOS
restores the T1 as reliably as a current one.

## After the restore

Back in Linux:

```
$ lsusb | grep 05ac
Bus 001 Device 002: ID 05ac:8600 Apple, Inc. iBridge

$ ls /dev/video*
/dev/video0  /dev/video1
```

The camera works immediately with the standard `uvcvideo` driver. For the
Touch Bar, install this package (scenario A in the [README](../README.md)).

**Which system starts by default.** After the install, the Mac starts macOS
unless you hold Option and choose "EFI Boot". On Intel Macs, holding
**Control** while pressing Enter in the boot picker is reported to make that
choice the default; we have not tested it.

**Keep the macOS partition if you can.** It is the only repair path we know
for the T1. If you delete it and the T1 loses its firmware again, you have to
repeat this procedure.

## What we tried that did not work

Listed so that nobody has to repeat it. All of this was done from Linux on a
MacBookPro14,2 with the T1 in recovery mode.

| Attempt | Result |
|---|---|
| SMC reset (shut down, hold left Shift + Control + Option + power for 10 s) | No change. The T1 came back in recovery mode. |
| `irecovery -n` (libirecovery; sets `auto-boot` and reboots the device) | The tool does not know the chip and reports "Unable to find device". The T1 did not restart. |
| `irecovery -s`, then `getenv auto-boot` | "Failed to send command". |
| Raw USB control transfers ([`tools/t1-recovery-probe.c`](../tools/t1-recovery-probe.c)) | Standard requests work, but every vendor and DFU-class request times out, including the read-only DFU `GETSTATUS`. |
| `idevicerestore` | Not attempted: libirecovery's device table has no entry for the T1 (only for the T2, `iBridge2,x`), and we know of no separately published T1 firmware image. |

Not tried:

- **NVRAM reset** (Option + Command + P + R at power-on). It is cheap to try,
  but we have no reason to think it affects the T1.
- **Apple Configurator "Revive"** from a second Mac. Apple documents it for T2
  and Apple silicon Macs, not for the T1.

Our conclusion is that the standard Apple recovery protocol cannot reach a T1
in this state from Linux, and that the firmware is only distributed inside
macOS.

## Reference: what the T1 reports in recovery mode

From `sudo irecovery -q` (package `libirecovery-utils` on Fedora). The values
that identify an individual machine are left out.

| Field | Value | Note |
|---|---|---|
| `CPID` | `0x8002` | Chip ID. The same family as the Apple Watch Series 1 and 2. |
| `CPRV` | `0x10` | |
| `BDID` | `0x12` | Board ID. |
| `CPFM` | `0x03` | |
| `SCEP` | `0x01` | |
| `IBFL` | `0x3d` | |
| `MODE` | `Recovery` | Not DFU: the T1's bootloader is running. |

USB descriptors in this state: one configuration, with interface 0 of class
254 / subclass 1 / protocol 2 and interface 1 (two alternate settings) of
class 255 / subclass 255 / protocol 81.
