# Handoff: CPU spin-wait in vLLM on DGX Spark — what the forum says, what we measured, what to try

Audience: a vLLM/recipe agent session working on `spark-recipes` (the serving lane that runs on these hosts).
Written 2026-11-27 by the session that owns `ansible-sparks` (host-level config). Host facts here were measured
live, not read from the forum.

The two concerns are separate and must not be conflated:

| Concern | Owner | Status |
|---|---|---|
| **Frequency / governor / idle clocks** (a *host* setting: CPU ceiling, `performance` vs `schedutil`) | `ansible-sparks` playbook | plan exists, not applied |
| **CPU threads that spin at 100 % while waiting for the GPU** (an *engine* behaviour) | this recipe | untouched |

A CPU clock cap makes spinning cheaper. It does not stop the spin. If the engine stops spinning, the cap stops
mattering. Do the engine work first if you can only do one.

---

## 1. Hosts, paths, versions

Four nodes, all identical card (`NVIDIA DGX Spark`), reached as `spark-0f0b`, `spark-6d14`, `spark-6d90`,
`spark-6d24` (`*.shawndo.intra`). Head = `spark-0f0b` (`10.69.43.170`). Identical home paths on every node:

- operator checkout (latest `main`): `/mnt/c/Users/sdrew/code/github.com/taoofshawn/spark-recipes`
  (`C:\Users\sdrew\code\github.com\taoofshawn\spark-recipes` under WSL). **This is the newer tree** — use it for
  code reading and patch authoring.
- node checkout (what actually serves): `/home/sdrew/code/spark-recipes/deepseek-v41-flash-christopherowen`,
  branch `adopt-ds41f-inrepo` @ `a70b0b6`. It is **behind** local `main` (`6c35295`, "Adopt ds41f inrepo #103")
  and the lane's own recipe differs in one relevant way: the node tree carries the vendored build under
  `upstream/.work/build/vllm-19f2c20ed4d6-388e685a/context/vllm-source`, which local `main` does not ship
  (the vLLM source there lives in `experiments/` patches). Read code on `main`; verify image content against
  the node's `.work` tree or `docker exec`.
- lane constants: `site/lane.env`; serving config: `upstream/config/cluster.json`
- container: `spark-ds41f` on all four nodes, image `spark-ds41f:1120`
- vLLM in the image: `0.29.1rc1.dev187+gaf1c01499`

Host facts (all four nodes, unless a row says otherwise):

| Fact | Value |
|---|---|
| kernel | `6.17.0-1032-nvidia`, DGX OS OTA `7.5.0`, `/etc/dgx-release` SWBUILD 7.2.3 |
| CPU | 20 cores, 1 thread each. P-cores **Cortex-X925** = `cpu5-9,15-19`, 338 MHz–**3900 MHz**. E-cores **Cortex-A725** = `cpu0-4,10-14`, 338 MHz–**2808 MHz** |
| cpufreq driver | `cppc_cpufreq`, one policy per core (`policy0`…`policy19`), `auto_select=1` by default |
| governor | `performance` on every core, applied at boot by stock `/usr/lib/systemd/system/nv-cpu-governor.service` (= `cpupower frequency-set -g performance`) |
| `cpupower` | `/usr/bin/cpupower` (`linux-tools-common` + `linux-tools-6.17.0-1032-nvidia`) |
| thermal | 7 × `acpitz` zones, trip `104800` (104.8 °C). Unlabelled: which zone is TSOC/TS0P/TS0E is not exposed |
| GPU | capped by `nvidia-gpu-clocks.service` at `250,2100` MHz; under load ~2080 MHz, 58–61 °C, 10–20 W |
| EC firmware | `0x03000508` — the *older* one, read on `spark-0f0b` (see §7) |
| fans | on `spark-0f0b`, **no tach exposed**: `/sys/class/hwmon` has only `acpitz`, `nvme`, `mlx5` ×4, `mt7925_phy0` |
| `perf` | present (`armv8_pmuv3` cycles/instructions work) |

---

## 2. The forum threads

Read in this order.

### 2.1 Primary — caps *only* the P-cores

[Let's optimize ... DGX Spark](https://forums.developer.nvidia.com/t/lets-optimize-dgx-spark/387929) — jetspark, 2026-11-03.

- §3: cap **Cortex-X925 only** (`cpu5-9,15-19`) to 3000 MHz. TEB hardmode, TP2, GPU capped 1800 in every arm:

  | X925 cap | TEB score | TEB wall | Energy both nodes | Peak temp head/worker |
  |---|---|---|---|---|
  | 3900 (stock) | 91 / 90 (TF / vLLM) | 661 s / 962 s | 41.9 / 60.6 Wh | 84.2/78.5 °C, 89.7/78.0 °C |
  | **3000** | 91 / 88 | 661 s / 932 s | **38.5 / 53.2 Wh** | **67.5/65.1, 71.9/63.7 °C** |
  | 2600 | 91 / 94 | 691 s / 932 s | 37.6 / 49.9 Wh | 62.8/60.7, 64.0/59.9 °C |

  Claim: same throughput, 8–12 % less energy, hottest zone 17–18 °C lower. Explicit warning: **do not go below
  2808 MHz** (the E-core max) or the scheduler moves the hot threads to E-cores and you lose speed.
- §3 also states the mechanism we care about: inference engines keep 2–3 threads at 100 % on P-cores
  *spin-waiting* for the GPU; power grows faster than clock, so the top bins are the most expensive way to wait.
- Posts 12–17 (**the part that matters most for this recipe**): replacing the spin with `LDXR` + `WFET`:
  same wake latency (1.50 µs vs 1.43 µs p50), **+1.1 W instead of +6.2 W per waiting core**. Reported vLLM
  patch results: **−31 W per node pair, −9–13 % energy/token, peak head temperature −16.5 °C, long-context
  throughput unchanged**. Filed against `libcuda`'s internal spin as NVIDIA bug 7059330; TF issue
  [ashhart/TensorFold#2783](https://github.com/ashhart/TensorFold/issues/2783).
  PR map in post 17: `csrc/spinloop.cpp` + `shm_broadcast.py` (upstream), `b12x/comm/roce/_roce_proxy.c`
  (lukealonso fork), then `eugr/spark-vllm-docker`.
- How-to with code and the validation procedure (positive/negative controls): gist
  [Stop spinning: wait for the GPU with WFE on DGX Spark (GB10)](https://gist.github.com/jetnet/94c8dcfd5381985efd5030d8a4dca36d).
  TF patch gist: <https://gist.github.com/jetnet/206190be74c3b552a08874fd610889f0>. Public domain.
- Caveats stated by the author: `top` still shows 100 % CPU (`WFET` is an instruction, not a syscall — measure
  wall watts); every wait must be bounded (needs `FEAT_WFxT` / `HWCAP2_WFXT`); GPU-triggered wake is a
  measured property of GB10, validate per unit.
- Also §6: idle waste is dominated by the CX7 NIC (~18–20 W, ASPM off in firmware), not the CPU.

### 2.2 The measurement thread with the same mechanism and a 2600 alternative

[7.0.0-1019-nvidia CPU overheating](https://forums.developer.nvidia.com/t/7-0-0-1019-nvidia-cpu-overheating/383939) — vedrin.jeliazkov, 2026-09-21; see_spot_ruminate's reply (post 2) is the substantive one.

- vLLM TP2 over two Sparks: during decode the **head pegs 3 P-cores** (`VLLM::EngineCore` main thread +
  `Worker_TP0`), the worker 2. Aggregate CPU ~15 %, so aggregate monitoring hides it. `mpstat -P ALL 1` is the
  detector.
- X925 sweep 2600→3600 MHz, one 32k prefill + 32k decode per arm: prefill flat (2917→2952 tok/s), decode
  18.2–19.2 steps/s with no correlation to clock. zone0 decode plateau **57.4 °C at 2600 → 80.5 °C at 3600**;
  GPU moved only 53→59 °C. Conclusion: CPU-side heat, not GPU.
- End state reported: P-cores clamped to 2600, A725 untouched. Head-vs-worker gap **+18.8 °C → −0.4 °C**;
  head still burns +1.13 pinned cores (the spin is not removed), but ~29 °C cheaper.
- Links the upstream reports this matches:
  [vllm#21231](https://github.com/vllm-project/vllm/issues/21231) (Ray path, 3 cores at 100 %),
  PRs [#52814](https://github.com/vllm-project/vllm/pull/52814) and #52848 (configurable shm busy-wait — both
  unmerged), and nacyot's write-up <https://nacyot.github.io/artifacts/vllm-spin-wait-gb10-en/>.
- Steps in that post are the ones most people copy. Two warnings from my measurements apply to them (§5).

### 2.3 The competing lever: pin the engine to E-cores

[My Spark kept shutting down from heat ... one taskset line fixed it](https://forums.developer.nvidia.com/t/my-spark-kept-shutting-down-from-heat-no-logs-95-97-c-on-acpitz-turned-out-to-be-cpu-threads-not-the-gpu-one-taskset-line-fixed-it/386117) — vasenev.ea, 2026-10-17.

- TensorFold's ~2.4 cores of event-loop/RoCE polling sat on X925; moving the process to A725
  (`taskset -a -p -c 0-4,10-14`, or `AllowedCPUs=0-4 10-14` in a unit) cut peak 94 → 72 °C with no measured
  throughput loss on that engine.
- **Counter-measurement in the same thread (jetspark, post 6):** the same TEB run pinned to E-cores went
  662 s → 946 s (−30 %). Bounding only the head's `VLLM::EngineCore` (`taskset -a -p -c 0-4,10-14 $(pgrep -f
  VLLM::EngineCore)`) cost "no performance" in his test.
- Also in that thread: plain `taskset` before `docker run` does **not** reach the container; use
  `VLLM_SPARK_EXTRA_DOCKER_ARGS="--cpuset-cpus=..."` (eugr launcher) or the container's own cpuset.
- Hardware caveat from post 7: units that climb ~27 °C in 2 s on CPU load and hit the hot spot in 5–6 s are
  bad die-to-heatsink contact, not a scheduling problem. Our `spark-0f0b` sits at 76 °C hottest zone while
  nearly idle, 10–17 °C above the other three under the same nominal state — worth knowing before attributing
  everything to the engine.

### 2.4 Frequency mechanics (why the obvious recipe silently does nothing)

[How to fix CPU frequency in DGX Spark](https://forums.developer.nvidia.com/t/how-to-fix-cpu-frequency-in-dgx-spark/367604) — tsw303005, 2026-04-23.

- On the old 6.14 kernel `scaling_min_freq`/`scaling_max_freq` were ignored unless
  `cppc_cpufreq.auto_sel_mode=0` was on the kernel cmdline; from DGX OS 7.4 / 6.17 `auto_select` appears under
  `cpufreq/` and caps are honoured. NVIDIA's reply (post 6): `cpuinfo_cur_freq` is unreliable because the
  core can idle during the sampling window — **load an affinitised task and read `cpuinfo_avg_freq`**.
- yuanlinios (post 4) reports writing `auto_select=0` + `scaling_max_freq` per policy and seeing "the cap is
  not effective" on 6.14. Same symptom class as §3.1 below.

### 2.5 Thermal context (why the GPU cap was never the CPU lever)

[GPU clock sweep](https://forums.developer.nvidia.com/t/379389): capping the GPU barely cools it (63→56 °C) and
"my head node's SoC hot zone sits at 90–96 °C at every clock — the cap leaves the Grace cores untouched, so
don't expect it to fix a heat problem". And [fans barely speed up](https://forums.developer.nvidia.com/t/new-dgx-spark-fans-barely-speed-up-at-high-temps-and-cant-be-adjusted-critical-please-open-fan-control/386805):
NVIDIA's engineer (Paul, post 6) suggests "dropping the P core max clock should result in a SOC temperature
drop", and notes the `busy_loop_s` vLLM spin.

---

## 3. What our hosts actually do (measured 2026-11-26/27, `spark-0f0b` and `spark-6d24`)

### 3.1 Frequency caps are silently ignored while `auto_select=1`

Fixed work = one thread, `perl` 1e8-iteration accumulate, pinned with `taskset`. Time is wall seconds.
`avg` = `cpufreq/cpuinfo_avg_freq` sampled under load.

| `auto_select` | `scaling_max_freq` | wall time | `cpuinfo_avg_freq` | `scaling_cur_freq` reports |
|---|---|---|---|---|
| 1 (default) | 3900000 | 3.37 s | 3896 MHz | 3900000 |
| 1 | 3000000 | 3.37 s | **3896 MHz** | 3000000 |
| 1 | 1400000 | 3.36 s | **3889 MHz** | 1400000 |
| 0 | 3900000 | 3.37 s | 3892 MHz | 3900000 |
| 0 | 3000000 | 4.39 s | 3000 MHz | 3000000 |
| 0 | 1400000 | 9.52 s | 1375 MHz | 1400000 |

Consequences, all of them correction-worthy:

1. **`scaling_cur_freq` and `cpuinfo_cur_freq` lie** while `auto_select=1`: they echo the ceiling you wrote
   although the core runs at 3900. `perf stat` cycles agree (9109 vs 8993 Mcycles — noise, not a cap).
   `cpuinfo_avg_freq` under load is the honest probe. Any verification that reads `scaling_cur_freq` — which is
   what the forum posts recommend — will pass while the cap does nothing on our boxes.
2. **A written ceiling can read back correctly and still be inert.** With `auto_select=0` and a bare
   `echo 3000000 > scaling_max_freq`, the file read 3000000 and the core still ran at 3900 (3.37 s). Only after
   `cpupower -c 17 frequency-set -u 3000MHz` / `systemctl restart nv-cpu-governor` did the same state produce
   4.43 s. Reliable sequence: `auto_select=0` → `cpupower -c <cores> frequency-set -u <mhz>MHz` → re-read
   `scaling_max_freq` **and** `cpuinfo_avg_freq` under load.
3. **Toggling `auto_select` back to 1 resets `scaling_max_freq` to `cpuinfo_max_freq`** (3900000). The ceiling
   is not sticky across an `auto_select=1` write.
4. **Restarting `nv-cpu-governor` does not clobber an established ceiling** (`-g performance` alone leaves
   `scaling_max_freq` at 3000). Good for a oneshot unit; re-check after any OTA.
5. `cpuinfo_max_freq` is **not** changed by a cap (`3900000` even at cap 3000), so code that classifies "fast
   cores" from `cpuinfo_max_freq`/`cpu_capacity` keeps working. `cpu_capacity` reads 997 (X925) / 718–731 (A725).

### 3.2 The cap is expensive for genuinely CPU-bound work

3.37 s → 4.39 s at 3000 MHz is −30 % clock for a compute loop. That is the price *if* the thread is computing.
The forum's "no throughput loss" only holds for threads that are spin-waiting. On our box, at the moment of
measurement (GPU 96 % util, 16–20 W, load average 2.3), the serving processes used **0.08 cores total over
20 s** (one `VLLM::Worker_TP` thread at 5.8 % of a core, `VLLM::EngineCore` at 1.5 %). So:
- idle: nothing meaningful is spinning *right now*; the waste is **frequency**, not work — `performance` keeps
  P-cores at 3900 MHz while ~92 % idle.
- loaded: not measured here. Do not assume the forum's 3–30 °C applies until you have a per-core profile of
  *this* lane under decode.

### 3.3 `schedutil` does what it says, with no measured cost

At cap 3000 with `schedutil`: idle P-cores sat at 1378–2581 MHz, a spinning core went to 3000, and fixed work
took 4.41 s vs 4.39 s under `performance`. With no cap, `schedutil` idles at 1378 and boosts to 3900 under
load. `nv-cpu-governor.service` restart **does** clobber the governor choice (`performance` is its whole job).

### 3.4 What the container already does
- `--cpuset-cpus=5-9,15-19` — **the whole serving container is already pinned to the P-cores** (from
  `config/cluster.json` → `container.docker_run_args[13]`). E-cores are unused by serving.
- `--network=host --ipc=host --gpus=all --shm-size=16g --memory=112g`, restart policy `no`.
- `SPARKNET_ROCE_PROXY_CPU=big` — sparknet pins its RoCE proxy thread to the performance cluster
  (`fast`/`auto`/`dedicated` = highest core, 19; explicit list also accepted).
- `NCCL_IGNORE_CPU_AFFINITY=1`, `OMP_NUM_THREADS=8`, `NCCL_THREAD_THRESHOLDS=-2 -2 -2 1 1 1`.
- `VLLM_USE_SPINLOOP_EXT` **not set → 0**. The extension exists in the image (`csrc/spinloop.cpp`) but its
  fast path is `MONITORX/MWAITX`, which is **x86-only**; the `__aarch64__` branch is a bare `yield` loop with a
  100 ms timeout. Enabling it on GB10 would replace Python-level `sched_yield()` with C-level `yield` — same
  semantics, more CPU. Do not expect it to save watts; measure before/after if you touch it.
- `shm_broadcast.MessageQueue.wait()`: reader spins with `sched_yield()` for `SHM_SPIN_BUSY_LOOP_S = 0.002` s
  after each read, then parks on a zmq poll. The constant is hardcoded in the image
  (`vllm/distributed/device_communicators/shm_broadcast.py:77`), **no env override** (matches open PRs
  #52814/#52848). This is the 2 ms post-wakeup spin anchor the lane deliberately added for `ttft_p99`.

### 3.5 Doctor will fight a governor change

`upstream/scripts/kernel_readiness.py:203`:

```python
if data.get("governors") != ["performance"]:
    issues.append(f"{name}: CPU governors differ from performance: {data.get('governors')!r}")
```

surfaced by `spark_ds41f/doctor.py` as `set cpu governor to performance -> sudo systemctl restart
nv-cpu-governor.service`. Any host-side move to `schedutil` (or anything but `performance`) will make this
warning fire on every node. Coordinate before you change it: either the readiness check learns the sanctioned
alternative, or the host keeps `performance` and only the ceiling is capped.

---

## 4. Candidate work items (engine side)

Ordered by (expected value ÷ risk). None of this is applied; all of it needs a before/after on the same
workload with the GPU cap held constant.

**A. Port the WFE wait for GB10 into the two vLLM spin sites.** The measured prize is the largest of anything
in these threads: −31 W/pair, −9–13 % energy/token, −16.5 °C head peak, throughput unchanged.
- Sites: `shm_broadcast.MessageQueue.wait()` (reader spin, `sched_yield` for 2 ms) and the writer's
  `acquire_write` loop, plus `libcuda`'s internal `cudaDeviceScheduleAuto` spin (not patchable — that one stays
  until NVIDIA bug 7059330 lands).
- Implementation: gist code in §2.1 (public domain), `FEAT_WFxT` gate, per-waiter flag on its own page,
  bounded `WFET` slices (~1 ms), acquire re-read after every wake.
- Acceptance: identical outputs on a deterministic suite; `ttft_p50/p99` and steps/s within noise of the
  current 2 ms anchor; wall watts per node down at the plug (not `nvidia-smi`); peak `thermal_zone*` down.
  The lane's 2 ms anchor exists to kill 5 s stalls — a WFE version that reintroduces them is a regression even
  if it is cooler.
- Risk: turning the 2 ms `sched_yield` window into a park changes tail latency by design. Keep the current path
  behind a flag (`SHM_SPIN...` env or patch switch) so the A/B is one env line.

**B. Bound or relocate the 2 ms spin window itself** (cheap, no C): make `SHM_SPIN_BUSY_LOOP_S` configurable
and A/B 0.002 → 0.0005 → 0. This is exactly what upstream #52814 does; carrying a local patch is the small
version. Acceptance: no `ttft_p99` regression, less CPU on P-cores during decode, same steps/s.

**C. Per-core profile of this lane before any of the above.** Produce the datum the forum threads all have and
we do not: during a saturated decode burst, per-thread CPU with `ps -eLo tid,pcpu,comm` (or `perf`), mapped to
P-core vs E-core, plus the hottest `thermal_zone*` at 1 Hz. Without it, "the cap will save 15 °C" is an
inference, not a measurement. Detection recipe that works here:

```bash
# per-thread CPU of serving processes over 20 s (ps %CPU is lifetime-average; use /proc deltas)
snap() {
  for d in /proc/[0-9]*; do
    c=$(tr '\0' ' ' < "$d/cmdline" 2>/dev/null | cut -c1-45)
    case "$c" in
      *VLLM*|*vllm*|*python*)
        for t in "$d"/task/*; do
          s=$(cat "$t/stat" 2>/dev/null) || continue
          set -- $s
          echo "$(basename "$d")/${t##*/} $(( $14 + $15 ))"
        done ;;
    esac
  done
}
snap > /tmp/a; sleep 20; snap > /tmp/b
awk 'NR==FNR{a[$1]=$2; next} ($1 in a){d=$2-a[$1]; if (d>10) printf "%3d%%  %s\n", d/20, $1}' /tmp/a /tmp/b | sort -rn

# honest clock under load (cap applied first) — NOT scaling_cur_freq, see §3.1
cat /sys/devices/system/cpu/cpu17/cpufreq/cpuinfo_avg_freq

# hottest zone
sort -n /sys/class/thermal/thermal_zone*/temp | tail -1
```

**D. Engine-on-E-cores (only the engine core, not the container).** jetspark's narrow variant: bound
`VLLM::EngineCore` to `0-4,10-14` and leave workers on P-cores. Reported "no performance cost" on one unit,
−22 °C on another engine. With the container cpuset at `5-9,15-19`, this needs a separate cpuset for that
process (systemd `AllowedCPUs=` is not available inside the container; `taskset` from the host works:
`taskset -a -p -c 0-4,10-14 $(pgrep -f VLLM::EngineCore)`). Cheap to try, easy to revert, treat as an
experiment with a measurement, not a default.

**E. Do not** copy the "whole process to E-cores" recipe: −30 % on TEB in the same thread that proposed it, and
with a 3000 MHz P-core ceiling the marginal gain shrinks further.

---

## 5. Contract with the host side (`ansible-sparks`)

If the host caps P-cores, this recipe must not undo it:
- nothing here writes `scaling_max_freq`; `nv-cpu-governor` (`-g performance`) does not clobber a ceiling
  (verified) but **does** reset a non-performance governor;
- `auto_select` will be `0` on P-core policies after the cap is applied. Code that assumes firmware autoselect
  is on (e.g. "the firmware will boost to 3900 for me") must be checked. `cpuinfo_max_freq` stays 3900000, so
  sparknet's `big`/`fast` placement and `config.py:fast_cpus()` (capacity-based) are unaffected;
- if the host moves to `schedutil`, `kernel_readiness.py` fails (§3.5).

Proposed host-side shape (for reference; not implemented): oneshot unit that writes `auto_select=0` for the
P-core policies **first**, then `cpupower -c 5-9,15-19 frequency-set -u 3000MHz`, `RemainAfterExit`,
`ExecStop` restoring 3900 MHz, verification via `cpuinfo_avg_freq` under load — never `scaling_cur_freq`.

## 6. Measurement hygiene

- Report wall power at the plug, not `nvidia-smi` (GPU power is 12–27 % of system draw on GB10).
- Use discrete-step reality: GB10 snaps clock requests (`-lgc 1200` → 1098 MHz observed by the forum).
- Decode `tok/s` swings ±40 % run-to-run on MTP acceptance; judge with steps/s or repeated runs.
- `top`/`ps %CPU` shows 100 % for a `WFET`-parked thread (it is an instruction, not a syscall). Wattage is the
  metric there.
- `ps -Lo pcpu` is lifetime-average; sample `/proc/<pid>/task/*/stat` deltas instead.

## 7. Fan firmware (context, do not act on the hosts)

NVIDIA ships two fan curves in one EC image; on units with the slow curve the fans hold idle speed to 80 °C
and only reach ~3100 rpm at 92 °C of a 4350 rpm maximum, while the trip point is 104.8 °C. EC `0x03000d07`
deliberately made the fan/thermal register block read-only, closing the community override
(`dgx-spark-fan-control`, `dgx-spark-fan-override`). Our hosts are still on `0x03000508`, where the override
works — but that firmware exposes no fan tach to `hwmon`, so any fan work is blind, and an OTA to 7.6 removes
the option. Treat as a separate OTA decision, not part of this handoff.

---

## 8. Source links

- <https://forums.developer.nvidia.com/t/lets-optimize-dgx-spark/387929>
- <https://forums.developer.nvidia.com/t/7-0-0-1019-nvidia-cpu-overheating/383939>
- <https://forums.developer.nvidia.com/t/my-spark-kept-shutting-down-from-heat-no-logs-95-97-c-on-acpitz-turned-out-to-be-cpu-threads-not-the-gpu-one-taskset-line-fixed-it/386117>
- <https://forums.developer.nvidia.com/t/how-to-fix-cpu-frequency-in-dgx-spark/367604>
- <https://forums.developer.nvidia.com/t/new-dgx-spark-fans-barely-speed-up-at-high-temps-and-cant-be-adjusted-critical-please-open-fan-control/386805>
- <https://forums.developer.nvidia.com/t/379389> (GPU cap sweep)
- <https://gist.github.com/jetnet/94c8dcfd5381985efd5030d8a4dca36d> (WFE how-to, code)
- <https://gist.github.com/jetnet/206190be74c3b552a08874fd610889f0> (TensorFold WFE patch)
- <https://github.com/vllm-project/vllm/issues/21231>, <https://github.com/vllm-project/vllm/pull/52814>
- <https://nacyot.github.io/artifacts/vllm-spin-wait-gb10-en/> (independent vLLM analysis)
