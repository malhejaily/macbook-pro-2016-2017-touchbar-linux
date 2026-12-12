#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Prepare the patched Touch Bar drivers for one kernel (run by DKMS as PRE_BUILD).
# Usage: prepare.sh <kernelver>     e.g. prepare.sh 7.3.8-300.fc45.x86_64
#
# 1. Get linux-X.Y.Z.tar.xz from cdn.kernel.org (cached, sha256-checked).
# 2. Extract hid-appletb-kbd.c, hid-appletb-bl.c and hid-ids.h into build/.
# 3. Apply patches/*.patch (T1 iBridge support).
#
# Environment:
#   T1TB_KSRC_VERSION  upstream version to fetch, if it cannot be derived from
#                      the kernel release string (some distributions)
#   T1TB_KSRC_CACHE    download cache (default /var/cache/t1-touchbar)
set -euo pipefail

kernelver=${1:?usage: $0 <kernelver>}
kv=${T1TB_KSRC_VERSION:-${kernelver%%[-+_]*}}   # 7.3.8-300.fc45.x86_64 -> 7.3.8
kv=${kv%.0}                                     # kernel.org names X.Y.0 "X.Y"
if [[ ! $kv =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "prepare.sh: cannot derive an upstream version from '$kernelver';" \
         "set T1TB_KSRC_VERSION (for example 7.3.8)" >&2
    exit 1
fi
major=${kv%%.*}
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cache=${T1TB_KSRC_CACHE:-/var/cache/t1-touchbar}
tarball=$cache/linux-$kv.tar.xz
base=https://cdn.kernel.org/pub/linux/kernel/v$major.x

for tool in patch curl tar sha256sum; do
    command -v "$tool" >/dev/null || { echo "prepare.sh: '$tool' is not installed" >&2; exit 1; }
done
mkdir -p "$cache"

if [[ ! -s $tarball ]]; then
    echo "prepare.sh: downloading linux-$kv.tar.xz"
    curl -fsSL -o "$tarball.part" "$base/linux-$kv.tar.xz"
    curl -fsSL -o "$cache/sha256sums.asc" "$base/sha256sums.asc"
    want=$(awk -v f="linux-$kv.tar.xz" '$2 == f {print $1}' "$cache/sha256sums.asc")
    have=$(sha256sum "$tarball.part" | cut -d' ' -f1)
    if [[ -z $want || $want != "$have" ]]; then
        rm -f "$tarball.part"
        echo "prepare.sh: checksum mismatch or not listed for linux-$kv.tar.xz" >&2
        exit 1
    fi
    mv "$tarball.part" "$tarball"
fi

cd "$here"
rm -rf build && mkdir build
if ! tar -xJf "$tarball" -C build --strip-components=1 \
        "linux-$kv/drivers/hid/hid-appletb-kbd.c" \
        "linux-$kv/drivers/hid/hid-appletb-bl.c" \
        "linux-$kv/drivers/hid/hid-ids.h"; then
    echo "prepare.sh: linux-$kv has no hid-appletb drivers; this kernel is too old" >&2
    exit 1
fi
( cd build
  for p in "$here"/patches/*.patch; do
      echo "prepare.sh: applying $(basename "$p")"
      patch -p1 --forward --quiet < "$p"
  done )
printf 'obj-m += hid-appletb-bl.o hid-appletb-kbd.o\n' > build/drivers/hid/Makefile
echo "prepare.sh: sources ready for $kernelver in $here/build/drivers/hid"
