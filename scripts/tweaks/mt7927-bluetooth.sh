#!/usr/bin/env bash
# Bluetooth firmware for the MediaTek MT7927 (MT6639) in masterfedora.
#
# Background: the kernel driver (btmtk) supports the chip, but linux-firmware
# ships only its Wi-Fi blobs. Without the Bluetooth blob, setup fails with
# "Failed to load firmware file (-2)" and no adapter appears. ASUS ships the
# blob inside mtkwlan.dat in the Windows driver for this mainboard, so it is
# cut out of there. It is downloaded, not committed: it is proprietary and
# this repo is public.
#
# The blob is installed under the file name a Fedora package would use, so an
# mt7xxx-firmware update that ships it replaces this copy. Once that has
# happened, this script can be deleted.
#
# Scope: only applies to host 'masterfedora', the Fedora install on the PC
# with this chip.
#
# Idempotency: skips download and install if the blob is already there,
# whether from this script or from Fedora.

set -e

SCRIPT_DIR="$(dirname "$(readlink -f "$0")")"
source "$SCRIPT_DIR/../_guards.sh"

require_linux

[[ "$(hostname)" == "masterfedora" ]] || skip "host is not masterfedora"

TARGET=/usr/lib/firmware/mediatek/mt7927/BT_RAM_CODE_MT6639_2_1_hdr.bin.xz

if [[ -e "$TARGET" ]]; then
  echo "Done. MT7927 Bluetooth firmware already present."
  exit 0
fi

DRIVER_URL=https://dlcdnets.asus.com/pub/ASUS/mb/08WIRELESS/DRV_WiFi_MTK_MT7925_27_TP_W11_64_V5706054_20260706R.zip
DRIVER_SHA256=f421e3e6ea7fa335ebb3fb70d76f550709fe2f8bd52633d518e4b42bfa0219cb
# Position of the blob in this driver version's mtkwlan.dat
BLOB_OFFSET=500236
BLOB_SIZE=571349
BLOB_SHA256=2135f2c4220cfa6e8eb9fdf430517098c13b862a95844bbff0153240a768efa8

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT

# ASUS may remove old driver versions; that must not stop the other tweaks.
echo "Downloading ASUS MT7927 driver"
curl -fsSL -o "$TMP_DIR/driver.zip" "$DRIVER_URL" || skip "driver download failed, Bluetooth firmware NOT installed"
echo "$DRIVER_SHA256  $TMP_DIR/driver.zip" | sha256sum --check --quiet

unzip -q "$TMP_DIR/driver.zip" mtkwlan.dat -d "$TMP_DIR"
tail -c "+$((BLOB_OFFSET + 1))" "$TMP_DIR/mtkwlan.dat" | head -c "$BLOB_SIZE" > "$TMP_DIR/blob.bin"
echo "$BLOB_SHA256  $TMP_DIR/blob.bin" | sha256sum --check --quiet

# The kernel's xz decoder supports only CRC32 checks and small dictionaries.
xz --check=crc32 --lzma2=dict=2MiB "$TMP_DIR/blob.bin"
sudo install -D -m 0644 -o root -g root -Z "$TMP_DIR/blob.bin.xz" "$TARGET"

echo "Done. Reboot if no Bluetooth adapter shows up."
