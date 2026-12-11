#!/usr/bin/env bash
# Host-align helper (vendored; see ../REUSE.md) — hold the 2026-12-11 host-baseline set so no
# future apt upgrade can move it:
#   * the five pinned 7.0.0-1019-nvidia-64k packages (upstream config/kernel-trial.json);
#   * the retained 4 KiB fallback 7.0.0-1019-nvidia (image + modules);
#   * the whole 580.178.04 driver component set — the archive's +2 modules package strictly
#     bounds nvidia-kernel-common-580 == 580.178.04, so the userspace set must not move either;
#   * dgx-spark-ota-update-meta (the 26.09.2 baseline; the candidate drifts to 26.09.3).
#
# Standing rule: NEVER hold the `linux-*-nvidia-hwe-24.04` metas — holding a meta freezes the
# whole HWE stack and makes `apt full-upgrade` unsolvable.
#
# Run as root:  ssh <node> 'sudo -n bash -s' < hold-existing.sh
set -euo pipefail

HOLD_PKGS="linux-image-7.0.0-1019-nvidia-64k linux-modules-7.0.0-1019-nvidia-64k \
linux-modules-nvidia-580-open-7.0.0-1019-nvidia-64k linux-headers-7.0.0-1019-nvidia-64k \
linux-tools-7.0.0-1019-nvidia-64k linux-image-7.0.0-1019-nvidia linux-modules-7.0.0-1019-nvidia \
linux-modules-nvidia-580-open-7.0.0-1019-nvidia \
dgx-spark-ota-update-meta \
nvidia-kernel-common-580 nvidia-utils-580 nvidia-compute-utils-580 nvidia-kernel-source-580-open \
libnvidia-cfg1-580 libnvidia-common-580 libnvidia-compute-580 libnvidia-decode-580 \
libnvidia-encode-580 libnvidia-extra-580 libnvidia-fbc1-580 libnvidia-gl-580 \
xserver-xorg-video-nvidia-580 nvidia-firmware-580-580.178.04"

# Hold only what is actually installed (a minimal node may not carry every component).
for p in $HOLD_PKGS; do
  dpkg -s "$p" >/dev/null 2>&1 && apt-mark hold "$p" >/dev/null
done

echo "== state"
uname -r
nvidia-smi --query-gpu=driver_version --format=csv,noheader
dpkg --audit; apt-get check
echo "== held:"; apt-mark showhold | sort
echo "== hwe metas must NOT appear above:"; apt-mark showhold | grep -c "nvidia-hwe-24.04" || echo "OK (none held)"
