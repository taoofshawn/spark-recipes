import pathlib, subprocess, sys

body = pathlib.Path("wfe-body.diff").read_text()
assert body.startswith("--- a/sparknet/oneshot/_roce_proxy.c\n"), body[:80]

header = """From 0000000000000000000000000000000000000000 Mon Sep 17 00:00:00 2001
From: taoofshawn <29876809+taoofshawn@users.noreply.github.com>
Date: Sat, 29 Nov 2026 12:00:00 -0500
Subject: [PATCH 4/4] perf(oneshot): park the RoCE proxy on the doorbell with
 LDXR+WFET instead of spinning

Upstream base: christopherowen/dgx-spark-networking 1fd6a1fbd8dc4884057046d1ebd93d585c9e4bcf
with the proxy-pinning patch (tree dab8c4577ac1), the single-kernel multi-stage
collectives (dgx-spark-networking#7, spark-ds41f#989) and the PDL chaining
applied.

Site addition, not upstream work. Rationale:
The proxy thread polls the GPU-written doorbell in a tight loop for the whole
life of the deployment. On GB10 the CPU and GPU are cache-coherent over
NVLink-C2C, and a core parked in the Armv8.7 WFET instruction with the
exclusive monitor armed on the doorbell's cache line is woken by the GPU's
store to that line: measured on this hardware, spin 93.38 us p50 vs armed
93.18 us vs 126.51 us for the unmonitored control, i.e. the wake is as fast as
spinning while the core is parked rather than polling.

1. SPARKNET_ROCE_WFE=1 replaces the doorbell spin with LDXR + WFET. The
   authoritative read stays an acquire load (LDXR only arms the monitor), so no
   memory ordering is weakened; every park carries an absolute CNTVCT deadline
   so a missed wake costs at most one slice and the doorbell is re-read after
   every wake. Without FEAT_WFxT (AT_HWCAP2 bit 31) creation refuses rather
   than executing WFET blind, since there is no architectural timeout then.
2. SPARKNET_ROCE_WFE_SLICE_US (default 1000) is the park slice;
   SPARKNET_ROCE_WFE_DRAIN_US (default 2000) is a wall-clock CQ drain deadline
   replacing the "every 64 idle polls" rule, so fault-detection latency stops
   depending on how the park slices. Both are read only when the park is
   engaged: with the switch off the idle branch is byte-for-byte the
   pre-patch code.
3. roce_stat(7)/(8)/(9) report whether the park engaged and the resolved micro
   second values, so "the environment was set" and "this configuration is in
   effect" are separate, machine-checkable claims.

Measured (2026-11-29, six alternating arms, four-node Kasa plug meters):
active-load draw 361.92 W against flanking controls at 383.50 and 379.45 W
(-19.6 W, -5.1 %), with the controls agreeing to 4.05 W (1.1 %) and the effect
reproducing on all four nodes. No latency cost: every per-point median ttft
delta stayed within its own control-to-control spread (max 1.8 %), quality 5/5
and zero failed requests on every arm. That configuration is the default pair
above; the 100 us slice alone measured -10.2 W and the two together -10.8 W.
Wall power is the metric because /proc accounting cannot see a parked thread
(spin, armed and unarmed all report 100 % of a core).

Risks accepted with the switch: during idle the CQ is drained at most every
DRAIN_US (2 ms) instead of every 64 polls, so a failed RDMA write landing while
the proxy is idle is noticed up to 2 ms later. The GPU-side timeout and the
protocol are unchanged.

Tests: harness (dlopen against a live device) covers engage/fallback, both
knob refusals, the resolved values via roce_stat(8)/(9), and layout/ABI
identity (15 exported symbols unchanged, roce_layout byte-identical); the
proxy source compiles clean under -Wall -Wextra and the image build does not
change the ABI.

---
"""

body_lines = body.splitlines(keepends=True)
# git-format patch: paths already carry a/ b/ prefixes, and the body needs a trailing --
out = header + "".join(body_lines)
if not out.endswith("\n"):
    out += "\n"
out += "-- \n2.48.0\n"
pathlib.Path("0004-perf-oneshot-park-the-RoCE-proxy-on-the-doorbell-wi.patch").write_text(out, encoding="utf-8", newline="\n")
print("wrote patch,", len(out), "bytes")
