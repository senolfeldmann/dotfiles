#!/usr/bin/env bash
# Boot-time reset for the MediaTek MT7927 Bluetooth controller in masterfedora.
#
# Background: the controller keeps standby power across reboots and shutdowns.
# If its firmware got stuck, it stays stuck: setup fails with "Failed to send
# wmt func ctrl (-110)", or the device is missing from USB altogether, until
# the power supply is switched off. The mainboard has a reset line for it,
# described in ACPI (_PRR on the USB port), but Linux 7.3 and 7.4 do not use
# it. A small DKMS module does, and a service loads it when no controller has
# come up after boot.
#
# Mainline has _PRR support since the 7.5 merge window. Once that kernel is
# running and "journalctl -u mt7927-bt-reset" shows no resets anymore, this
# tweak can go.
#
# Scope: only applies to host 'masterfedora'; the ACPI path in the module is
# specific to this mainboard (ASUS ROG STRIX X870E-E GAMING WIFI).
#
# Idempotency: files are overwritten with the same content, and a module that
# is already installed is skipped. After changing the module's source, raise
# PACKAGE_VERSION in dkms.conf.

set -e

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
source "$SCRIPT_DIR/../_guards.sh"

require_linux

[[ "$(hostname)" == "masterfedora" ]] || skip "host is not masterfedora"

ASSETS="$SCRIPT_DIR/../../assets/mt7927-bt-reset"
source "$ASSETS/dkms.conf"
SRC="/usr/src/$PACKAGE_NAME-$PACKAGE_VERSION"

# Here and not in packages/dnf.txt: no other machine needs them.
sudo dnf install -y dkms kernel-devel

# --- Module -------------------------------------------------------------------
sudo install -d "$SRC"
sudo install -m 0644 "$ASSETS/mt7927_bt_reset.c" "$ASSETS/Kbuild" "$ASSETS/dkms.conf" "$SRC/"
# Only if needed: dkms rebuilds all initramfs images even when it skips the module.
if ! dkms status "$PACKAGE_NAME/$PACKAGE_VERSION" -k "$(uname -r)" | grep -q installed; then
  sudo dkms install "$PACKAGE_NAME/$PACKAGE_VERSION"
fi

# --- Service ------------------------------------------------------------------
sudo install -m 0755 "$ASSETS/mt7927-bt-reset" /usr/local/sbin/mt7927-bt-reset
sudo install -m 0644 "$ASSETS/mt7927-bt-reset.service" /etc/systemd/system/mt7927-bt-reset.service
sudo systemctl daemon-reload
sudo systemctl enable mt7927-bt-reset.service

# With Secure Boot on, the kernel refuses the module until dkms' key is enrolled.
if sudo mokutil --test-key /var/lib/dkms/mok.pub | grep -q 'is not enrolled'; then
  echo "Secure Boot: run 'sudo mokutil --import /var/lib/dkms/mok.pub', reboot and enroll the key."
fi

# Reminder to retire this tweak, see the header.
if printf '%s\n' 7.5 "$(uname -r)" | sort -VC; then
  echo "NOTE: kernel $(uname -r) can reset the Bluetooth controller itself. If 'journalctl -u mt7927-bt-reset' shows no resets since the upgrade, remove this tweak."
fi

echo "Done."
