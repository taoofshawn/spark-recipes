#!/usr/bin/env bash
# Align the NVIDIA userspace driver onto 580.178.04 and hold the whole component set.
# Why this exact build: the archive's linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k
# (the +2 resync) strictly bounds nvidia-kernel-common-580 to >= 580.178.04, <= 580.178.04-1,
# and the memory saver is built against this driver (config/kernel-trial.json). The CUDA
# repo's 580.178.04-1ubuntu1 fails that bound; only Canonical's 580.178.04-0ubuntu0.24.04.1
# satisfies it.
# Run as root on the node, service stopped:  sudo bash driver-align-178.sh
# A reboot is required if the loaded kernel modules came from a different build.
set -euo pipefail
V=580.178.04-0ubuntu0.24.04.1

[[ "$(id -u)" -eq 0 ]] || exec sudo "$0" "$@"

# The component set is what this lane runs (the nvidia-driver-580-open meta is NOT installed;
# pulling it in would drag the module metas back). The archive may no longer carry the exact
# version — noble-updates superseded 580.178.04 with 580.196.07 — in which case fetch the
# Canonical build from Launchpad (source nvidia-graphics-drivers-580, version $V, arm64 +
# all; see dev-tools/handoffs/RUN-20261211-host-baseline-64k.state.md for the build IDs and
# the 13-deb list). nvidia-firmware-580-580.178.04 stays name-versioned in noble-updates.
COMPONENTS="libnvidia-cfg1-580 libnvidia-common-580 libnvidia-compute-580 libnvidia-decode-580 \
libnvidia-encode-580 libnvidia-extra-580 libnvidia-fbc1-580 libnvidia-gl-580 \
nvidia-compute-utils-580 nvidia-kernel-common-580 nvidia-kernel-source-580-open \
nvidia-utils-580 xserver-xorg-video-nvidia-580"

if apt-get install -y --dry-run ${COMPONENTS}=$V nvidia-firmware-580-580.178.04 >/dev/null 2>&1; then
  apt-get install -y ${COMPONENTS}=$V nvidia-firmware-580-580.178.04
else
  echo "FATAL: $V is not installable from apt on this node." >&2
  echo "Fetch Canonical's build from Launchpad (source nvidia-graphics-drivers-580," >&2
  echo "version $V; prerelease-drivers builds 33482155/33482154) and install the debs," >&2
  echo "then re-run this script. Do NOT substitute another driver version." >&2
  exit 1
fi

apt-mark hold $COMPONENTS nvidia-firmware-580-580.178.04

echo "== consistency"
dpkg --audit; apt-get check
dpkg -l | grep -E "580\." | awk '{print $2, $3}' | grep -vE "^nvidia-firmware-580-580\.(142|173)" | sort
echo "== done — reboot if the loaded kernel modules predate this build, then check:"
echo "  nvidia-smi --query-gpu=driver_version --format=csv,noheader   # expect 580.178.04"
