# research.md — `deepseek-v41-flash-christopherowen`

Provenance, decisions, measurements and watch items for the second DeepSeek-V4.1-Flash lane.
`README.md` is the ops doc; this file is the audit trail.

---

## 2026-11-22 — adoption, Phase 1 (vendored recipe, no bring-up)

**Status at the end of Phase 1: recipe present and statically validated. Nothing built,
nothing deployed, no lane touched.** (Phase 2 has since run — see the entry below, which is
the current state: built, distributed, booted, gated, benched, and the lane is **active**.)
Phase 2 (build → distribute → boot → gates → bench) was written as a separate
handoff for an off-spark model, because it needs the sparks stopped:
**`.research/HANDOFF-ds41f-inrepo-phase2-20261122.md`**, executed off branch
`adopt-ds41f-inrepo`.

### Provenance

| | |
|---|---|
| upstream | `github.com/christopherowen/spark-ds41f` (Apache-2.0) |
| release | **`spark-ds41f-1120`** (annotated tag, 2026-11-20) → commit `d3d40d941f2752fea95aa770eb10d41b5ad5aa1a` |
| forum thread | [NVIDIA DGX Spark, "New Deepseek 4.1 flash recipe"](https://forums.developer.nvidia.com/t/384438) (`t384438`, 204 posts, last activity 2026-11-22) |
| layout | **in-repo**, vendored under `upstream/` — not a fork. Rationale and the four obstacles that forced it: `.research/HANDOFF-ds41f-inrepo-20261122.md` |
| vendored files | 1,426 (closure-only: CLI, build inputs, 786 patches, manifests, docs, sonar corpus, `host/recovery/`) |
| excluded | ~30,800 files: bench receipts under `experiments/**/{runs,receipts,results}`, `tests/`, `state/`, `site/` — none read by build/doctor/cluster/bench |
| byte identity | the 1,426 vendored files were extracted from a `spark-ds41f-1120` checkout and validated to carry **no CR bytes** in any text file; the build closure (730 files: 5 series + 725 patches) is byte-exact, so `git am` sees what upstream shipped |
| weights | `deepseek-ai/DeepSeek-V4.1-Flash-1017` @ `1bae0e10` — the release lock's `v41-flash-1017` snapshot, already on all four nodes; **zero weight modification** |

### Why this lane, given we already serve DeepSeek-V4.1-Flash

The existing lane is SGLang/knapcio with the host four-PF NCCL library. This one is vLLM +
sparknet `oneshot-ring4` with **NCCL inside its own image**, and a promotion contract (release
locks, per-tree image labels, qualified shapes, per-request acceptance receipts). It is an
independent implementation of the same model on the same hardware — useful as a comparison
lane, and the only lane here whose image content is attested by five git-tree labels.

### Decisions

| # | decision | why |
|---|---|---|
| D1 | **Vendor in-repo, do not fork** | `deployment.repository` is already `taoofshawn/spark-recipes` on every node, so `cluster sync`/`git pull` carry the recipe with no second checkout. A fork would need a new repo, a second push target, and a second pull path per node |
| D2 | **Four site patches in the vendored tree, recorded in `upstream/VENDORED-AT.md`** | upstream's tooling assumes its checkout *is* the repo root. The patches are minimal and each one is load-bearing (see VENDORED-AT: secret scan, dirty check, `profile_committed`, tracked `site.json`) |
| D3 | **Node map is `config/nodes-ring4.json`** | `*.local.json` is failed by upstream's secret scan when tracked, and `config/nodes.json` is the 3-node triangle default that `cluster sync` rewrites unconditionally |
| D4 | **2-PF subset per neighbour** | sparknet rejects four PFs on a ring (`a neighbour ring has no spare rail`). This lane advertises `rocep1s0f0`/`rocep1s0f1`; the host keeps all four (shared netplan, contract digest unchanged) |
| D5 | **`tp4-ring-4k` at the external 4 KiB receipt's sizing, `--unqualified-shape`** | our host is `6.17.0-1032-nvidia`, stock 4 KiB pages, Secure Boot on, no memory saver. Upstream's *qualified* `tp4-ring` needs the 64 KiB kernel + memory saver. `docs/setup.md` records an external site running exactly our variant (1M ctx / 16 seqs / KV 10.5 GiB) with MemAvailable 18–21 GiB through a 993K prefill. We adopt that receipt and gate it ourselves (Phase 2 G6/G8) rather than change the host baseline |
| D6 | **`NCCL_IB_MERGE_NICS=1` left as upstream ships it** | merge only applies to ≥2 stripes per link; our map has one HCA per neighbour, so the value is inert. Upstream's own ring example pairs two PCIe roots per neighbour and needs it. Changing it would be an unmeasured deviation from the release lock |
| D7 | **`NCCL_SWITCHLESS_BIDIRECTIONAL=2` kept, A/B scheduled** | upstream's shipped default assumes two PCIe roots; ours is one root. Phase 2 measures `=1` vs unset and keeps the winner |
| D8 | **Served name `deepseek-v41-flash`** | same as the SGLang lane, so GLM↔DeepSeek is the only proxy edit and `SPOOF_FROM` already contains it. Two lanes on one name is safe because only one serves at a time |
| D9 | **Guard table is per-recipe, with all four lanes' container names** | upstream's interlock matches only `spark-ds41f` and `^dsv41-`; it cannot see `glm53-*`. The one-lane-at-a-time precondition is this recipe's `bin/guard.sh` |
| D10 | **`deployment.branch` = the adoption branch, not `main`** | `cluster sync` refuses any commit not published on that branch. Pinned to `main` while the recipe is unmerged, every sync aborts "not published on origin/main". `bin/start.sh` enforces the same pin on the local checkout (wrong branch, or tracked edits → exit 4). Flip both to `main` in the merge commit |
| D11 | **Container removed on stop (repo teardown rule)** | upstream's `cluster start` refuses an existing exact container without `--replace`, and its memguard units can be left armed. Logs are captured per node first; JIT caches live in `{checkout}/cache` |

### What Phase 1 verified (all read-only, no container touched)

| check | result |
|---|---|
| `upstream/bin/spark doctor` | `configuration OK` |
| `upstream/bin/spark doctor --live` | `configuration OK; live cluster matches with 10 warnings`, 0 ERROR |
| `cluster start` (plan) | `4 nodes, TP4, context 1,048,576, KV 10.5 GiB, image spark-ds41f:1120`; startup order 3→2→1→0 with startup memguards |
| `render spark-0f0b` | `--served-model-name deepseek-v41-flash`, `NCCL_IB_HCA==rocep1s0f0,rocep1s0f1`, `NCCL_SOCKET_IFNAME=wlP9s9`, **no** `NCCL_IB_GID_INDEX`, `SPARKNET_ROCE_SUBNETS={"rocep1s0f0":"10.10.1.0/24","rocep1s0f1":"10.10.4.0/24"}`, `VLLM_HOST_IP=10.69.43.170` |
| `site/gate-gid-slot.sh` (live, all 4 nodes) | PASS — exactly one IPv4 RoCE v2 GID on each of the 4 routed PFs, 16/16 |
| `site/fabric/preflight.sh` | the host fabric contract, unchanged from the other three lanes (`CONTRACT_DIGEST` identical) |
| `bash -n` on every shell script in the recipe | clean |
| `bin/start.sh --dry-run` / `bin/stop.sh --dry-run` (throwaway copy) | guard verdict, drift assertion, and the exact delegate commands |

The 10 `doctor --live` warnings are the host baseline all four lanes share (64 KiB kernel,
memory saver, NVMe APST/coalescing, headless boot, modeset, UEFI order on two nodes,
de-fragmentation, image not yet built). Full list and dispositions:
`.research/HANDOFF-ds41f-inrepo-20261122.md` §6.1. **Do not run `sudo nmcli radio wifi off`** —
this site's management network *is* `wlP9s9`, and upstream's "management port off wireless"
warning assumes a wired mgmt port.

### Toolchain notes (gotchas found while building this)

- upstream imports `fcntl` → **its CLI only runs on Linux**. `doctor`/`build`/`cluster` must
  run on a node; the workstation can only hold the tree.
- the vendor script and the site appliers **must write LF**. A CRLF checkout on the Windows
  workstation produced `$'\r': command not found` in `cluster.env` and would have made
  `git diff d3d40d94` report every patched file. Appliers now force `newline="\n"`, and the
  recipe ships `.gitattributes` `* -text` so a future CRLF checkout cannot rewrite patch bytes.
- `host/recovery/` is required by `scripts/host-recovery` (setup stage 1) but was not in the
  build closure — added to the vendor list. 10 extra files.

### Phase 2

Written as `.research/HANDOFF-ds41f-inrepo-phase2-20261122.md` — execute it off the
`adopt-ds41f-inrepo` branch, on a session not hosted on the sparks. Build → distribute → boot
→ gates G1–G10 → D7 A/B → bench. The recipe stays `--unqualified-shape` until a run of ours is
promoted into `upstream/manifests/suites/`.

### Watchlist

| item | state at adoption | action |
|---|---|---|
| upstream `main` | **83 commits past the pin**, tip `candidate-68` (2026-11-22) — candidate work (LSA, CopyDrafter, adaptive verification, c32), never a deployment branch | deploy only a promoted `spark-ds41f-*` tag; re-vendor = new pin + re-verify the four patches + re-run `doctor` |
| forum `t384438` | 204 posts, active daily | read before any re-pin; the thread is where external 4 KiB receipts appear |
| our own qualified shape | none — `tp4-ring-4k` is unqualified | after Phase 2's bench, promote the run into `upstream/manifests/suites/` and drop `--unqualified-shape` |
| 64 KiB kernel / memory saver | not adopted | out of scope; a host-wide change that would affect every lane |

---

## 2026-11-22 — first real run: build, boot, gates, bench, D7 A/B (lane left active)

**what:** Phase 2 ran end to end on the live cluster. Image built on `spark-0f0b` from the pinned
lock (digest-pinned base `3cf14c52…`, wall 1026 s, low-water MemAvailable 75.8 GiB), distributed to
all four nodes (identical `sha256:bdd9f6dffc…` on every node), booted with `./bin/start.sh`
(`tp4-ring-4k`, `--unqualified-shape`), gates G1–G10, Sonar bench, then the D7 three-arm
comparison. The lane is left running as the active recipe; the proxy was not touched
(`BACKEND_MODEL=deepseek-v41-flash` already, no recreate).

**build labels (verbatim):** `local.spark-ds41f.vllm.tree=8fc99ca7546c`,
`nccl.tree=6af10aa730a6`, `tilelang.tree=741806c73571`, `tile_kernels.tree=cb2fa41c8af2`,
`sparknet.tree=e06f6a0675cb`; smokes: TileLang import ok, sparknet ABI 10, GPU import ok.

**gates:** G1 one model entry `deepseek-v41-flash`, `max_model_len 1048576`. G2 `"The capital of
France is Paris."`. G3 `tool_calls` function `get_weather`, arguments `{"city":"Paris"}` — valid JSON.
G4 the emoji+CJK probe came back character for character. G5 **0 `NCCL WARN` lines on all four
containers**. G7 mean acceptance length 3.87 / 3.38 (> 1). G8 a 993,072-token prompt was accepted and
answered. G9 the NVFP4 lane's `start.sh --dry-run` refused with exit 1 naming `spark-ds41f`. G10 the
upstream path refused with exit 1 ("a spark-ds41f container is running").

**D7 A/B (Sonar decode matrix, warm engine, Sonar pinned at `110945d61238`):**

| arm | prose-c1 | prose-c4 | code-c1 | code-c4 |
|---|---|---|---|---|
| `=2` shipped (pass 1) | 77.624 ±0.36% | 235.518 ±11.1% | 87.98 ±32.1% | 292.504 ±1.15% |
| `=1` | 78.251 ±1.05% | 225.915 ±10.8% | 96.659 ±1.72% | 291.462 ±1.54% |
| unset | 70.281 ±33.7% | 234.129 ±12.1% | 81.303 ±65.3% | 293.188 ±1.55% |
| `=2` shipped (pass 2) | 78.681 ±1.4% | 241.680 ±3.99% | 87.995 ±33.8% | 291.967 ±0.22% |

Decision: **keep the shipped `=2`**. `=1` is below `=2` at c4 in both passes and level at c1; its
apparent +9.9% at `code-c1` sits against `=2` passes whose CIs are 32–34%, so it is not a win. The
unset arm is inside `=2`'s noise at c4 and worse at c1. The config on the branch is the shipped value.

**Record bench run** (label `2026-11-22-site-shawndo-tp4-4k`, receipts in `site/bench/…`): quality
gate 5 checks passed; decode matrix prose c1 65.27 ±65%, c2 137.05, c4 245.41 ±3.7%, c8 395.76,
c16 521.33; code c1 97.14 ±0.61%, c2 170.43, c4 291.33 ±1.6%, c8 488.61, c16 720.85. Single-stream
(300 s closed, 10 windows): **77.88 tps ±7.45%**, tpot p50 12.25 ms, ttft p50 0.121 s, accepted per
draft 1.4485 — flagged `foreign: 1`, so Sonar marks the point non-comparable.

**gotchas**
- The vendor pass dropped file modes: every script this recipe invokes by path was committed
  `100644` while upstream pins them `100755`, so `./bin/start.sh`, `site/gate-gid-slot.sh`,
  `bin/spark` and `scripts/memguard*.sh` all failed with `Permission denied` on the nodes.
  Restored in three commits (`4f9d77f`, `2edb188`, `2bb68d0`) — only modes changed, blob SHAs match
  upstream. A re-vendor must preserve modes; `VENDORED-AT.md` now says so.
- `{checkout}/cache` must pre-exist: the tooling mounts it rw and refuses an absent source
  (`rw mount source is unavailable`), and nothing in the tree creates it. Created on all four nodes.
- A shape cannot carry `unset` — `scripts/recipe.py:58` (`SHAPE_KEYS`) excludes it and `:166`
  rejects it ("unset belong to every shape, not one"). The genuinely-unset arm is measured by
  deleting the key from `tp4-ring`.
- The D11 channel lines are not observable on this lane as configured: the shape sets no
  `NCCL_DEBUG`, so the vendored NCCL prints no INFO lines at all (`grep -c 'NCCL INFO'` = 0 on head
  and a worker). G5's zero-WARN half passes; confirming the channel/split lines needs a probe run
  with `NCCL_DEBUG=INFO`.
- Cold boot took 1534 s (JIT/autotuning); warm restarts took ~146 s. Bench low-water MemAvailable
  was 23.8–25.6 GiB per node — well above the 3 GiB steady guard; D5's 18–21 GiB expectation is the
  bench-time band, and the long-prefill probes measured 96–98 GiB because they ran right after boot.
- `single-stream` flags foreign requests (1–2 per run) even with nothing else running; treat its
  numbers as indicative and use the decode matrix for comparisons.

**files:** `site/bench/2026-11-22-site-shawndo-tp4-4k/{README.md,matrix.json,single-stream-c1.json}`,
this entry, `upstream/VENDORED-AT.md` (mode note), `upstream/config/cluster.json` (D7 arms; final
state = shipped `=2`).

---

## 2026-11-28 — clean baseline under the capped host, then the WFE gate and the A/B (lane left active)

**what:** three things, in the order `.research/CONTINUATION-rebaseline-and-engine-ab.md` required them. (1) a trustworthy baseline after
the host cap, with nothing else on the cluster; (2) the gate nobody had run — does a **GPU** store wake
a core parked in `WFET` on this hardware; (3) the `SPARKNET_ROCE_WFE` A/B on the real workload, same
binary in both arms, single variable.

Preconditions as measured: all four nodes up 24 d 23:06 identically, load 0.30–0.54 and settled;
`cpu-clocks.service` active on all four, `scaling_max_freq=3000000`, `auto_select=0`, governor
`performance`, live `cpuinfo_avg_freq` 2.71–2.96 GHz (the cap is biting); GPU lock `-lgc 250,2000`
observed as 1969–1989 MHz. Decision recorded here: **keep 2000 and re-baseline** — the A/B needs
internal consistency, not comparability with the pre-cap `2026-11-22` receipt, which becomes
reference-only.

Baseline (`bin/spark bench --full`, ≥30 min warm, engine at rest afterwards): prose c1 76.0 ±3.8,
c2 129.3 ±3.5, c4 236.6 ±3.4, c8 372.5 ±4.4, c16 559.0 ±3.2 tok/s; code c1 97.8 ±0.7 … c16 726.9 ±0.6;
prefill 131072 → 7708.5 ±0.4 tok/s; prefix replay cold 4.214 s / warm 0.268 s, hit 0.99; quality 5/5;
admission pass, peak KV 5 %; thermal slowdown 0.0 ms on all four.

Per-node profile at rest, right after the bench (container cores over 30 s, thread shares over 20 s):

| node | container cores | `sparknet-proxy` | `VLLM::Worker` | `Worker_TP` | `engram-reader` | hottest zone | GPU temp |
|---|---:|---:|---:|---:|---:|---:|---:|
| spark-0f0b | 0.10 | 7.0 % | — | — | — | 58.4 °C | 55 °C |
| spark-6d14 | 0.91 | 98.9 % | 10.7 % | 8.5 % | 2.1 % | 63.7 °C | 57 °C |
| spark-6d90 | 1.19 | 93.2 % | 14.7 % | 7.0 % | 2.8 % | 65.2 °C | 59 °C |
| spark-6d24 | 1.16 | 45.6 % | 18.2 % | 2.8 % | 2.6 % | 57.8 °C | 54 °C |

**measured before/after — the gate (the decision that mattered).** Head node, waiter pinned to core 12,
lane down, `HWCAP2_WFXT=1`, CNTFRQ 1 GHz, GB10 `sm_121`:

| arm | p50 | p99 | p99.9 |
|---|---:|---:|---:|
| `spin` (ldr) — reference | 451.39 µs | 452.08 | 461.66 |
| `ldxr + wfet` (armed monitor, GPU writer) | **451.07 µs** | 452.21 | 464.02 |
| `ldr + wfet` (no monitor) — negative control | 519.73 µs | 573.95 | 583.01 |

Short window (`n=500 gpu_delay=40000`): spin 93.38 / armed **93.18** / no-monitor 126.51 µs p50. The
timed window includes the GPU-side delay, so `spin` is the floor; the armed arm matches it to 0.3 µs at
both sizes while the control sits +68 µs / +33 µs above it (event-stream tick granularity). **The GPU
store does wake a core parked in WFET on this hardware** — the mechanism the patch depends on is real,
and the negative control is what makes that reading non-ambiguous. Caveat: measured on core 12, which
is not in the capped P-core set (`scaling_max_freq` 2808000 vs 3000000); deployment pins to the big
cluster via `SPARKNET_ROCE_PROXY_CPU=big`. The A/B's per-rank `roce_stat(7)=1` covers that gap (the
patch refuses rather than executing WFET blind).

**measured before/after — the A/B.** Same patched binary in both arms (`roce_proxy-2a48d932b0b028d2.so`,
73,696 B against the image's 73,664 B at `7bd114c95a35b6a0`), so the only difference is the environment
key. Engagement on all four ranks reported as `roce_stat(7)=1` with `=1`, `0` with the key absent,
layout bytes identical, no WFXT refusal — **prose only, not in the receipts** (they carry no `wfe` or
`roce_stat` field; the `.so` digest differing from the image's is the machine-checkable trace).
Identical load in both arms — `bin/spark bench --suites quality,decode --seed 7 --min-samples 3
--max-samples 3 --cool-below 0`, ≥30 min warm, nothing else on the cluster. Quality 5/5 both arms,
0 failed requests.

| node | board max, WFE=1 | board max, control | Δ | GPU max | thermal slowdown |
|---|---:|---:|---:|---:|---:|
| spark-0f0b | 59.6 °C | 64.7 °C | −5.1 | 56.0 / 57.0 | 0.0 ms both |
| spark-6d14 | 57.4 | 61.6 | −4.2 | 55.0 / 56.0 | 0.0 |
| spark-6d90 | 58.4 | 62.9 | −4.5 | 55.0 / 56.0 | 0.0 |
| spark-6d24 | 58.0 | 63.3 | −5.3 | 54.0 / 55.0 | 0.0 |

**Correction 2026-11-29 (verification pass over the same receipts).** This entry first read the A/B as
"cooler but ttft worse, does not pass". Two of those three readings do not survive the check:

1. **The thermal delta is not attributable to the patch, and the claim is withdrawn.** The control arm
   is one unpatched boot; the *baseline* run is another unpatched boot of the same build, and it ran
   **hotter than both arms** — max system 75.6 / 70.7 / 72.5 / 71.7 °C. Two unpatched runs therefore
   span 64.7 → 75.6 °C on the head, i.e. the unpatched-to-unpatched spread (10.9 °C) is larger than the
   claimed effect (4–5 °C). The honest statement is "the WFE arm ran cooler than the control arm in this
   pair", not "the patch cools the engine by 4–5 °C". A paired comparison would need alternating arms.
2. **The ttft difference is a whole-round excursion, not a per-request tail.** Per-request `ttft_s`
   grouped by sample round, WFE=1 arm: prose-c16 round 1 = all 16 requests 0.72–0.79 s while rounds 0
   and 2 sit at 0.60; code-c8 round 2 = all 8 requests >0.55 s while rounds 0–1 sit at 0.48; prose-c4
   round 2 = 2 of 4 at 0.47. The slow requests are never scattered — they are an entire round. A park
   that adds per-request latency cannot slow 16 of 16 concurrent streams together and leave the
   neighbouring round untouched.
   **The baseline does the same thing with no patch**: its prose-c16 rounds 32 and 36 show 15 of 16
   requests at 0.67 s against 0.60 in the other 38 rounds. So this excursion mode is a property of the
   testbed at n=3 rounds, not of `SPARKNET_ROCE_WFE`. The means quoted earlier (prose-c16 0.656 vs
   0.594) are that one round averaged in; the *medians* are 0.601 vs 0.599.
3. **The A/B could not have resolved the effect it was asked about.** `--min-samples 3 --max-samples 3`
   produced CIs of ±85 % (prose-c2 tps) and ±51 % (code-c8) in the WFE arm against ±2.6 % and ±0.19 %
   in control. A ±85 % point cannot be compared with a ±2.5 % point.

What the A/B therefore supports: **the patch runs, engages, produces correct output, and is not
evidently slower on medians**. It does **not** support a thermal benefit claim, and it does not
show a latency regression. The entry's original verdict is retracted in both directions.

Still unmeasured, and the reason the item stays open: whether a shorter park slice (~100 µs) or a
wall-clock drain deadline (instead of draining every 64 outer iterations) removes the ~64 ms idle
CQ-drain delta documented in `.research/wfe-proxy/README.md`. That is the next round's job, with
`--min-samples ≥ 6` and round-aware analysis.

**Watts were not measured.** No host power rail exists on these units (no `powercap`, no PDC, `hwmon`
exposes temperature only); `nvidia-smi` power is the GPU alone — 19.4–23.2 W in these runs, a fraction of
the SoC. Thermals and core shares are the admissible physical signals here.

**gotchas:**
- `/proc` CPU accounting cannot see a WFET park: spin, armed and unarmed all account 100 % because a
  parked thread is still on-CPU to the scheduler (the earlier probe showed nanosleep at 2 %). So §5's
  "sparknet-proxy core share should drop" is not an admissible criterion — the arm readings (100 % on all
  four with the park engaged) are consistent with the mechanism, not evidence against it. Thermals are the
  metric.
- The deploy recipe in the handoff cannot work as written: `_proxy.py:21` hashes **the source file it
  reads at runtime** (`Path(__file__).with_name("_roce_proxy.c")`, image layer), so a pre-built patched
  `.so` under its own hash is never looked up; `bin/start.sh` always passes `--replace`, which recreates
  the container from the image and erases the `docker cp`; and the env switch itself needs a recreation.
  The patch therefore has to be applied inside a container that survives — `docker restart` preserves both
  the writable layer and the env — which is what this session did, in worker-first order 3,2,1,0 with all
  four restarted simultaneously so the ranks re-form together.
- `cluster sync --apply` detaches every node's checkout at the deployment commit, and `bin/start.sh`
  refuses a detached head (exit 4). Reattach to `adopt-ds41f-inrepo` before starting.
- The harness hard-codes rank 0's GID subnet (`10.10.1.0/24`); ring slots have their own `/24`
  (`10.10.3.0`, `10.10.4.0`), so ranks 2 and 3 need the override — added as `WFE_HARNESS_GIDNET` in
  `.research/wfe-proxy/harness.c`.
- The head-node spread (2.28/2.26/2.22/1.80 cores) does not reproduce at true rest, and the head is no
  longer the hottest node — both are consistent with earlier contamination (previous sessions were served
  by this lane, so their "at rest" numbers were measured under traffic). Items 9 and 10 stay open as
  observations, not as facts.

**files:** `site/bench/2026-11-28-capped-host-baseline/baseline.json`,
`site/bench/2026-11-28-wfe-ab/{arm1-SPARKNET_ROCE_WFE-1.json,arm2-control-unset.json}`, this entry;
branch `adopt-ds41f-inrepo` commits `4ed7763` (the A/B env key) and `2aa1d95` (its removal — the final
committed environment block is the original one), `d6394b8`/`d076aee` (entry + receipts), and the
2026-11-29 correction in this entry; `.research/wfe-proxy/{README.md,harness.c}` updated, untracked.
Containers restored from the image by `bin/stop.sh` + `bin/start.sh`; `/tmp/wfe-arm` staging and the
probe binary removed from every node.

---

## Template for the next entry

```markdown
## YYYY-MM-DD — <what changed>
**what:** …
**measured before/after:** … (numbers, and how they were measured)
**gotchas:** …
**files:** …
```