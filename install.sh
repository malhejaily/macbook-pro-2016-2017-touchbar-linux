#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Install (or reinstall) the T1 Touch Bar drivers with DKMS.
# Usage: ./install.sh            build and install for the running kernel
#        ./install.sh --remove   uninstall completely
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
name=$(sed -n 's/^PACKAGE_NAME="\(.*\)"/\1/p' "$here/dkms.conf")
ver=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$here/dkms.conf")
src=/usr/src/$name-$ver

for tool in dkms patch curl make; do
    command -v "$tool" >/dev/null || { echo "install.sh: '$tool' is not installed (see README, Requirements)" >&2; exit 1; }
done

# Remove every installed version of this package, not only the current one,
# so an older build can never be loaded in its place.
for old in $(dkms status -m "$name" | sed -n "s|^$name/\\([^,:]*\\).*|\\1|p" | sort -u); do
    sudo dkms remove -m "$name" -v "$old" --all
    sudo rm -rf "/usr/src/$name-$old"
done
sudo rm -rf "$src"
sudo rm -f /etc/modprobe.d/t1-touchbar.conf
# systemd saves and restores every backlight's level across reboots. For the
# Touch Bar that brings back a "dim" or "off" level; the driver manages it.
blsvc='systemd-backlight@backlight:appletb_backlight.service'
if [[ ${1:-} == --remove ]]; then
    sudo systemctl unmask "$blsvc" >/dev/null 2>&1 || true
    sudo depmod -a
    echo "removed $name $ver (reboot, or unload hid_appletb_kbd and hid_appletb_bl)"
    exit 0
fi

sudo mkdir -p "$src"
sudo cp -r "$here"/{dkms.conf,Makefile,prepare.sh,patches} "$src"/
sudo install -m 644 "$here/modprobe.d/t1-touchbar.conf" /etc/modprobe.d/
sudo systemctl mask "$blsvc" >/dev/null 2>&1 || true
sudo dkms add -m "$name" -v "$ver"
sudo dkms build -m "$name" -v "$ver"
sudo dkms install -m "$name" -v "$ver"
dkms status -m "$name"
echo
echo "Installed. Reboot, then run tools/t1-check.sh to verify."
