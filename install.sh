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

if dkms status -m "$name" -v "$ver" | grep -q .; then
    sudo dkms remove -m "$name" -v "$ver" --all
fi
sudo rm -rf "$src"
sudo rm -f /etc/modprobe.d/t1-touchbar.conf
if [[ ${1:-} == --remove ]]; then
    sudo depmod -a
    echo "removed $name $ver (reboot, or unload hid_appletb_kbd and hid_appletb_bl)"
    exit 0
fi

sudo mkdir -p "$src"
sudo cp -r "$here"/{dkms.conf,Makefile,prepare.sh,patches} "$src"/
sudo install -m 644 "$here/modprobe.d/t1-touchbar.conf" /etc/modprobe.d/
sudo dkms add -m "$name" -v "$ver"
sudo dkms build -m "$name" -v "$ver"
sudo dkms install -m "$name" -v "$ver"
dkms status -m "$name"
echo
echo "Installed. Reboot, then run tools/t1-check.sh to verify."
