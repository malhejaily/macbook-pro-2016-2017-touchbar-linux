#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Diagnose the Touch Bar on a T1 MacBook Pro and say which scenario from the
# README applies. Read-only: it changes nothing. No root needed.
set -uo pipefail

ok()   { printf '  [ ok ] %s\n' "$*"; }
bad()  { printf '  [FAIL] %s\n' "$*"; problems=$((problems + 1)); }
note() { printf '  [note] %s\n' "$*"; }
problems=0

echo "Machine"
model=$(cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown)
echo "  model:  $model"
echo "  kernel: $(uname -r)"
case $model in
    MacBookPro13,2|MacBookPro13,3|MacBookPro14,2|MacBookPro14,3) ok "T1 Touch Bar model" ;;
    MacBookPro15,*|MacBookPro16,*|MacBookAir8,*|MacBookAir9,*)
        note "this looks like a T2 Mac; this package is for the T1 (see README, scenario D)" ;;
    *)  note "not a known T1 Touch Bar model; the checks below still apply" ;;
esac

echo
echo "T1 chip (USB)"
usb_ids=$(for d in /sys/bus/usb/devices/*; do
              [[ -r $d/idVendor ]] && echo "$(cat "$d/idVendor"):$(cat "$d/idProduct")"
          done)
if grep -q '^05ac:8600$' <<<"$usb_ids"; then
    ok "05ac:8600 iBridge: the T1 is running its firmware"
    t1=healthy
elif grep -q '^05ac:1281$' <<<"$usb_ids"; then
    bad "05ac:1281 Recovery Mode: the T1 has no working firmware"
    echo "         -> scenario B: no driver can help; restore the firmware with macOS"
    echo "            (docs/T1-FIRMWARE-RECOVERY.md)"
    t1=recovery
elif grep -qE '^05ac:(8102|8302)$' <<<"$usb_ids"; then
    note "T2 Touch Bar devices found (05ac:8102 / 05ac:8302): scenario D, not this package"
    t1=t2
else
    bad "no iBridge device on USB"
    echo "         -> scenario C: not a T1 Mac, or a hardware fault"
    t1=absent
fi

if [[ $t1 != healthy ]]; then
    echo
    echo "Result: $problems problem(s). The driver checks were skipped."
    exit 1
fi

echo
echo "Drivers"
for m in hid_appletb_bl hid_appletb_kbd; do
    if [[ -d /sys/module/$m ]]; then
        ok "$m is loaded"
    elif modinfo "$m" >/dev/null 2>&1; then
        bad "$m is installed but not loaded (try: sudo modprobe $m)"
    else
        bad "$m is not installed -> scenario A: run ./install.sh"
    fi
done
if modinfo hid_appletb_kbd >/dev/null 2>&1; then
    if modinfo hid_appletb_kbd | grep -qi 'alias:.*p00008600'; then
        ok "installed hid_appletb_kbd knows the T1 (05ac:8600)"
    else
        bad "installed hid_appletb_kbd is the unpatched in-tree driver (no 05ac:8600 alias) -> run ./install.sh"
    fi
fi

echo
echo "HID interfaces of the iBridge"
kbd_dev=""
for h in /sys/bus/hid/devices/*:05AC:8600.*; do
    [[ -e $h ]] || continue
    drv=$(basename "$(readlink "$h/driver" 2>/dev/null)" 2>/dev/null)
    drv=${drv:-none}
    size=$(wc -c < "$h/report_descriptor" 2>/dev/null || echo 0)
    if (( size < 200 )); then
        role="keys / mode"; want=hid-appletb-kbd
    else
        role="display control + light sensor"; want=hid-appletb-bl
    fi
    if [[ $drv == "$want" ]]; then
        ok "$(basename "$h") ($role): $drv"
        [[ $want == hid-appletb-kbd ]] && kbd_dev=$h
    else
        bad "$(basename "$h") ($role): bound to '$drv', expected $want"
        if [[ $want == hid-appletb-bl ]]; then
            echo "         -> scenario F: see docs/TROUBLESHOOTING.md, \"The bar stays dark\""
        fi
    fi
done

echo
echo "State"
if [[ -r /sys/class/backlight/appletb_backlight/brightness ]]; then
    b=$(cat /sys/class/backlight/appletb_backlight/brightness)
    case $b in 0) s="off" ;; 1) s="dim" ;; *) s="on" ;; esac
    ok "backlight: $b ($s)"
else
    bad "no /sys/class/backlight/appletb_backlight"
fi
if [[ -n $kbd_dev && -r $kbd_dev/mode ]]; then
    m=$(cat "$kbd_dev/mode")
    case $m in 0) s="Esc only" ;; 1) s="function keys" ;; 2) s="media keys" ;; 3) s="off" ;; *) s="?" ;; esac
    ok "mode: $m ($s)"
fi

echo
echo "USB power management"
ibr=""
for d in /sys/bus/usb/devices/*; do
    [[ -r $d/idProduct && $(cat "$d/idVendor"):$(cat "$d/idProduct") == 05ac:8600 ]] && ibr=$d
done
if [[ -n $ibr ]]; then
    rs=$(cat "$ibr/power/runtime_status" 2>/dev/null)
    if [[ $rs == suspending || $rs == resuming ]]; then
        sleep 2
        rs=$(cat "$ibr/power/runtime_status" 2>/dev/null)
    fi
    if [[ $rs == suspending ]]; then
        bad "the T1's USB link is stuck in '$rs' (driver deadlock of version 0.1.0)"
        echo "         -> update to 0.1.1 and reboot; see docs/TROUBLESHOOTING.md"
    else
        ok "USB link state: $rs"
    fi
fi

echo
echo "Fn key"
if grep -A4 'Name="Apple SPI Keyboard"' /proc/bus/input/devices 2>/dev/null | grep -q 'tbkbd'; then
    ok "the driver watches the internal keyboard (tbkbd handler attached)"
else
    bad "the driver is not attached to the internal keyboard; Fn will not switch layouts"
fi
grabbers=""
for p in keyd kmonad kanata xremap interception udevmon evremap; do
    pgrep -x "$p" >/dev/null 2>&1 && grabbers+="$p "
done
if [[ -n $grabbers ]]; then
    bad "running key remapper(s): $grabbers"
    echo "         -> scenario E: tools that grab the keyboard hide Fn from the driver"
else
    ok "no known keyboard-grabbing remapper is running"
fi

echo
if (( problems == 0 )); then
    echo "Result: everything looks right. Hold Fn to see Esc and F1-F12."
else
    echo "Result: $problems problem(s) found; see the notes above."
    exit 1
fi
