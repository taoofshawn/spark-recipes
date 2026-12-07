# SPARKNET_ROCE_WFE — park the sparknet RoCE proxy on the doorbell with LDXR+WFET

Status: **SHIPPED as sparknet site patch S1** and serving since 2026-11-29 (image rebuilt,
distributed, booted and gated; see research.md 2026-11-29).

The gate passed 2026-11-28: a GPU store does wake a core parked in `WFET` on this hardware
(`ldxr+wfet` p50 451.07 µs against the `spin` floor 451.39, with the no-monitor control at 519.73;
short window 93.18 vs 93.38 vs 126.51).

The first A/B (2026-11-28) looked like "cooler but slower" and nothing was shipped on it. **That
reading was retracted 2026-11-29**: the thermal delta was smaller than the 10.9 °C spread between
two unpatched runs, and the apparent latency regression was a whole-sample-round excursion that the
unpatched baseline also shows. The six-arm round 2 (2026-11-29) then measured the real effect with
alternating controls, and the Kasa plugs (2026-11-30) gave it a power number: **−19.6 W four-node
active load (−5.1 %) at no latency cost**, with controls agreeing to 4.05 W. See
`deepseek-v41-flash-christopherowen/research.md` for both entries and the correlation.

Two mechanism facts that changed how this can be deployed (both verified 2026-11-28):
- `_proxy.py` hashes the source file it **reads at runtime**, so a pre-built patched `.so` under its own
  content hash is never selected; and `bin/start.sh` always passes `--replace`, which recreates the
  container from the image and erases any `docker cp`. The env switch needs a recreation too. A patch can
  therefore only be exercised inside a container that survives — `docker restart` preserves the writable
  layer and the env — so an arm is: start, `docker cp`, delete the cached `.so`, restart all four
  simultaneously in worker-first order.
- `/proc` CPU accounting cannot see a park (spin/armed/unarmed all account 100 %), so the core-share
  criterion in §5 of the handoff is not admissible for this patch. Thermals are; and the host has no
  power rail, so wall watts come from the external Kasa plug meters (one per node, Prometheus).


## Why this and not the handoff's item A

The 2026-11-27 spin-wait survey (`../handoffs/HANDOFF-vllm-spin-wait.md`) ranked a WFE patch in vLLM's `shm_broadcast`
`MessageQueue.wait()` first. Measured on this lane 2026-11-27, that site does not appear in the
profile. The cores go to two proxy threads:

| thread | share of one core | source |
|---|---:|---|
| `VLLM::Worker` (NCCL proxy progress, `std::this_thread::yield()`) | 99 % | libnccl, built in-image |
| `VLLM::Worker_TP` (python worker) | 61 % | vLLM |
| `sparknet-proxy` (`proxy_main`, `ROCE_IDLE_SPINS`) | 54 % | sparknet `_roce_proxy.c`, **compiled at runtime** |

Container total 2.1–2.3 cores at rest. This patch targets the third row, the only one that is
cheap to change: plain C, compiled by the host gcc from a source file that ships in the image,
cached under a content hash.

## What was verified without touching the running engine

| check | result |
|---|---|
| `AT_HWCAP2` WFXT | `0x801af3ff`, bit 31 set → FEAT_WFxT present, WFET legal |
| WFET executes and is bounded | `wfe-probe.c` (this directory), cpu2/cpu12: armed p50 0.46 µs, unarmed 92.9 µs |
| a coherent CPU store wakes the armed monitor | armed p50 0.46 µs vs spin 0.45 µs vs unarmed 92.9 µs — the gist's separation, reproduced |
| negative control really is a control | first attempt was broken (`sevl` left the event register set, so WFET returned immediately and looked identical to spin). Fixed by draining the event; that is the trap to avoid when re-running this |
| /proc CPU accounting cannot see the difference | spin / armed / unarmed all account 100 % CPU; nanosleep 50 µs accounts 2 %. **Watts and thermals are the only admissible metric** — `top` is not evidence |
| patched proxy compiles clean | host gcc `-Wall -Wextra`, `libibverbs`, 72 KB `.so` (73,704 B) |
| ABI unchanged | all 15 exported symbols identical to the original build |
| layout unchanged | `roce_layout()` byte-identical |
| switch engages, and is observable | new `roce_stat(7)`: 0 unset, 0 for `=0`, **1 for `=1` on a real device** (`rocep1s0f0`). No silent-inert failure mode |

## What is NOT verified

1. **A GPU store waking the parked core.** The doorbell is rung by a GPU kernel
   (`_device.py:236 roce_doorbell`, a `__device__` store into mapped host memory), so the
   CPU-writer result above does not cover the case that matters. `wfe-gpu-probe.cu` is written
   and compiled (`nvcc -arch=sm_121`, builds clean) but has **not been run**: it creates a CUDA
   context beside an engine holding 87 GB, which is exactly the risk we cannot take while the
   lane is this session's backend.
2. **Wall power and thermals.** No admissible metric yet (see above). The 20-core SoC exposes no
   power rail in `hwmon`, no `/sys/class/powercap`; `nvidia-smi` reports GPU only, which is 12–27 %
   of system draw. This needs an external meter, or a `batt`/PDC read if one exists on the node.
3. **Correctness under load.** The protocol is unchanged (the authoritative read is still an
   acquire load; LDXR only arms the monitor; every park is bounded by a 1 ms CNTVCT deadline),
   but "unchanged by inspection" is not "passed a 993K-token prefill and a 16-stream decode".

## The patch

`mkpatch.py` regenerates `_roce_proxy.wfe.c` from `_roce_proxy.orig.c` (fetched verbatim from the
image). Six changes: `sys/auxv.h`; the WFE helpers after `ROCE_IDLE_SPINS`; two ctx fields; the
`SPARKNET_ROCE_WFE` resolution beside the existing `SPARKNET_ROCE_PROXY_CPU` read (refuses with a
clear error if the CPU lacks WFXT rather than executing WFET blind); the park inside
`proxy_main`; and `roce_stat(7)`.

Default is **off**. The variable is the whole A/B:

```
SPARKNET_ROCE_WFE=1   park with LDXR+WFET
unset / 0             today's spin path, unchanged behaviour
```

## To deploy it as a test (pre-ship method; superseded by the series patch)

```
docker cp roce_proxy-wfe.c  spark-ds41f:/usr/local/lib/python3.12/dist-packages/sparknet/oneshot/_roce_proxy.c
docker exec spark-ds41f rm -f /opt/sparknet/roce/roce_proxy-*.so      # content hash changes -> rebuild
```
then restart the lane with `SPARKNET_ROCE_WFE=1` added to the shape's environment. That last step
is the one that needs the engine down.

## To ship it — done 2026-11-30, record of how

The proxy source lives in sparknet, taken from
`experiments/2026-10-26-spark-ds41f-candidate/candidate-55/sparknet/`. Shipped as **site patch S1**:
`0004-…park-the-RoCE-proxy…` appended to that directory's `series` (now four patches), identifiers
re-derived by `bin/spark build prepare --lock --only sparknet`, and `expected_labels` plus
`site/lane.env` moved to the sparknet tree `326f1bb5200a`. `VENDORED-AT.md` carries the details and
the re-apply recipe. **Do not** ship it by leaving a `docker cp`ed file on the nodes — that breaks the
release lock, and `bin/start.sh --replace` erases it anyway.

Shipped: image rebuilt, distributed, first booted and gated on 2026-11-29 — the boot, the gates
and the power reading are in `research.md` for that date. The procedure below is kept as the
record of how a series-patch change is shipped.

## Switch-window plan (pre-ship procedure; both items below are done)

Both open measurements need the engine down, because both need either a CUDA context beside it
or a second engine configuration. The env var reaches the container from
`upstream/config/cluster.json` `.environment` (line 86 today carries `SPARKNET_ROCE_PROXY_CPU`;
`SPARKNET_ROCE_WFE` goes beside it and is inherited by `tp4-ring-4k` via `extends: tp4-ring`).

**Step 0 (2 min, before stopping anything).** Confirm the backend is really switched to a remote
model, then `./bin/stop.sh --dry-run` (already verified working) and note the log dir it prints —
the captures are the only copy of the container logs once the containers are gone.

**Step 1 (5 min, on the stopped cluster).** Run the GPU-writer probe. This is the gate:

```
nvcc -O2 -arch=sm_121 -o wfe-gpu-probe wfe-gpu-probe.cu      # already builds clean
taskset -c 12 ./wfe-gpu-probe 2000 200000 12                # E-core 12, away from anything
```

Read it as: `ldxr + wfet` p50 within a few µs of `spin` → the GPU store wakes the core, proceed.
`ldxr + wfet` ≈ `ldr + wfet (no monitor)` (hundreds of µs to ms) → **stop; do not adopt.** The
whole value of the patch rests on that one separation, exactly as the handoff insists.

**Step 2 (10 min).** Deploy and A/B on the real workload, one variable:

```
docker cp _roce_proxy.wfe.c spark-ds41f:/usr/local/lib/python3.12/dist-packages/sparknet/oneshot/_roce_proxy.c
docker exec spark-ds41f rm -f /opt/sparknet/roce/roce_proxy-*.so
```
add `"SPARKNET_ROCE_WFE": "1"` to `upstream/config/cluster.json` `.environment`, start the lane,
then for **each** arm (`=1` and unset, same boot, warm engine):

| metric | how |
|---|---|
| `sparknet-proxy` core share | `/proc/<tid>/stat` deltas over 30 s (`HANDOFF-vllm-spin-wait.md` §4 item C has the snippet) |
| park really engaged | `roce_stat(7) == 1` in `stats()` — the anti-silent-inert check |
| steps/s, `ttft_p50/p99` | the recipe's own bench; `ttft_p99` is the regression that matters |
| hottest `thermal_zone` | `sort -n /sys/class/thermal/thermal_zone*/temp \| tail -1` |
| wall watts | **external meter only** — no rail is exposed on this host (checked: no `powercap`, `hwmon` has only `nvme`/`mlx5` temperature). Without a meter, report thermals + cores and say watts were not measured |

Accept only if `ttft_p99` is within noise of today's 2 ms anchor, the proxy's core share drops, and
the hottest zone drops. A cooler engine that reintroduces tail stalls is a regression.

**Step 3 (only if Step 2 passes).** Make it a fourth sparknet site patch + new tree label + image
rebuild, record it in `VENDORED-AT.md`, and re-verify the five image labels. Not before.

## Results (all three stages complete)

**Step 1 (the gate): PASSED 2026-11-28.** A GPU store wakes a core parked in WFET on this hardware.
Head node, waiter on core 12, lane down, `HWCAP2_WFXT=1`, CNTFRQ 1 GHz. Short window (`n=500`):
`spin` 93.38 µs p50, `ldxr+wfet` **93.18**, `ldr+wfet` (no monitor) 126.51. Long window
(`n=2000`): 451.39 / **451.07** / 519.73. The armed arm matches spin to 0.3 µs while the
unmonitored control sits +33 to +68 µs above it — the separation the patch depends on, with the
negative control making it non-ambiguous. Caveat: measured on an E-core (core 12 is not in the
capped P-core set); the A/B's per-rank `roce_stat(7)=1` is what covers deployment.

**Step 2 (the A/B): ran 2026-11-28, result inconclusive — the item stays open.** Engagement
confirmed (`roce_stat(7)=1` on four ranks), quality 5/5 both arms, 0 failed requests, restore
verified. But at `--min-samples 3` the CIs were ±85 % / ±51 % on the contested points, and the
apparent ttft regression turned out to be a **whole-round excursion** (all 16 requests in one
round, none in the neighbouring rounds) that the unpatched baseline shows too. The thermal delta
(−4 to −5 °C) is not attributable: two *unpatched* runs differ by 10.9 °C on the head.
Details and the retraction: `deepseek-v41-flash-christopherowen/research.md`, entry 2026-11-28,
"Correction 2026-11-29".

**Step 2b (next):** shorten the park slice (~100 µs) or drain on a wall-clock deadline instead of
every 64 outer iterations, then re-run with `--min-samples ≥ 6` and round-aware analysis.
Shipped as site patch S1 (research.md 2026-11-29).

## Known behavioural deltas of the `=1` arm (read off the patched loop)

The protocol is untouched, but two cadences change when the park is on, and both are things to
look at in the A/B:

1. **CQ drain cadence while idle.** The loop drains the completion queue every 64 outer
   iterations. Spinning, that is microseconds; parked at 1 ms per slice, it becomes ~64 ms. A
   failed RDMA write that lands while the proxy is idle is therefore noticed up to ~64 ms later
   than today. Not a correctness hole (the GPU-side timeout is separate and unchanged) but it is
   a latency change in fault detection.
2. **`ROCE_IDLE_SPINS`' nanosleep effectively never fires.** 20 M idle iterations at ~1 ms each is
   ~5.5 h, so the 20 µs nap that protects an idle runtime is replaced by the park itself. That is
   the intent — the park *is* the cheaper nap — but it means the `idle` counter no longer means
   what it did, and a future reader should not "fix" it back to a nap without measuring.

If either matters in production, the fix is to make the slice shorter (e.g. 100 µs) or to drain
on a wall-clock deadline rather than every 64 iterations. Neither was in the patch for round 1, on
purpose: the A/B should measure the minimal change first. Both are implemented as environment knobs
for round 2.

## Round 2 — the two knobs, as arms

`mkpatch.py` regenerates `_roce_proxy.wfe.c` with two additions to the same switch, read only when
the park is engaged — with `SPARKNET_ROCE_WFE` off the idle branch is byte-for-byte the original
code, so the control arm is not quietly re-tuned by these defaults:

| knob | meaning | default |
|---|---|---|
| `SPARKNET_ROCE_WFE_SLICE_US` (3a) | the WFET park slice | **1000 µs** — the shipped value (round 2 explored 100; still reachable by setting it) |
| `SPARKNET_ROCE_WFE_DRAIN_US` (3b) | wall-clock CQ drain deadline in µs; 0 keeps the `idle % 64` rule | **2000 µs** — the shipped value (0 still selects the legacy rule) |

These defaults are the round-2 winner, arm 4. The arms below were run with the *exploratory*
defaults (100 / 0) in force; what ships is 1000 / 2000, and the recipe sets both explicitly in
`config/cluster.json` so the delivered behaviour does not depend on the compiled-in pair.

Both refuse a non-integer, out-of-range, or zero-for-slice value through the proxy's error string,
naming the variable — an arm whose knob silently fell back to a default is the failure mode that
motivated the observables. `roce_stat(8)` / `roce_stat(9)` report what each resolved to (µs) from the
live context, so "the env var was set" and "this arm's value is in effect" are separate claims.
The switch-window plan below is the pre-ship procedure; the verified run of it is the `Results`
section.

**Build + harness, 2026-11-28.** Head node host gcc 13.3 with the runtime's exact flags plus
`-Wall -Wextra`: clean, `roce_proxy-wfe.so` 73,800 B; the original source builds clean under the same
flags; 15 exported symbols identical by name. Harness run on the head against `rocep1s0f0`: every
case passes — unset and `=0` reach the same device-discovery failure point with no WFXT complaint,
the knobs are inert while the switch is off, `=1` engages with slice 100 µs and drain 0 (the %64 rule),
`SLICE_US=1000` + `DRAIN_US=2000` reports 1000/2000, `SLICE_US=100` + `DRAIN_US=2000` reports 100/2000,
and `1e6` / `-5` refuse with the variable named. Still not proven by the harness: that a GPU store
wakes the parked core (the gate passed separately), and the drain cadence itself, which is only
observable through behaviour under load.

Arms as they will be configured (env-only, so each is reproducible from git): control = switch off;
3a = `=1` with `SLICE_US=100`; 3b = `=1` with `SLICE_US=1000` + `DRAIN_US=2000` (deadline alone, so it
is not confounded with 3a); 3a+3b = `=1` with `SLICE_US=100` + `DRAIN_US=2000`.
