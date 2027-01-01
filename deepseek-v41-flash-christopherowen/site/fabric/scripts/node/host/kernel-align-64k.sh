#!/usr/bin/env bash
# Align a DGX Spark onto the recipe's pinned 64 KiB host kernel.
# Target logic is upstream's (config/kernel-trial.json + scripts/install-64k-kernel); this
# wrapper only refuses the states that make the 64 KiB boot unsafe.
# Run as root on the node, service stopped:  sudo bash kernel-align-64k.sh <upstream checkout>
set -euo pipefail
CHECKOUT=${1:?usage: kernel-align-64k.sh <path to the deployed upstream/ checkout>}
K=7.0.0-1019-nvidia-64k
F=7.0.0-1019-nvidia

[[ "$(id -u)" -eq 0 ]] || exec sudo "$0" "$@"

dpkg -s nvidia-spark-grub-kho >/dev/null 2>&1 \
  || { echo "FATAL: nvidia-spark-grub-kho missing (take the DGX OS OTA first)" >&2; exit 1; }

"$CHECKOUT/scripts/install-64k-kernel"

dpkg -s "linux-image-$F" >/dev/null 2>&1 \
  || echo "WARN: $F not installed — no 4 KiB rollback on this node" >&2

grep -q '^GRUB_DEFAULT=.*'"$K" /etc/default/grub.d/zz-spark-kernel-trial.cfg \
  || { echo "FATAL: GRUB default not pinned to $K" >&2; exit 1; }

echo "aligned to $K — reboot with the service stopped, then check:"
echo "  uname -r; getconf PAGESIZE; grep -o kho=off /proc/cmdline"
