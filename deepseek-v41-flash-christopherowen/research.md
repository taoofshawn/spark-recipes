# research.md — `deepseek-v41-flash-christopherowen`

Provenance, decisions, measurements and watch items for the DeepSeek-V4.1-Flash lane — the
repo's only active lane since the 2026-12-06 reorg. `README.md` is the ops doc (and carries the
live divergence table); this file is the audit trail, and it is `dev`-only.

---

## 2026-11-22 — adoption, Phase 1 (vendored recipe, no bring-up)

**Status at the end of Phase 1: recipe present and statically validated. Nothing built,
nothing deployed, no lane touched.** (Phase 2 has since run — see the entry below, which is
the current state: built, distributed, booted, gated, benched, and the lane is **active**.)
Phase 2 (build → distribute → boot → gates → bench) was written as a separate
handoff for an off-spark model, because it needs the sparks stopped:
**`dev-tools/handoffs/HANDOFF-ds41f-inrepo-phase2-20261122.md`**, executed off branch
`adopt-ds41f-inrepo`.

### Provenance

| | |
|---|---|
| upstream | `github.com/christopherowen/spark-ds41f` (Apache-2.0) |
| release | **`spark-ds41f-1120`** (annotated tag, 2026-11-20) → commit `d3d40d941f2752fea95aa770eb10d41b5ad5aa1a` |
| forum thread | [NVIDIA DGX Spark, "New Deepseek 4.1 flash recipe"](https://forums.developer.nvidia.com/t/384438) (`t384438`, 204 posts, last activity 2026-11-22) |
| layout | **in-repo**, vendored under `upstream/` — not a fork. Rationale and the four obstacles that forced it: `dev-tools/handoffs/HANDOFF-ds41f-inrepo-20261122.md` |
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
`dev-tools/handoffs/HANDOFF-ds41f-inrepo-20261122.md` §6.1. **Do not run `sudo nmcli radio wifi off`** —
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

Written as `dev-tools/handoffs/HANDOFF-ds41f-inrepo-phase2-20261122.md` — execute it off the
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

**what:** three things, in the order the rebaseline plan required them. (1) a trustworthy baseline after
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
CQ-drain delta documented in `dev-tools/wfe/README.md`. That is the next round's job, with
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
  the writable layer and the env — which is what this session did, in worker-first order (workers 1–3, then
  rank 0; the earlier "3,2,1,0" phrasing was wrong — upstream launches ascending, in parallel) with all
  four restarted simultaneously so the ranks re-form together.
- `cluster sync --apply` detaches every node's checkout at the deployment commit, and `bin/start.sh`
  refuses a detached head (exit 4). Reattach to `adopt-ds41f-inrepo` before starting.
- The harness hard-codes rank 0's GID subnet (`10.10.1.0/24`); ring slots have their own `/24`
  (`10.10.3.0`, `10.10.4.0`), so ranks 2 and 3 need the override — added as `WFE_HARNESS_GIDNET` in
  `dev-tools/wfe/harness.c`.
- The head-node spread (2.28/2.26/2.22/1.80 cores) does not reproduce at true rest, and the head is no
  longer the hottest node — both are consistent with earlier contamination (previous sessions were served
  by this lane, so their "at rest" numbers were measured under traffic). Items 9 and 10 stay open as
  observations, not as facts.

**files:** `site/bench/2026-11-28-capped-host-baseline/baseline.json`,
`site/bench/2026-11-28-wfe-ab/{arm1-SPARKNET_ROCE_WFE-1.json,arm2-control-unset.json}`, this entry;
branch `adopt-ds41f-inrepo` commits `4ed7763` (the A/B env key) and `2aa1d95` (its removal — the final
committed environment block is the original one), `d6394b8`/`d076aee` (entry + receipts), and the
2026-11-29 correction in this entry; `dev-tools/wfe/{README.md,harness.c}` updated (tracked since 2026-12-07).
Containers restored from the image by `bin/stop.sh` + `bin/start.sh`; `/tmp/wfe-arm` staging and the
probe binary removed from every node.

---

## 2026-11-29 — round 2: configurable park slice and a wall-clock CQ drain deadline, six alternating arms (no acceptance)

**what:** the two round-2 changes to the `SPARKNET_ROCE_WFE` proxy patch, both in the patched source
(`dev-tools/wfe/mkpatch.py` regenerates the patched proxy source — that generated file is not tracked — 202-line patch):

- **3a** — park slice from env: `SPARKNET_ROCE_WFE_SLICE_US`, default **100 µs** (the round-1 fixed
  `ROCE_WFE_SLICE_NS = 1000000` was a hard-coded 1 ms). At the original `idle % 64` cadence that turns the
  ~64 ms idle drain latency into ~6.4 ms while still exiting the park on a GPU store within ~0.5 µs.
- **3b** — drain on a wall-clock deadline: `SPARKNET_ROCE_WFE_DRAIN_US`, default **0** = the original
  `idle % 64` rule, so 3b is an arm rather than a re-tune; when engaged, `next_drain = roce_cntvct() +
  c->wfe_drain` and `idle` only drives the long-idle `nanosleep`. Design intent: fault-detection latency
  stops depending on how the park slices.
- Knobs are read **only when the park is engaged**, so with `SPARKNET_ROCE_WFE` off the idle branch is
  byte-for-byte the original code. `parse_us_env()` refuses non-integer, out-of-range (>1000000) and
  zero-for-slice values through the proxy error string naming the variable. `roce_stat(8)`/`roce_stat(9)`
  report the resolved µs, only when engaged.
- Build: head-node gcc 13.3 with the lane's runtime flags plus `-Wall -Wextra` → clean, exit 0, 73,800 B
  (image build 73,664 B); the original source builds clean under the same flags; 15 exported symbols
  identical by name. The image was not rebuilt.

**arms** — one commit per arm config in `upstream/config/cluster.json` `.environment` (inherited by
`tp4-ring-4k`), nodes pulled to the pushed commit, bench on the head with `--seed 7 --min-samples 6
--max-samples 8 --cool-below 0`, ≥30 min warm measured from engine start. Alternating order because any
thermal reading requires alternating arms:

| arm | config | rounds | excursion rounds (point rule / run rule) | rate | run median ttft |
|---|---|---:|---:|---:|---:|
| 1 control | switch off, image source | 78 | 5 / 2 | 6.4 % | 0.5655 |
| 2 3a | `=1`, SLICE_US=100, no deadline | 72 | 2 / 6 | 2.8 % | 0.5771 |
| 3 control | off | 76 | 4 / 7 | 5.3 % | 0.5656 |
| 4 3b | `=1`, SLICE_US=1000, DRAIN_US=2000 | 74 | 2 / 3 | 2.7 % | 0.5887 |
| 5 control | off | 76 | 5 / 8 | 6.6 % | 0.5890 |
| 6 3a+3b | `=1`, SLICE_US=100, DRAIN_US=2000 | 74 | 3 / 3 | 4.1 % | 0.5928 |

Quality 5/5 and 0 failed requests on every arm; thermal slowdown 0.0 ms on every arm, every node.

**acceptance table** (the four criteria as written):

| criterion | result |
|---|---|
| park engages | `roce_stat(7)=1` on all four ranks for arms 2, 4, 6, with the resolved knobs read in read-only mode matching the committed config (`100/0`, `1000/2000`, `100/2000`) |
| correctness | quality 5/5, 0 failed requests, all six arms |
| no excursion growth | no patch arm exceeds the control rates — but the controls disagree with each other by 5.3–6.6 %, and the per-arm gap is one or two rounds at n≈74, so this holds only as "not exceeded", **not** as an improvement |
| no median regression | every per-point round median sits inside that point's own control-to-control spread (spreads 0.4–1.4 %; arm deltas −1.3 … +1.2 %) |

WFET wake was proven by the round-1 gate; it was not re-run because the kernel/driver pin is unchanged and
no park arm showed a missing wake (no stalls, zero failed requests). **Nothing here is accepted for
shipping**: the latency side is inside noise, so the only signal is thermal, and that cannot be converted
into the patch's actual promise without an external meter. The patch is therefore **not** recorded as site
patch #5; it stays unshipped pending explicit acceptance.

**thermals** (board max °C per node, alternating arms). Control-to-control spread: 1.1 °C mean between arms
1 and 3, 0.5 °C mean between arms 3 and 5. Against the mean of their flanking controls: arm 2 −4.1…−5.3
(mean −4.7), arm 4 −2.5…−3.8 (mean −3.3), arm 6 −3.3…−4.9 (mean −4.2). Every patch arm is below every
control, which is directional evidence of a park-related thermal effect — but it is one run per arm, the
arms ran sequentially through the day so ambient drift is not controlled, and **watts were not measured**:
these hosts have no power rail (no `powercap`, no PDC, `hwmon` exposes temperature only), so the receipts'
`power max` (19.97–22.4 W) is the GPU rail alone, a fraction of the SoC.

**engagement/verification method**: per arm, inside each container — `printenv` for the keys, `sha256sum` of
the runtime source (first 16 = the cache name `_proxy.py` keys by), the listing of `/opt/sparknet/roce`
(the engine builds its own `.so` there at first collective use), then the harness in **read-only mode** on
that rank's device.

**gotchas:**
- A `roce_stat` read taken after `main()` reflects the harness's own environment, because the cases
  setenv/unsetenv as they run — arm 2's first reading matched its config only by coincidence (its values are
  the defaults) and arm 4's first reading was wrong (`100/0` instead of `1000/2000`). Read-only mode
  (`WFE_HARNESS_READ_ONLY=1`) mutates nothing and reports what the process inherited; it must run **after**
  `dlopen`/`dlsym` (it segfaults before, `p_stat` is NULL). Stale harness binaries in the worker containers
  also produced full-case output until each container was rebuilt.
- `/opt/sparknet/roce` is **not** a bind mount on this lane — the container's only mount is
  `{checkout}/cache` → `/cache`. So `bin/stop.sh` + `bin/start.sh` drops a patched build by itself; the
  restore check is the source hash plus the cache listing, not a host-side delete. (The round-2 plan said it
  was a bind mount; that was wrong for this recipe.)
- `pgrep -a -x python3` for the pre-bench guard must match `bin/spark`: matching the pattern's own shell line
  or the engine's `multiprocessing.resource_tracker` produced two false refusals.

**files:** `site/bench/2026-11-29-round2-arms/{arm1-control,arm2-3a,arm3-control,arm4-3b,arm5-control,arm6-3a3b}.json`,
this entry; branch `adopt-ds41f-inrepo` commits `dc22a4e` (arm 2), `d0aac67` (arm 3 control), `4ebf3bd`
(arm 4), `deb9cd4` (arm 5 control), `72d6fdc` (arm 6), `fb80e9f` (restore: keys removed) — range
`55ed0e8..c083933` (base tip before the arms was `55ed0e8`); `dev-tools/wfe/{README.md,harness.c,mkpatch.py}` updated (tracked since 2026-12-07).
Restored: environment block back to its pre-arm state, containers recreated from the image, every container's
source hash `7bd114c95a35b6a0` with only `roce_proxy-7bd114c95a35b6a0.so` in the cache, no harness artifacts
in any container `/tmp`, `/tmp/wfe-arm` staging deleted on all four nodes. The head checkout still carries
two untracked NVFP4-lane bench files (`glm-v53-flash-nvfp4-tp4-switchless/upstream/bench/bringup-20261015-*`);
`doctor --live` still prints the kernel-drift WARNs (workers `7.0.0-1019-nvidia-64k`, head
`6.17.0-1032-nvidia`) — pre-existing, untouched here.

---

## 2026-11-29 — S1 shipped: image rebuilt with the WFE park, distributed, booted, gated (lane left active)

**what:** the deployment pass for site patch S1 — rebuild the image so it carries the patch,
distribute, boot, and prove the park engages plus the saving is present on a fresh boot. No new
measurement campaign: the six-arm A/B and the 2026-11-30 plug correlation are accepted, so this entry
records a single confirmation window, not an argument.

Preconditions as measured (node clocks, UTC): branch `adopt-ds41f-inrepo` clean at `1db6ac4` == origin.
**All four node checkouts were stale at `14450fb`** — pulled to `1db6ac4`; that is the precondition this
ship actually hinged on, because a stale node builds the pre-patch sparknet tree and the label check only
fails after ~17 minutes. `cpu-clocks.service` active on all four (`cpu5 auto_select=0`,
`scaling_max_freq=3000000`, governor `performance` on 5–9,15–19); `nvidia-gpu-clocks.service` active and
enabled on all four with `-lgc 250,2000`, observed SM clocks 1969–1989 MHz. Known-good fallback state
before the stop: image `sha256:bdd9f6dffc6d…`, `/v1/models` 200, no `SPARKNET_ROCE_WFE*` keys in the
running container env. Head MemAvailable 24.13 GiB while serving → **116.0 GiB after `bin/stop.sh`**
(logs captured to `logs/20261129-133125-spark-*-spark-ds41f.log`, 4931/135/135/135 lines, containers
removed).

**build.** `build prepare` printed all five trees equal to the lock: vllm `8fc99ca7546c`, nccl
`6af10aa730a6`, tilelang `741806c73571`, tile_kernels `cb2fa41c8af2`, **sparknet
`326f1bb5200a7f52baf18c14d88da2409a29e3d3`** with patch head `f56c7c451507e8ee53ce8521bf67460c47d1cb4d`
(from the toolchain, not hand-computed). **sparknet proxy ABI 10** — printed both by the build check and
by the GPU smoke, so the wire contract is unchanged. New image: **`sha256:5c6222b680faea9d021bf137cf15ac112685ae668b40559e1e01048cb0f98156`**
(`spark-ds41f:1120`, `org.opencontainers.image.revision = 1db6ac4`). Wall 61 s — build-cache hit, not a
shortened compile; lowest MemAvailable during the guarded build 114.7 GiB. CUDA/TileLang/GPU import
smokes all passed.

**distribute.** Identical image ID on all four nodes (`5c6222b680fa`), checkouts still attached at
`1db6ac4`. First pass was cut by my own 900 s job deadline after head + `spark-6d14`; the rerun loaded
`spark-6d90` and `spark-6d24` (wall 1540 s).

**boot.** `./bin/start.sh` at `2026-11-29T19:18:39Z`: guard clear, launch order 3→2→1→0, startup guards
then steady guards on all four. API ready at **+156.1 s** — a warm restart, not the ~1534 s cold boot,
because the JIT caches are host bind-mounts (`/cache/spark-ds41f/jit/*`) and survived the image swap.
First load window started `19:52:09Z`, i.e. more than 30 minutes after readiness.

**gates.** G1 one entry `deepseek-v41-flash` @ `max_model_len 1048576`. G2 `"The capital of France is
Paris."` verbatim. G3 forced tool call with thinking on → `get_weather`, arguments `{"city": "Paris"}`
valid JSON, `finish_reason stop`; thinking confirmed separately (`reasoning` content + 11 reasoning
tokens) — the grammar-bitmask assert that killed the engine in 2026-10 is not back. G4 emoji+CJK probe
returned character for character (exact string match). G5 **0 `NCCL WARN`** on all four containers.
G7 mean acceptance length over the ten decode points: **1.3064** (quality+decode window), 1.5114 in the
decode-only window; **0 failed requests** in both. G8 a 993,108-token prompt accepted and answered —
needle line returned verbatim, MemAvailable 24.80 → 24.20 GiB on the head. G9 the NVFP4 lane's
`start.sh --dry-run` refused with exit 1 naming `spark-ds41f` on all four nodes. Fabric gates re-run
while the lane was down: `site/gate-gid-slot.sh` PASS 16/16, `preflight.sh` ALL CHECKS PASS, contract
digest `ebb9733317a4…`.

**S1-a — park engaged, all four ranks.** Runtime source hash in every container is now
`roce_proxy-da969d7f89669a87.so` (73,792 B) — the patched tree, not the pre-patch `7bd114c95a35b6a0`.
Read-only harness (`WFE_HARNESS_READ_ONLY=1`, run after `dlopen`) against each rank's routed PF:

| rank | node | device / GID net | stat(7) | stat(8) | stat(9) |
|---|---|---|---|---|---|
| 0 | spark-0f0b | `rocep1s0f0` / 10.10.1.0 | **1** | 1000 | 2000 |
| 1 | spark-6d14 | `rocep1s0f0` / 10.10.1.0 | **1** | 1000 | 2000 |
| 2 | spark-6d90 | `rocep1s0f1` / 10.10.2.0 | **1** | 1000 | 2000 |
| 3 | spark-6d24 | `rocep1s0f0` / 10.10.3.0 | **1** | 1000 | 2000 |

`printenv` carries `SPARKNET_ROCE_WFE=1`, `SLICE_US=1000`, `DRAIN_US=2000` in all four containers.

**S1-b — power, and the honest reading.** Plugs (`kasa_power_watts`, samples > 80 W, same method as the
accepted correlation):

| window | per-node mean (W) | four-node sum |
|---|---|---|
| quality+decode `19:52:09→19:59:46Z` | 92.32 / 90.57 / 93.01 / 92.31 | **368.21 W** |
| decode-only `20:01:02→20:08:50Z` | 92.17 / 92.91 / 95.10 / 91.20 | **371.38 W** |

Both are **below the accepted control band** (379.45–383.50 W) by 11.2 and 8.1 W respectively, so the
saving is present on a fresh boot — but neither lands at the accepted point reading of 361.92 W: they sit
+6.3 and +9.5 W above it, which is larger than the recorded control-to-control spread (4.05 W). So the
defensible statement is "the park engages and the draw is below the control band", not "−19.6 W measured
again". The non-additivity suspicion in the handoff does not apply here: S1-a confirms this boot is
exactly arm 4 (1000/2000). No off-arm was run — that would re-argue an accepted result; if the gap needs
resolving, `SPARKNET_ROCE_WFE=0` + pull + stop + start isolates park-vs-build for free. Thermals during
the two windows: board max 62.5 / 59.7 / 61.3 / 60.4 °C and 64.7 / 61.7 / 62.8 / 61.7 °C, thermal slowdown
0.0 ms on all four; GPU-rail power max 19.76–22.43 W (the GPU alone, not the plug).

**gotchas**
- `--apply` requires the profile named: `bin/spark --cluster-config config/cluster.json build image --apply`
  refuses otherwise ("name the profile").
- `build prepare --only sparknet` is a partial preparation; `build image` then refuses with
  "not prepared; run bin/spark build prepare" — the full prepare is required (it re-verifies the wheel and
  cuda-toolkit debs against the lock, 23 downloaded here).
- The tooling will not overwrite an existing tag ("pass --tag with a new tag rather than overwrite it"),
  so the pre-patch image had to be removed on the head. That is consistent with §6 of the handoff: the
  fallback for this ship is the committed source, not a saved image. Workers kept their own copy of
  `bdd9f6dffc6d` until distribute replaced the tag there.
- A warm restart (156 s) is not the same thing as the documented cold boot (1534 s); the 30-minute rule was
  still applied from readiness, so nothing here is a cold reading.
- Plug windows must be compared with the same composition — the accepted numbers are whole-run windows
  including the quality phase, so these readings are comparable in kind but not tight to ±2 W.

**files:** `site/bench/2026-11-29-s1-ship-check/{quality-decode-window.json,decode-only-window.json}`,
this entry; branch `adopt-ds41f-inrepo`, range `1db6ac4..<this commit>`. Cleaned: harness copies removed
from every container, `/tmp/wfe-s1` staging removed on all four nodes, `/tmp/s1-ship-check` and
`/tmp/s1-decode-window` removed from the head. Lane left serving.

---

## 2026-12-02 — re-vendor to `spark-ds41f-1126` (research + branch only; nothing built, nothing booted)

**what:** moved the pin from `spark-ds41f-1120` (`d3d40d94`) to **`spark-ds41f-1126`**
(`890f8654`, annotated tag `spark-ds41f-1126`) and re-applied the site layer. The vendored tree
is rebuilt from the 1126 release lock (closure-only, 1,481 files), not patched in place. **No
image was built, no container touched, the lane keeps serving `spark-ds41f:1120`.** Verdict:
adopt 1126; the deferred items are listed under "not adopted".

*Upstream delta, 1120 → 1126:* 137 commits / 79 PRs, five promoted-vs-candidate cycles (1122
was promoted then reverted; candidates 63–74). Effective changes that reach this lane:

| area | 1120 | 1126 |
|---|---|---|
| vLLM series | 702 patches (candidate-62), tree `8fc99ca7546c` | **742** patches (candidate-74), tree `f3783b0ec618` |
| sparknet | v0.5.0 `1fd6a1f` + **3** local patches | **v0.6.0** `b01f350` + **0** local patches |
| serve args | — | `--enable-per-request-metrics`, `--limit-mm-per-prompt {"image":67}`, `--renderer-num-workers 8` |
| shared env | `PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True,…`, `SPARK_DS41F_DSPARK_DEAD_ROWS_TAU` | `expandable_segments` **dropped**; `DEAD_ROWS_TAU` moved into `tp4-ring`'s shape env |
| host.home | `/home/swank` + ssh_user rewrite | **`$HOME`** (resolved per node; a controller elsewhere expands it from the map's `ssh_user`) |
| site layer | none | **`config/site.json` is a first-class site file**, incl. `set{}` for deployment/sockets |
| GLP | one gated vector | GLP-27 at alpha 2.0 + per-model sampling defaults; a *missing* file is a warning, not a refusal |
| shapes | tp1…tp8-switched, tp3-triangle(-4k), tp2-direct | + **pp2-tp2-ring** (4 nodes, same cables), pp2-tp{2,3,4}-switched (unqualified) |

The three sparknet patches we carried (0001 proxy pinning, 0002 multi-stage collectives, 0003
PDL chaining) are all **in v0.6.0 upstream**, identically — so `series` now lists only our S1.
`_roce_proxy.c` still reports wire **ABI 10**, so the wire contract is unchanged.

**Candidates evaluated (not adopted):**

- **`PYTORCH_CUDA_ALLOC_CONF` without `expandable_segments`** (what 1126 ships). Rejected for
  *our shape only*: 1126 removed it because `tp4-ring` is a 64 KiB-page kernel where vLLM 0832
  preallocates one contiguous pool and skips when the allocator is expandable. Our `tp4-ring-4k`
  is **4096-byte pages**, and 0832's test `test_preallocate_skips_on_4k_kernel` returns 0 there
  by page size; the 4 KiB counterpart is **PR #1348, still open** (unmerged as of 2026-12-02).
  Dropping `expandable_segments` on a 4 KiB shape would remove the allocator without the
  replacement. `tp4-ring-4k` keeps it; `tp4-ring` stays exactly as 1126 ships it (unset) —
  the key lives on the **child shape**, because `tp4-ring-4k` extends `tp4-ring` and a value
  set on the base would leak into the qualified 64 KiB shape.
- **`pp2-tp2-ring`** (24 GiB KV/rank, 32 seats, bit-identical temps to tp2-direct). Not adopted:
  same 1M context as our shape but its decode is slower than `tp4-ring` upstream reports, it
  needs the full 4-cable ring with PP pairs on opposite sides, and it would need its own
  qualification here. Interesting for anyone short of KV, not for this lane.
- **GLP steering block.** Not adopted (unchanged position: one served name). 1126 makes a
  missing vector a warning, so inheriting the block would silently add a second name on nodes
  without the file; we remove the block, which is the documented "site does not serve the
  steered name" form.
- **fan control / lldpd.** Not installed here; 1126 turns both into warnings, so nothing to do.
  `host.fan_control=false` stays.
- **post-1126 `main`** (`18fd762c`): site settings without a commit, first-start progress, model
  and kernel snapshot checks, LLDP cabling check, fan-control 0.1.5, one GLP warning line. All
  host tooling, **same image and serve args** — nothing to rebuild, and nothing that changes the
  pin. Re-check at the next tag.
- **`spark-ds41f-1122`**: promoted, then reverted upstream (`75fb3e72`). Ignored.

**What the branch actually changed:** the six upstream files that differ from the pin
(`config/cluster.json`, `upstreams.lock.json`, `manifests/sources/2026-11-26-…-source.json`,
`spark_ds41f/{config,cluster}.py`, `experiments/…/sparknet/series`) and six added files
(`config/nodes-ring4.json`, `config/site.json`, the S1 patch, `VENDORED-AT.md`, plus
`bin/*`/`site/*` which are recipe-owned). Everything else is byte-identical to `890f8654`.

**Situations worth recording**

- The S1 patch needed **no rebase**: it applies byte-exact to sparknet v0.6.0's tree, because
  the idle branch it replaces is untouched by the three upstreamed commits. It is still the
  *same file bytes* as 1120's.
- S1's `patch_head`/`expected_tree`/`patchset_sha256` had to be recomputed for the new base
  (`fbcea6997275` / `402482c637fd` / `0bca46cc64…`, `patch_count 1`) and written into **both**
  `upstreams.lock.json` and the 1126 source manifest. A mismatch between those two is what
  `doctor` reports as *"sparknet: patch-set fingerprint differs from source manifest"* — the
  one failure that looks like a vendor error but is a two-file edit.
- `config/cluster.json` must **not** set `upstreams_config` to the 1126 release lock: the
  release lock is the qualified-identity record and has no site re-pin. Leaving the key out
  (as at 1120) makes the root lock authoritative.
- `SPARK_DS41F_DSPARK_DEAD_ROWS_TAU` now lives in `tp4-ring`'s shape env; repeating it in the
  shared env makes `doctor` fail with *"repeats shared environment"*. `tp4-ring-4k` inherits it.
- **Inheritance direction matters for anything we re-add.** `tp4-ring-4k` `extends` `tp4-ring`,
  so a site value written on the base applies to the 64 KiB qualified shape too — which is how
  the allocator setting first landed in the wrong place (caught by resolving both shapes).
  Site-only values belong on `tp4-ring-4k`; nothing site-specific goes on `tp4-ring` except
  what this site genuinely shares (node map, sockets).

**gotcha that nearly shipped a broken image — identifiers must be derived on a Linux node.**
`git am` normalizes line endings by default, so deriving `patch_head`/`expected_tree` on the
Windows workstation gave `6d4c28be4f12` / `d9c78fee99ec` — plausible, self-consistent, and
**wrong**. Upstream's own toolchain (fixed committer identity, `git am` on Linux) produced
`fbcea6997275` / `402482c637fd`, and `bin/spark build prepare --lock` refused the tree until
both the lock and the manifest carried the Linux-derived values. VENDORED-AT already says "do
not hand-write those two"; the sharper rule is **derive them only with upstream's own
`build prepare --lock` on a node**, then copy the result back.

**verified (static only):** on `spark-0f0b`, against a throwaway git repo holding just this
tree — `bin/spark doctor` → `configuration OK`; the `cluster start` plan (no `--apply`)
resolves 4 nodes / TP4 / 1,048,576 ctx / KV 10.5 GiB / image `spark-ds41f:1126`; `render`
gives `NCCL_IB_HCA==rocep1s0f0,rocep1s0f1`, `NCCL_SOCKET_IFNAME=wlP9s9`, subnet-aware GIDs and
no `NCCL_IB_GID_INDEX`; `profile_committed("HEAD", …)` true for `config/cluster.json` and
`config/site.json` (O3 works); resolved shape `tp4-ring-4k`, 16 seqs, KV 11274289152,
`expandable_segments:True`, `--enable-per-request-metrics` present, `--renderer-num-workers 8`
present, `benchmark_reference` absent (so `--unqualified-shape` is still required).
`doctor --live` reports exactly the expected pre-deploy deltas — the 1120 lane is still
running (`image 1120`, vllm tree `8fc99ca7`, sparknet tree `326f1bb5200a`) — and nothing else.
The S1 patch was independently `git am`-ed onto a clean v0.6.0 checkout and produced
`402482c637fd…`, matching the recorded `expected_tree` **only after re-deriving on Linux** (the Windows run produced the wrong `d9c78fee99ec…`).

**not done:** image build, distribute, boot, gates, bench. Next step is `bring-up-spark-recipe`
on this branch once the diff is reviewed: `build prepare --lock` must re-derive the sparknet
identifiers on the node (if it prints different ones, the tree here is wrong, stop), then
build/distribute, then `./bin/start.sh`, then the G1–G9 gates. Expect the 1126 changes to show
as: warm ready ~78 s instead of ~113 s, TTFT p99 under Poisson much lower, `--renderer-num-workers`
in the container cmdline, and `SPARKNET_ROCE_WFE=1` still engaging (S1-a's `roce_stat(7)` = 1
on all four ranks).

**files:** `upstream/**` (re-vendor), `upstream/VENDORED-AT.md`, `site/lane.env`,
`site/FROM-ZERO.md`, `README.md` (new section: "How this recipe differs from upstream"), this
entry. Branch `dsv41f-1126-update`.

---

## 2026-12-02 — divergence audit vs the 1126 pin, with keep/revert recommendations

**what:** exhaustive `diff -r` of the vendored tree against the pin (`890f8654`) plus a
leaf-level `cluster.json` diff, producing the README's "complete divergence table". Result:
**6 files edited, 4 added, 1,476 byte-identical, 0 unexplained.** Also audited the host-level
thermal/scheduling work, which is **not in this repo**.

**Headline numbers.** 21 differing `cluster.json` leaves; 1 differing `serve_args` element
(`--served-model-name`); 4 added files. Every leaf is classified. The only divergences with a
real argument behind them are S1 (the WFET park), the 4 KiB shape, the socket interfaces, the
served name, and the vendoring layout.

**Two claims in this repo were wrong and are corrected (README §"Three corrections"):**

1. **Start order.** We documented "ranks 3 → 2 → 1 → 0". Upstream's `deployment_order()`
   (`cluster.py:43`) is `sorted(workers, key=rank) + heads`, and `command_cluster_start`
   launches `order[:-1]` in a thread pool then `order[-1:]` alone — i.e. **workers 1, 2, 3 in
   parallel, then rank 0**. We never overrode it. Corrected in README, `site/FROM-ZERO.md`
   and the 2026-11-22 entry's phrasing.
2. **`iommu.passthrough`.** A draft of the table called the cmdline's two entries a conflict.
   They are not: the kernel honours the last occurrence, `grub-mkconfig` sources
   `zz-tp4-perf.cfg` after the vendor `iommu.cfg`, and the CX7 PFs report `identity` in
   `iommu_group/type` on the live host. **The setting is provably active; the throughput
   benefit is still unmeasured.** One boot-time A/B (`=0` vs `=1`, bench each) closes it.

**Host thermal/scheduling work (H1–H3) — outside this repo, and that is the risk:**

| unit | state | evidence | verdict |
|---|---|---|---|
| `cpu-clocks.service` | `enabled`, `active` since 2026-11-27; P-cores `cpu5-9,15-19` → `auto_select=0`, governor `performance`, ceiling 3.0 GHz (from 3.9), E-cores untouched | **best-evidenced change we have**: 3.0 GHz cap at TP2 gave TEB 91/88 vs 91/90 (parity), energy **38.5/53.2 vs 41.9/60.6 Wh**, peak temp **67.5/65.1 & 71.9/63.7 °C vs 84.2/78.5 & 89.7/78.0** | **keep**, and move the unit source in-repo |
| `nvidia-gpu-clocks.service` | `enabled`, `active`; `-pm 1`, `-lgc 250,2000` (stock max 3003 MHz) | only that it is applied — **no A/B** of 2000 vs stock | keep, mark unproven; A/B it |
| GRUB `zz-tp4-perf.cfg` | installed, wins the ordering, PFs read `identity` | applied and verified live; **benefit unmeasured** | keep, measure |

**Boot survival is the standing risk:** both units were applied live on 2026-11-27; uptime is
4 weeks 1 day, so **neither has been exercised across a reboot**, and neither lives in this
repo. A reimage loses both silently. `cpu-clocks` is also the only one of the three with a
measured win, so losing it is the expensive case.

**Recommendations made (owner constraints: this becomes the only lane; keep the thermal work):**

- **Keep everything currently load-bearing**: S1, C2/C3 (its re-pin), O1–O4, sockets on
  `wlP9s9`, GID pin dropped, `fan_control=false`, the site's `tp4-ring-4k`.
- **Revert one**: `host.home` → `$HOME` (1126's `node_home()` resolves per node; strictly
  better than a hardcoded `/home/sdrew`).
- **Switch, don't revert**: commit less by moving `master_addr` / `host.home` / `deployment.*`
  / socket names into `config/site.json`'s `set{}`, which 1126 added for exactly this. Shrinks
  the `cluster.json` delta and removes the O4 `git add -f` ritual's reason.
- **Archive with the lanes**: `model-name-proxy`. One lane means nothing to switch, and its
  stale-`BACKEND_MODEL` failure mode 404s every chat completion. With it gone, the served name
  can revert to upstream's `deepseek-v4.1-flash`.
- **Re-examine, do not do blind**: vendoring itself (O2/O3 and most of C1 exist only because
  four lanes share one repo), and the 4 KiB shape — the 7.x kernel pin now has two independent
  reasons (ring NCCL **and** −7.2 GiB boot RAM, thread 383222), so 4 KiB is firmer than
  before, not weaker.
- **Thermal work: keep and adopt.** Move `cpu-clocks.service`, `nvidia-gpu-clocks.service`
  and the GRUB drop-in into `site/fabric/scripts/node/host/` so they are version-controlled,
  verified by preflight, and survive a reimage.

**not done:** no A/B of `nvidia-gpu-clocks` or of `iommu.passthrough`; no reboot to prove
either unit survives. Both need the lane down and are owner-window work.

**files:** `README.md` (§"How this recipe differs from upstream" — full tables, archiving
plan, three corrections), `site/FROM-ZERO.md` (start order), this entry.

---

## 2026-12-06 — post-reorg upstream recheck; the divergence document reconciled

**what:** ran the upstream pass again after the dev/prod reorg
(`dev-tools/handoffs/HANDOFF-20261206-dev-prod-branch-reorg.md`, P0–P5) and updated the divergence
document — `README.md` §"How this recipe differs from upstream" (post-reorg outcome table +
an upstream-recheck block), `upstream/VENDORED-AT.md` §"Upstream drift", and this file.
**Docs only:** no config change, no build, no boot. The lane still serves `spark-ds41f:1120`
and the 1126 tree is still unbuilt (P6).

**verified — the divergence table is still exact at the pin.** Every vendored blob compared
with the pin tree (`890f8654`), from the repo index: **1,486 tracked files, 1,476 byte-identical,
6 edited, 4 added, 0 unexplained** — unchanged by the reorg. The 4 added are `VENDORED-AT.md`,
`config/nodes-ring4.json`, `config/site.json` and S1's patch; the 6 edits are
`config/cluster.json`, `upstreams.lock.json`, the 1126 source manifest,
`spark_ds41f/{config,cluster}.py` and the sparknet `series`. `config/cluster.json` at leaf level:
ours 506 leaves, pin 502, union 517, **39 differ** (38 after the same-day `host.home` adoption
below); `serve_args[2]` (`--served-model-name`) is the only differing serve-arg element.

**three corrections, all made in the docs in this pass:**

1. **"21 leaves" → 39.** The 2026-12-02 audit's count was an undercount, and
   `shapes.tp4-ring.notes` (ours appends the site's 2-PF-subset sentence) had **no row at all**.
   It is row 15 now, verdict KEEP (prose only). Reproducible method: flatten both JSONs to leaf
   paths, union the key sets, diff values.
2. **"main was 63 commits past the pin" → 39** in `VENDORED-AT.md`.
   `git rev-list --count 890f8654..18fd762c` = 39 at the very tip that section named; the 63
   most likely counted PR numbers or pre-merge branches. `890f8654..origin/main` = 49 today.
3. **"1,481 / 1,488 files" → 1,482 closure + 4 site files = 1,486 tracked.** Both figures were
   off (by one and two); measured with `git ls-files` and with a disk count, which agree.

**upstream pass (2026-12-06):**

| check | result |
|---|---|
| releases | `spark-ds41f-1126` is still Latest (2026-11-26); `candidate-54` / `candidate-73` are older pre-releases; **no `candidate-78` tag yet** |
| `main` | tip `4cc0b8c8`, **49 commits past the pin**, 10 since `18fd762c`; only `config/release-tests.json` (+1 line) among build/serve inputs — same image, same serve args |
| open PRs | 15, all experiments/receipts or docs. **#1348 (4 KiB contiguous pool) closed, not merged**; #1360 = `candidate-78` tp4-switched qualification (correctness clean, mixed-prefill regression vs 1126) |
| issues | **#1356 open** (new): short prompt-logprobs beside live decodes kills the engine; reported on 1120, 1126 same code path. **#1036 open** (pre-existing): XID 43 engine deaths, now six external sites, including **1126 on 4 KiB pages** (2026-12-01) and the qualified 64 KiB shape (2026-12-01, 2026-12-05) |
| forum `t384438` | 252 posts, last 2026-12-06. p235: next-release benching began 2026-12-01, "followed by a release". p248: the CED replay fix ships as a `site.json` `set{}` value. p250: another four-node site also runs P-core 3.0 GHz + GPU clock caps (supports H1/H2). p241–p243: fan-control paperwork and the `host.fan_control` kernel-readiness fix (#1358) |
| checkpoint | `deepseek-ai/DeepSeek-V4.1-Flash-1017` head is `08c8657f` "Add chat template" (2026-11-10), one commit after our pinned `1bae0e10` snapshot. 1126 is also on `1bae0e10`, and this lane renders with vLLM's own `deepseek_v41` renderer — nothing to do; re-pin the revision only if a re-vendor ever switches to the hub chat template |

**XID 43 matters for the cut-over decision, not for the pin.** The newest #1036 report (12-05,
qualified 64 KiB shape) shows a **21 s hole with the Engram row reader healthy** — so the bounded
waits are not the trigger, and the remaining suspects are a sparknet proxy stall or a real GPU
fault; upstream cannot tell them apart without more instrumentation. Two reports are on 1126,
one of them on 4 KiB pages, so **1126 is not clearly safer than 1120 on this class**. This lane
has not seen an XID 43 death in ~2 weeks of serving 1120. The operational response is unchanged:
`bin/stop.sh` captures the four logs before removing containers (the engine log is only in the
container), and a 1126 boot should keep the 1120 rollback path warm.

**reorg reconciliation — what the completed reorg changed in the recommendations:**

- **proxy KEPT** (owner decision D3) → **setting 10 KEEP** stands, but its reason changes: it tracks
  `BACKEND_MODEL=deepseek-v41-flash`, not a sibling lane. The audit's "archive the proxy" is
  recorded as **declined**, not pending.
- **guard table KEPT deliberately** (R3): it detects a stale container from a retired lane; the
  one-lane simplification is explicitly declined rather than owed.
- **vendoring DEFERRED** (R1): `main` is a filtered export and `deployment.repository` / `.path`
  name this repo and subtree, so a standalone checkout is a serving change, not a tidy-up.
- **R2 (`site.json` `set{}`) is not available at this pin.** `set{}` is post-1126: `50aa26a` is
  not an ancestor of `890f8654`, and 1126's `docs/setup.md` documents `site.json` for the *shape*
  only. The switch waits for a re-vendor that reaches a release carrying it.
- **`host.home` → `$HOME` (leaf 1) was the one clean revert, and it is done** — see the
  follow-up below.

**Follow-up (same day): setting 1 adopted on `dev`.** `config/cluster.json` `host.home` is `$HOME`
now (`6371047`), the pin's value. `node_home()` resolves it from the map's `ssh_user`, so the
paths are unchanged. Verified statically, no build, nothing sent to the nodes: `bin/spark doctor`
→ `configuration OK`, and `bin/spark --cluster-config config/cluster.json render spark-0f0b` is
**byte-identical** before and after. The differing-setting count drops 39 → 38; `deployment.path` still holds
`{home}` and `bin/start.sh`'s drift check still matches its suffix.

**not done:** the `site.json` `set{}` migration (blocked at this pin; it rides the next
re-vendor), no image build, no boot, no gates. P6 (promote 1126 + bring it up) and P7 (thermal
units into the repo) are untouched.

**files:** `README.md`, `upstream/VENDORED-AT.md`, this entry. Branch `dev`; prod gets `README.md`
and `VENDORED-AT.md` only at the next promotion.

---

## 2026-12-07 — the re-vendor tooling, WFE harness and handoffs are tracked

**what:** moved every `.research/` item whose loss would have cost real work into a new tracked,
dev-only directory, `deepseek-v41-flash-christopherowen/dev-tools/`:

| moved | to | why it matters |
|---|---|---|
| the site-layer appliers (`vendor.sh`, `nodes-map.py`, `scope-*.py`, `site-values.py`, `verify-vendor.sh`) | `dev-tools/vendor/appliers/` | this is the re-apply path `VENDORED-AT.md` cites for every re-vendor |
| the 1126 closure extraction (`closure.py`, `extract.py`, `vendorbuild.py`) | `dev-tools/vendor/closure/` | rebuilds the closure-only tree at a pin |
| the WFE harness, patch derivation, probes, A/B runner, plug correlation | `dev-tools/wfe/` | the only way to regenerate or re-measure S1 (−19.6 W) |
| the NCCL-proxy-thread analysis | `dev-tools/notes/nccl-proxy-thread.md` | the largest open engine lever |
| the adoption, reorg and spin-wait handoffs | `dev-tools/handoffs/` | the plans behind the vendored layout and P6/P7 |

**why:** `.research/` is gitignored and existed on one workstation. The appliers and the patch
derivation were only there; a dead disk would have meant re-deriving both.

**also in this commit:** a plain-language rewrite of the README's divergence section (same facts
and verdicts; jargon explained — "pin", "shape", "doorbell", why the vendored path breaks
upstream's git checks); the promotion script now refuses `<recipe>/dev-tools/*` as a forbidden
path; `AGENTS.md` lists it as dev-only. Cross-references in `VENDORED-AT.md` and this file moved
to the tracked paths.

**follow-up (same day, second commit):** the same pass over the whole README — a glossary of the
terms it uses, the 4 KiB vs 64 KiB explanation, upstream recheck, host settings, the branch reorg,
the cluster and fabric, start/stop, the pre-measurement checks and the troubleshooting table.
Facts, numbers, commands and warnings are unchanged; the section headings that were nested under
"How this recipe differs from upstream" but were not about divergences are now top-level.

**what stays untracked:** `.research/ds41f-1126/` (closure lists, comparisons — regenerable),
`.research/wfe-proxy/` (the pristine and generated proxy sources; `mkpatch*.py` reproduces
them), `.research/spark-ds41f-adoption/spec-and-plan.md` (superseded 1107 plan).

**verified:** no runtime file moved — `bin/spark doctor` is unaffected; all edited markdown
tables checked; every tracked cross-reference to the moved files was updated. The two Kasa
scripts now read the Grafana token from `GRAFANA_TOKEN` — the untracked originals hardcoded it,
and GitHub's push protection blocked the first push, so the value never reached the remote; the
token should still be rotated because it sat in a workstation file. **Not done:** nothing
executed on the nodes; the lane still serves 1120.

**files:** `dev-tools/**` (new), `AGENTS.md`, `dev-tools/promote-to-prod.sh`, `README.md`,
`upstream/VENDORED-AT.md`, this entry.

---

## 2026-12-09 — re-vendor to `spark-ds41f-1209` (tree + docs only; nothing built, nothing booted)

**what:** moved the pin from `spark-ds41f-1126` (`890f8654`) to **`spark-ds41f-1209`**
(`dd884172`, annotated tag, 2026-12-09), rebuilt the vendored tree from the 1209 release lock
(closure-only, 1,087 files), re-applied the site layer, and updated the divergence doc,
`site/lane.env`, `site/FROM-ZERO.md` and the re-vendor tooling. **No build, no `cluster sync`, no
boot, no container touched** — the lane still serves `spark-ds41f:1120` from the 1120 tree, and
`cluster start`'s read-only plan still reports that container running on the head.

**why now:** `spark-ds41f-1209` was published at 06:40Z today. It is not an incremental tag: it
rebases the deployment off upstream's 742-patch integration fork onto canonical
`vllm-project/vllm` and moves the Spark runtime into a standalone wheel. Waiting does not make
that smaller, and every doc claim about 1126 was already static-only (P6 never ran).

*Upstream delta, 1126 → 1209:* **343 commits**, five candidate rounds (`candidate-75` …
`candidate-81`), one release. What changes for this lane:

| area | 1126 | 1209 |
|---|---|---|
| serving source | `local-inference-lab/vllm` `19f2c20e` (integration branch), **742** patches | canonical `vllm-project/vllm` `de7cf7f8cb5d`, **19** seam patches (`patch_head ebbddec2`, tree `84401625`) |
| Spark runtime | inside the vLLM tree | standalone `packages/spark_ds41` 0.1.0 wheel (tree `f35e4da7`) — **new vendored tree** |
| base image | `vllm-openai:nightly-af1c0149…` | `vllm-openai@sha256:9e55ab45…` (`cu135-nightly`: CUDA 13.5.37, Python 3.14.10, PyTorch 2.16, CuTe DSL 4.8) |
| TileLang | 0.1.15 + 4 patches (tree `741806c7`) | v0.1.16 + **14** (tree `272ad5ca`) |
| NCCL | 2.30.7-1 + adaptive patches (tree `6af10aa7`) | **2.32.3-1** + 4 (tree `bae6b6ad`) |
| sparknet | v0.6.0, no local patches — we added S1 | v0.6.0 + **2** patches, incl. event-driven futex parking (tree `c30a397d`) |
| image labels | 5 | **6** (adds `spark_ds41.tree`) |
| shapes | 16, incl. `tp3-triangle-4k` | same 16 — **still no `tp4-ring-4k`** |
| model | `1bae0e10` | unchanged (0 weight movement) |

**headline: S1 retires.** Upstream's `candidate-81/sparknet/0001` — *"RoCE proxy: event-driven
futex parking and host wake-on-work"*, released inside the 1209 lock — is their implementation of
the same idle-parking change we carried as `0004` from 1126 (measured here at −19.6 W four-node,
−5.1 %). `0002` adds a large-prefill poll-busy mode we never had. So the tree now ships the
lock's sparknet entry **verbatim** (`patch_count 2`, `expected_tree c30a397d`), and three of the
ten 1126 divergences disappear mechanically: the sparknet series edit, the `upstreams.lock.json`
re-pin and the source-manifest re-pin (C2/C3 in the old README). `SPARKNET_ROCE_WFE*` do not exist
in v0.6.0; the release carries `SPARKNET_ROCE_HOST_WAKE=1`, `…_IDLE_SPIN_MS=25`,
`…_PREFILL_POLL_BUSY=1`.

**the site layer shrinks, and four older divergences retire with it.** At leaf level
`config/cluster.json` now differs from the pin in **32 values** (was 39): 11 changed values, the
absent `glp` block (9), `host.fan_control` (1) and the `tp4-ring-4k` shape (11). What went away
and why:

| 1126 divergence | 1209 | why |
|---|---|---|
| `PYTORCH_CUDA_ALLOC_CONF=expandable_segments:True,…` on the 4 KiB shape | **dropped** — both shapes inherit `garbage_collection_threshold:0.6` | 1209 pre-sizes its contiguous (Order-13) CUDA pools for every shape; upstream's own 4 KiB shape (`tp3-triangle-4k`) carries no override, and the 1126 reason (engine skipped the contiguous path on non-64 KiB pages, replacement only in the closed #1348) no longer applies |
| container cpuset `5-9,15-19` | **adopted upstream's `0-9,15-19`** | 1209 pins its NCCL proxy threads to cores `0-4` (`NCCL_PROXY_CPUSET`); our narrower set would deny that pin. The H1 3.0 GHz cap still covers exactly `cpu5-9,15-19` |
| `SPARKNET_ROCE_WFE`, `…_SLICE_US`, `…_DRAIN_US` | **gone** — the lock's `HOST_WAKE`/`IDLE_SPIN_MS`/`PREFILL_POLL_BUSY` instead | v0.6.0 has no WFE code; re-adding the knobs would be dead configuration |
| `NCCL_IB_GID_INDEX` absent (upstream had `3`) | **both absent** — 1209 discovers each HCA's IPv4 RoCE v2 GID from the map's `roce_subnets` | upstream reached the same conclusion we did; nothing left to differ |
| — (new) | follows upstream: `NCCL_LL128_BUFFSIZE` removed | dead config while `NCCL_PROTO=^LL128` |

Kept, re-derived on the new base: deployment path/repository/branch, `distributed` head and port,
the three socket interfaces on `wlP9s9`, `nodes_config=config/nodes-ring4.json`,
`default_shape=tp4-ring-4k`, the served name `deepseek-v41-flash`, `host.fan_control=false`, the
absent `glp` block, the base-shape note, and the `tp4-ring-4k` shape itself — same receipt sizing
(1M ctx / 16 seqs / 8,192 batched / KV 10.5 GiB) on `extends: tp4-ring`, overriding only
`host.kernel` (4 KiB page, no memory saver) and `sizing`. **We deliberately did not adopt** the
1209 `tp4-ring`'s larger pool (32 seqs / 16.5 GiB): that sizing is qualified on 64 KiB pages with
the memory saver, and our 10.5 GiB figure is the one an external site measured on our exact
kernel. Note upstream's `docs/memory-profiles.md` still prints the old 16 seqs / 10.5 GiB row
while `config/cluster.json` says 32 / 16.5 — trust the JSON, the docs lag there.

**verified statically** (both pins committed into stand-in repositories under WSL, since the CLI
imports `fcntl`):

| check | result |
|---|---|
| `bin/spark doctor` | `configuration OK` on the 1209 tree *and* on the 1126 tree, same stand-in layout |
| `render spark-0f0b`, 1126 → 1209, diffed line by line | the launch changes **exactly**: image tag, `--cpuset-cpus=0-9,15-19`, `NCCL_PROXY_CPUSET=0-4`, `PYTORCH_CUDA_ALLOC_CONF=garbage_collection_threshold:0.6` (was expandable), `NCCL_LL128_BUFFSIZE` gone, the three sparknet parking knobs, `VLLM_IDLE_BURST_COALESCE_MS`/`…_QUIET_MS`, `VLLM_SHARE_PYNCCL_COMMS`, and `copy_drafts_max_drafts:31` + `adaptive_verification_c1_concave:true` from the base shape's `speculative`. **Identical**: model path, 1M ctx, 16 seqs, 8,192 batched, KV 11,274,289,152 B, capture ladder to 96, drafts 5, row cost 0.035, gpu-mem util 0.82, renderer workers 8, sockets, HCA map, subnets, master addr/port, served name, engram mode. |
| `cluster start` plan (`--cluster-config config/cluster.json`, no `--apply`) | `4 nodes, TP4, context 1,048,576, KV 10.5 GiB, image spark-ds41f:1209`; live state read-only: head still runs `spark-ds41f:1120` |
| tree identity vs the pin | 1,089 pin files: **1,084 byte-identical**, 3 edited (`config/cluster.json`, `spark_ds41f/{config,cluster}.py`), 2 added (`config/nodes-ring4.json`, `config/site.json`); plus our `VENDORED-AT.md` = 1,090 tracked |
| CR bytes / modes | 0 CR-bearing text files; **130/130** executable files match the pin (the 1126 tree had 99 helper scripts at `100644` — fixed tree-wide this time) |
| vendored-closure completeness | every repo-relative path literal in `spark_ds41f/` and `scripts/` resolves in the new tree; the only misses are site-created node maps/`site.json` and `manifests/{baselines,benchmarks}`, which the 1126 tree also did not carry and the code treats as optional |

**not verified — needs the sparks** (this is the boundary of this change): `build prepare` /
`build check` / `build image` (new base-image pull, the `packages/spark_ds41` wheel, six labels),
`cluster sync`, `cluster start`, every gate, the KV headroom at 10.5 GiB on the new runtime, and
whether the 4 KiB shape needs anything the 1209 4 KiB path does not provide.

**spark-side checklist, in order** (after the owner promotes `dev` → `main`):

1. On each node: `git pull --ff-only` (the recipe pins `main`); confirm `git status` clean.
2. Head: `cd upstream && python3 bin/spark build prepare`. Expect the **lock's own** numbers with
   no local series edit: `vllm 19 / ebbddec2 / 84401625`, `tilelang 14 / 272ad5ca`,
   `nccl 4 / bae6b6ad`, `sparknet 2 / c30a397d`, `spark_ds41 f35e4da7`. A sparknet `patch_count`
   that is not 2 means S1 leaked back in.
3. `build check`; `build image --apply` (lane down, ≥64 GiB free memory, docker.io reachable —
   the base image is a fresh several-GB pull, then the wheel compiles); `build distribute --apply`.
4. `docker image inspect` → the six labels must equal `site/lane.env` `EXPECTED_LABELS`.
5. `./bin/start.sh --dry-run` (the drift check now expects image `spark-ds41f:1209` and the same
   shape), then `./bin/start.sh`.
6. First boot, watch for: the new hugepage sweep in `defragment_buddy_memory` (2 MiB pass first,
   best-effort), the per-rank kernel-agreement check, `still starting after Nm` progress lines,
   the allocator path (no `expandable_segments` any more), NCCL proxy threads on cores 0–4, and
   sparknet host-wake engaging. Record MemAvailable through a 993K prefill; 10.5 GiB of KV on
   this runtime is the one number that has no receipt yet.
7. Gates G1–G9 as before, plus the 993K-token prefill. Rollback: the 1120 image and the previous
   `main` commit stay in place until the gates pass.

**gotchas found while re-vendoring:**

- `git add` on this Windows workstation records every file `100644`; `bin/spark` and the executed
  scripts then fail with `Permission denied` on a node. Restore the pin's modes with
  `git update-index --chmod=+x` for **all 130** paths (`extract.py` prints them), then check
  `git ls-files -s`.
- Verify the CLI in WSL or on a node, never with a Windows Python (`fcntl`). WSL's `/tmp` is a
  tmpfs that is cleared when the instance stops — do the stand-in work under `/var/tmp` in one
  invocation.
- `extract.py` streams through `git archive`, which preserves modes and applies no line-ending
  conversion here; do not replace it with `cat-file --batch` writes (the 1126 pass lost modes
  that way) and never copy the tree with a text-mode tool.
- The 1209 tree's `docs/` and `config/` disagree on `tp4-ring`'s sizing (see above); and
  `manifests/sources/2026-11-26-…-source.json` is upstream's own file again, so the old "modified"
  row is now byte-identical.

**files:** `upstream/**` (replaced tree), `upstream/VENDORED-AT.md` (rewritten for the pin),
`site/lane.env` (pin, image, six labels, retired divergences), `site/FROM-ZERO.md` (build inputs,
labels, new start checks), `README.md` (counts, divergence tables, the 1209 section),
`dev-tools/vendor/{README.md,closure/extract.py,appliers/{site-values.py,verify-vendor.sh}}`,
this entry. Branch `dev`; prod still runs the 1120 tree until the owner promotes.

---

## 2026-12-09 (evening) — post-release recheck: six new 1209 issues, main +7 doc commits

**what:** rechecked upstream (tags, releases, `main`, issue tracker) and the NVIDIA thread
(`t384438`, pages 13–14) after the release, then updated the docs and wrote the bring-up handoff.
No new tag and **no build or serve input moved**: the re-vendor stands as committed this morning.

**upstream:**

| check | result |
|---|---|
| releases / tags | no new tag; `spark-ds41f-1209` (2026-12-09 06:40Z) is still the newest release. Nothing after it |
| `main` | **7 commits past the tag** (tip `5a108e99`): docs, the site pages, `TODO.md` and `scripts/render_docs.py`; no `config/`, `upstreams.lock.json`, `releases/`, `docker/`, `requirements/` or `packages/` change → nothing to re-pin |
| tag-vs-main docs | the tag's `docs/setup.md` lacks §"9. Upgrading an existing site" (added after the tag) and carries two rows `main` fixes (`tp1`/`tp2-direct` KV 8 → 3.0 GiB; `tp3-triangle` 8 → 16 seqs). The `tp4-ring` row is correct |
| new issues | **six filed against 1209 the day it shipped**, plus an external receipt (#1390). See the table in `README.md` and below |
| forum `t384438` | #260 is the release announcement; #261–#263 are thanks; #262 reports running the four arms of the adaptive-verification ablation; #264 asks whether a bug-fix release is planned before year end (unanswered). **No 1209 defect report on the thread** |
| checkpoint | unchanged (`1bae0e10`) |

**the six new issues, and what each means here:**

- **#1391 — `copy_drafts_max_drafts: 31` pads every KV block, 227,840 → 262,144 B (13.8 % less
  KV).** Hits us by inheritance: our 10.5 GiB pool is **43,008 blocks ≈ 11,010,048 tokens
  (10.50x)**, not the 12,667,392 tokens (12.08x) the 1126-era block stride gave. The mitigation
  is `copy_drafts_max_drafts: 30` (32-row ring, original block size); an external four-node site
  booted 30 clean on 1209 at 4 KiB (issue #1386 comment, 2026-12-09 23:12Z).
- **#1388 / #1389 — the corruption quarantine crashes the APIServer.** `SinkOutcome.CORRUPTED`
  puts a bare `str` where vLLM expects `RequestError`; `msgspec` decode fails and rank 0 dies, so
  a request that used to be contained becomes a full-cluster outage. Proposed fix unmerged.
  This changes the #1036 risk story: 1209's containment is not yet containment.
- **#1384 — `thinking_token_budget` accepted and ignored; `repetition_detection` server default
  dropped; `/v1/messages` `stop_reason` null on repetition stop.** Client-visible; the fixes are
  one-liners *inside* `packages/spark_ds41`.
- **#1387 — strict `json_schema` at ~half speed on a ring** because grammar bitmask rows cross
  the control LAN. Our control plane is Wi-Fi, i.e. the slowest case.
- **#1386 — at 60 sequences the greedy head's 256-row compact array overruns (Xid 13/43).**
  Out of scope here: 16 seqs × (1+5) = 96 rows.
- **#1366 — a specific amortisation prompt loops to the 32K cap on the candidate-79 line** while
  1107 answered correctly. Ready-made quality probe, and the reason the handoff carries it.

**decisions (recorded, deliberately not shipped in this change):**

| # | decision | why |
|---|---|---|
| D-KV | keep `copy_drafts_max_drafts: 31` and the 10.5 GiB pool for the **first** boot; record the startup KV line; bench `30` versus `31` after the gates | it is a serving value, and the cut-over should move one variable at a time. Both outcomes have known expected numbers (11.0M vs 12.7M tokens) |
| D-PATCH | do **not** patch `packages/spark_ds41` for #1384/#1388 now | any edit there changes `spark_ds41.tree`, a build input: the label must be re-derived on a node and re-pinned in both the lock and the source manifest. It would be a fifth site patch (O5) with its own label re-pin — a post-cut-over decision |
| D-SEQ | keep `max_num_seqs` 16; never exceed ~42 without upstream's `max_rows=2048` kernel change | #1386's overrun threshold |
| D-DOCS | do not cherry-pick `main`'s docs into the vendored tree | the tree is the tag, byte for byte; readers are pointed at `main` for the upgrade guide and the corrected shape rows |

**handoff written:**
`dev-tools/handoffs/HANDOFF-ds41f-1209-bringup-20261209.md` — the spark-side runbook for an agent
on another backend: preconditions, exact commands with expected outputs, gates with pass
criteria, the known-fault watchlist, the two follow-up A/Bs, rollback, and the stop rules.

**not done:** everything on the sparks. No build, no `cluster sync`, no boot, no container
touched; the lane still serves `spark-ds41f:1120`.

**files:** `README.md` (divergence row 18, the 1209 issue table, "Things that bite", "Where to
read more"), `upstream/VENDORED-AT.md` §Upstream drift, the new handoff, this entry.

---

## 2026-12-09 (later) — the 1209 cut-over is validated on `dev`, not on `main`

**what:** moved the spark-side validation off `main` and onto **`dev`**, at the owner's request:
try 1209 on the sparks *before* anything is promoted, then promote the tree that was tested. Two
values decide where a node may deploy from, and both now say `dev`:

| file | key | before | now |
|---|---|---|---|
| `site/lane.env` | `DEPLOY_BRANCH` | `main` | `dev` |
| `upstream/config/cluster.json` | `deployment.branch` | `main` | `dev` |

**why both:** `cluster sync` accepts only a commit reachable from `origin/<deployment.branch>`
(`cluster.py`, "Only published commits deploy"), and `bin/start.sh`'s drift check refuses a
checkout whose HEAD branch is not `DEPLOY_BRANCH`. One value without the other either refuses the
sync or refuses the start.

**the flip-back is mandatory before promotion.** The promoted tree must say `main`, so a two-line
commit on `dev` (`DEPLOY_BRANCH="main"`, `deployment.branch: "main"`) has to land **before** the
owner promotes; otherwise `main` — and therefore every node — would demand a `dev` checkout. The
applier keeps `main` as its default (`RECIPE_DEPLOY_BRANCH=dev` reproduces the validation tree),
so the reproduction check still has one right answer at each point.

**this cannot change what is served.** `deployment.branch` is read by the sync/doctor paths only;
it appears in no rendered launch (`render` derives mounts from `deployment.path`, readiness from
`ready_url`, and the launch args from the shape). Evidence to collect on the flip-back commit:
`bin/spark doctor` → `configuration OK` and `render spark-0f0b` byte-identical to the validation
tree's. Recorded in `VENDORED-AT.md` and `dev-tools/vendor/README.md` so a later re-vendor cannot
quietly inherit `dev`.

**the nodes' checkout switches branch.** They are on `main` today; the cut-over moves them with
`git fetch origin && git checkout -B dev origin/dev` (clean tree required). The `dev` tree is
4,169 files / 78 MB against `main`'s 1,490 / 25 MB — one extra fetch, no serving consequence,
because the O2 patch scopes the dirty and secret checks to `upstream/`.

**after the gates pass:** flip back, promote `dev` → `main` (owner), then stop → switch the nodes
back to `main` → `cluster sync` → `bin/start.sh`. That last boot serves the identical image
(`spark-ds41f:1209`, same content labels) from the promoted commit; it is a warm boot, and only
the identity + chat + KV-line gates need re-running, not the full set.

**handoff:** `dev-tools/handoffs/HANDOFF-ds41f-1209-bringup-20261209.md` was revised for this
flow — branch switch, dev-deploy, gates, flip-back, promotion, the re-sync on `main`, and the
rollback that works from either branch.

**not done:** everything on the sparks. No build, no sync, no boot; the lane still serves
`spark-ds41f:1120` from `main`.

**files:** `site/lane.env`, `upstream/config/cluster.json`, `upstream/VENDORED-AT.md`, `README.md`,
`dev-tools/vendor/{README.md,appliers/site-values.py}`, the handoff, this entry.

---

## 2026-12-10 — the 1209 lane is up on `dev`: first measurements, and the gates that were wrong

**what happened:** the bring-up agent ran the 2026-12-09 handoff on the sparks. It built the
image, synced it, booted the lane, stopped at its first gate failures, and (at the owner's
request) started the lane again; it is serving now. The full record is
`dev-tools/handoffs/REPORT-ds41f-1209-bringup-20261209.md`. This entry is the audit of that run
and the decisions that follow.

**what succeeded (evidence in the report):**

| step | outcome |
|---|---|
| `build prepare` | the lock's own numbers, no local patch: vllm 19 / `ebbddec2e825` / `844016254286`; nccl 4 / `cf042e6608b6`; tilelang 14 / `04c7647a40f1`; tile_kernels `edfa64d018bc` / `cb2fa41c8af2`; **sparknet 2 / `b969994b2134` / `c30a397d4977`** — S1 is gone as intended |
| `build image` | 1117 s, six labels match `EXPECTED_LABELS`, image `sha256:b5dab2dd78…` |
| `cluster sync` | all four at `34475f2`; copy times 767 / **5975** / 691 s (Wi-Fi ~5 MB/s on one leg) |
| cold boot | ready at **+1559.7 s**; memguards active; `/v1/models` 200 |
| warm boot | ready at **+83.9 s**; 0 `error` matches |
| host | gid gate PASS; preflight ALL CHECKS PASS (`ebb97333…`); no Xid, no OOM, no `msgspec` |

**the one number that matters: KV capacity.** The 1209 boot line reads
**`GPU KV cache size: 10,394,503 tokens, Maximum concurrency … 9.91x`**. The same 10.5 GiB pool
on 1120/1126 read **12,033,690 / 11.48x** — a **−13.6 %** loss, which is #1391 arriving as
predicted (their arithmetic said 13.8 %). Consequence: ~9.9 full 1M-context requests instead of
~11.5. Fine at 16 sequences; the fix is the `copy_drafts_max_drafts: 30` A/B (mechanism verified
2026-12-10 in `render`: the site shape's `speculative` block re-renders the launch JSON with 30
and keeps `adaptive_verification_c1_concave`).

**the gates were partly wrong, and that is my error.** The first handoff copied gate definitions
from retired lanes:

| old gate | why it could not pass at this pin |
|---|---|
| G5/G9 ring markers (`Connected all rings`, `RouteFinal`) | printed by a host NCCL site patch this lane does not use; its NCCL is in the image and logs at WARN |
| G6 "≥64 GiB `MemAvailable`" | that is the **build** requirement; steady serving on GB10 unified memory is 21–23 GiB `MemAvailable` with ~98 GiB charged |
| G7 "zero `error` matches" | matches a **designed** TileLang fallback: `prepare.py` catches a process-compile error and falls back to threaded prepare, by design (its docstring). Warm boots print none |
| G8 cache identity | named an SGLang-era module (`vllm.sgl_memory_cache`) |
| G10 "no OOM" | the KV boilerplate line contains the word "OOM" — false positive on all four ranks |

The replacements are in the new handoff: real HTTP gates against the serving lane (chat, tool
call, emoji/CJK, the #1366 quality probe, #1384 thinking budget, #1387 structured output), a
phrase-level OOM/error grep, and — for the ring — `bin/spark topology probe` +
`scripts/probe_collectives.py`, which is the model-free TP-communicator check at this pin.

**two handoff defects fixed in the recipe:**

1. **`cluster sync` detaches every node, and `bin/start.sh` refused a detached HEAD** — the first
   start failed with `wrong checkout: … is on "HEAD"`. `bin/start.sh` now accepts a detached HEAD
   **only** when it is exactly the tip of `origin/<DEPLOY_BRANCH>` (the state `cluster sync`
   leaves), and still refuses anything else with the remedy. Tested in WSL for five states: on the
   branch, detached at the tip, detached at an older commit, on another branch, and with the
   origin ref missing.
2. **§1's "porcelain must be empty"** failed on all four nodes because retired lanes left
   untracked debris (moved to `~/spark-recipes-untracked-backup-20261209/`, nothing deleted). The
   node-side clean check is `git status --porcelain --untracked-files=no`; the deploy gate that
   matters is O2, scoped to `upstream/`, and it was clean.

**decisions:**

| # | decision | why |
|---|---|---|
| D-KV-2 | bench `copy_drafts_max_drafts: 30` in the next restart window, then keep or revert with numbers | measured −13.6 % is worth ~1.6 M tokens; the change is one shape value and re-renders cleanly |
| D-GATES | replace the inherited gates with A1–A11 (HTTP) + B3 (collective probe); drop the marker greps | they were unpassable, and a gate that cannot pass is worse than no gate |
| D-REMOTE | `transfer_host` over CX7 (`10.10.1.2` rank 1, `10.10.4.4` rank 3; rank 2 has no direct link) is an **optional** speedup, its own commit | sync leg took 5975 s; SSH over the fabric was verified 2026-12-10 |
| D-PROMOTE | promote only after the KV A/B and the remaining HTTP gates are reported | the promoted tree should carry the measured config |

**state:** lane **serving** `spark-ds41f:1209` on `dev` @ `34475f2` (all four nodes, warm boot,
ready +83.9 s, KV 10,394,503 / 9.91×). `main` untouched; nothing promoted. The hold file names the
bring-up agent.

**files:** `bin/start.sh` (detached-HEAD acceptance), `dev-tools/handoffs/
HANDOFF-ds41f-1209-gates-and-promotion-20261210.md` (new), the 2026-12-09 handoff marked
superseded, `README.md` (divergence row 18 and the #1391 row now carry the measured numbers),
this entry.

---

## 2026-12-10 (later) — B3 ran and failed at the probe's own oneshot gate; the cause is a tag bug

**what:** the B3 window ran (`REPORT-ds41f-1209-b3-probe-20261210.md`): lane down 09:34:39 →
09:35:09 ET, all four probe ranks launched per the handoff, **all four exited 1 with the same
refusal** (`probe.py:155`, "oneshot collectives requested but unavailable; refusing a fallback-only
pass") before a single collective check, and the lane was restored serving by 09:36:54 (ready
+81.7 s, KV line `12,032,860 / 11.48x`, `/v1/models` 200). The run proved the NCCL side of the ring
was healthy — `rocep1s0f0`/`rocep1s0f1`, RoCE v2, 200 Gb/s, four channels, QPs connected, "Connected
all rings" on the ranks that log it — but not the one-shot transport identity B3 exists for.

**the cause, found after the run (not known to the runner):** the tag disagrees with itself.

| at `spark-ds41f-1209` | where | says |
|---|---|---|
| probe reads | `scripts/probe_collectives.py:151` | `getattr(communicator, "sparknet_ar_comm", None)` |
| vLLM seam patch assigns | `candidate-81/vllm/0002-…patch:106,129` | `self.roce_ar_comm = roce_comm` |

`sparknet_ar_comm` appears **nowhere else** in the vendored tree, and `roce_ar_comm` is the only
name the patch uses. The adapter the probe expects is otherwise exactly right for the pin: sparknet
v0.6.0's `SparknetOneShotAllReduce` (b01f350d) has `should_custom_ar`, `should_all_gather`,
`check_health`, `_runtime`, `max_size`, `max_gather_bytes` and `dispatch_max_bytes` — every attribute
the probe touches. So the probe's `getattr` returns `None` on every rank for one reason: **the
attribute-name mismatch inside the 1209 tag.** B3 as shipped cannot pass at this pin, whatever the
transport is doing; this is an upstream bug, not a lane fault.

**what that leaves unproven, and how to close it:** whether the *serving* engine uses the one-shot
transport. Nothing in the engine log says (creation is not logged; the log has zero
`sparknet|one.?shot|roce_ar` matches), and the probe died before exercising it. Three ways forward:

| # | option | cost | what it proves |
|---|---|---|---|
| 1 | **corrected-probe run**: copy `scripts/probe_collectives.py` to `/tmp` on each node, change line 151 to `getattr(communicator, "sparknet_ar_comm", None) or getattr(communicator, "roce_ar_comm", None)`, and mount that copy in the same rendered `docker run` (the mount source is the only override) | one ~10 min lane-down window | the real thing: eager and CUDA-graph all-reduce/all-gather/reduce-scatter on every rank plus the proxy's HCA coverage, with the probe's own pass line |
| 2 | file the bug upstream (probe name, or add the alias in patch 0002) | none here | a fixed pin later |
| 3 | accept the ring evidence we have (gid gate PASS, preflight PASS, 0 `NCCL WARN`, NCCL channels + QPs connected in the probe logs) and mark the one-shot identity unproven | none | less: it does not prove the one-shot path |

**recommendation:** do (1) in the next window and (2) regardless, then Phase C. If (1) also fails,
that is a real transport finding that should stop the promotion until it is understood — the
alternative is serving on NCCL fallback at the qualified shape, which nobody has measured.

**not done:** the promotion path (flip-back, promote, node re-sync) and the optional repeat c8 arm.

**files:** `dev-tools/handoffs/REPORT-ds41f-1209-b3-probe-20261210.md` (the run),
`dev-tools/handoffs/HANDOFF-ds41f-1209-b3-collective-probe-20261210.md` (status block added),
this entry.

---

## 2026-12-10 (night) — B3 re-run: the probe fix works, the check crashes; c8 magnitude not established; `transfer_host` wins 8×

**what:** the re-run window (`REPORT-ds41f-1209-b3-rerun-20261210.md`) executed all three phases:
the corrected-probe B3 re-run, two new c8 samples, and the CX7 copy measurement that justified
wiring `transfer_host`. Lane down only for B3 (19:37–19:39 ET), restored ready in **+79.5 s** with
KV **12,032,860 / 11.48×**; nothing promoted.

**B3 — still a fail, but a different and more informative one.** With line 151 corrected
(`getattr(..., "sparknet_ar_comm", None) or getattr(..., "roce_ar_comm", None)`), every rank clears
the transport gate, resolves the adapter, compiles the one-shot kernels (`oneshot_allreduce`,
`oneshot_reducescatter`, `oneshot_allgather`, `oneshot_exchange`) and gets through the control
all-reduce/broadcast — then **all four die inside the first eager check** with
`torch.AcceleratorError: CUDA error: unspecified launch failure` at `torch.cuda.synchronize()` in
`verify(collect())`. No rank printed the pass JSON, so the one-shot transport identity is still
unproven. What this changes: the attribute-name diagnosis is confirmed and fixed; the failure moved
from "no adapter" to "the adapter's first real collective".

**checked by the captain, and it narrows the cause:** there is **no Xid and no NVRM line on any of
the four nodes** in the window (`journalctl -k`, 00:00–01:00Z, all four: 0) — so the launch failure
did not come with a driver-reported GPU fault, which makes a driver/GPU fault hypothesis weak and a
probe-construction hypothesis stronger. The probe container differs from the engine in ways that
could matter, none of them tested yet: it has **no `/cache` mount** while its env still points
`TILELANG_CACHE_DIR`/`CUDA_CACHE_PATH`/`TRITON_CACHE_DIR`/`VLLM_CACHE_ROOT` under `/cache`; it runs
`--memory=12g --shm-size=256m` against the engine's `--memory=112g --shm-size=16g`; and the probe
**forces `set_custom_all_reduce(True)`** where the engine takes it from config. Equally relevant in
the other direction: the *serving* engine at 1209 really does use the one-shot path — its TileLang
0.1.16 cache holds 32 `oneshot` kernel artifacts and `/opt/sparknet/roce/roce_proxy-<hash>.so` is
compiled in the container — and it serves correctly under every Phase A/B gate, including a 993K and
a 1.01M-token prefill. So B3's failure is very likely probe-specific, not lane-specific.

**recommendation:** report both probe bugs upstream (the attribute name — confirmed; the crash in the
first eager check — with the run's logs and the no-Xid finding) and treat B3 as **unproven, not
failed-transport**. It should not block the promotion by itself, but the promotion note must say the
one-shot collectives were never qualified by the standalone probe at this pin.

**c8 — the earlier +22–27 % is not established; retract the magnitude, keep the KV basis.** This
window's two samples used a client that divides by `total` (TTFT included), the 2026-12-10 Phase B
client subtracted TTFT — so the rows are not comparable, and the runner said so. The captain ran a
controlled sample on the current boot that reports **both** methods from the same requests:

| sample (drafts `30`) | boot age | method A (TTFT subtracted) | method B (total) |
|---|---|---|---|
| Phase B, boot #2 (2026-12-10) | warm | 63.05 (63.02–63.09) | ≈52.6 (derived) |
| pre-window (this window) | ~9 h | ≈65 (derived) | 54.20 (54.16–54.24) |
| post-B3 boot | +34 min | ≈44 (derived) | 36.27 (36.24–36.31) |
| current boot, controlled sample | ~1.6 h | **56.73 (53.89–59.61)** | **47.46 (44.90–50.01)** |

The two methods differ by exactly the TTFT share (0.47 s of 2.85 s ≈ 16 %), so they are reconcilable;
what is not reconcilable is the **boot-age spread: the same arm reads ≈44, ≈57 and ≈65 tok/s per
request** at 34 min, 1.6 h and 9 h of serving. The single `31`-arm sample (51.49) sits inside that
band, so the decode comparison does not survive boot-level replication. **`copy_drafts_max_drafts: 30`
stays for one reason only: the KV capacity, which is deterministic (+15.8 %, 10.39M → 12.03M tokens,
on the 1120/1126 line).** The README's +22–27 % decode claim is corrected in this commit; a decode
A/B worth trusting would need both arms sampled at the same boot age with one client (Sonar), which
is a separate experiment.

**`transfer_host` — the clear win of the window.** 1 GiB from the head: LAN 21.92 s (rank 1) /
18.97 s (rank 3) against CX7 **2.71 s / 2.69 s** — **8.1× / 7.0×**. Wired for ranks 1 and 3
(`48b43a8`), rank 2 keeps the LAN (no direct cable). Verified: the map reproduces byte-identically
from `nodes-map.py`, `doctor` is `configuration OK` on all four nodes, `render` sha is unchanged
(`e5e21eba…`), and the `build distribute` plan prints `ssh sdrew@10.10.1.2` / `…@10.10.4.4` with rank 2
by name. The 5,975 s copy leg becomes ~12 minutes at this ratio.

**two execution artifacts worth keeping:** `bin/stop.sh` reads stdin, so piping a script into it
swallows the rest of the block (the runner hit this on its first attempt); and the re-run handoff's
`sed` replaced the *relative* mount token inside the render's absolute path, producing
`…/upstream//tmp/…` (Docker then creates an empty directory) — the mount source must be replaced as a
whole token. Both are fixed in the handoff and in this entry so the next runner does not repeat them.

**state:** lane serving `spark-ds41f:1209` on `dev` @ `48b43a8` (all four nodes, clean), KV
`12,032,860 / 11.48×`, hold removed, `main` untouched, nothing promoted.

---

## 2026-12-10 (late) — upstream recheck: 18 commits past the pin, docs and experiments only

**what:** checked tags, releases, `main`, the issue tracker and the new experiment records after the
B3 window. **No new release or tag; `main` is now 18 commits past the pin (tip `bbabdbbe`), all of it
documentation and experiments — no build or serve input changed, so nothing to re-pin and no
shipping-tree fix to adopt.** Eleven of the commits are one investigation,
`experiments/2026-12-10-ripal-{copy-drafts,cold-jit,c4-verification}`.

**what the upstream records say, and what it means here:**

| upstream finding | consequence for this lane |
|---|---|
| An external site (gist, referenced by #1390) reported 1209 RealMark RIPAL decode ~30–50 % below 1126 at 77–105K context. Upstream reproduced the workload: **93.5–96.1 / 140.6–150.1 / 202.2–217.1 tok/s (C=1/2/4)**, cap 31 and cap 16 alike, and a full cold recompile read the same. | The release does not regress here; the report belongs to that site's build or host. Our own decode (~93 c1) is on the release's line. |
| **Cold JIT does not change decode** (cold-1/cold-2 vs the warm repeats are within noise). | Our c8 spread (44 at 34 min / 57 at 1.6 h / 65 at 9 h, method-corrected) is **not** a compile-state effect — it is short-burst or clock/thermal variance on our probe. Reinforces the retraction: quote no decode delta from those samples. |
| **The copy-draft cap neither changes decode nor causes corruption** (10 flags / 5 runs at 31, 6 / ~3.3 at 16; the temperature-0 flag was the model mixing task rules). | Our `copy_drafts_max_drafts: 30` is quality-neutral; it stands on the **KV capacity alone**, exactly as the README now says. |
| Upstream's lab **reproduced #1388** (the sink-quarantine crash took the engine down), and the issue now has confirmations on the released tag from several sites; fixes exist as PRs **#1389/#1392, unmerged**; **#1394** is a second crash in the same path with `prompt_logprobs` on. | The blast-radius risk in our README is real and current. Keep `prompt_logprobs`/`echo`+`logprobs` off; recovery from that crash is a restart. A future tag carrying the fix is the next re-pin candidate. |
| **#1395**: TileLang's process-based kernel preparation fails on native MoE kernels (`bits == 8 (32 vs. 8)`) and is caught into the threaded path — filed with a weight-free reproducer on 1209. | This is the cold-boot warning our gates once mistook for an error. It is upstream's bug, already handled by the fallback; record it, do not chase it. |
| **#1393**: dropping `expandable_segments` on 1209's 4 KiB shape engages the contiguous pool, costing a site ~2.2 GiB/rank of allocator slack with no speed difference. Our engine log shows the same mechanism: `Allocated exact 74.5 GiB single contiguous CUDA pool`, `torch_allocator_slack=1.24 GiB`, `free_memory=22.26 GiB`. | About half the cost here, and we have margin (the 1.01M prefill dipped to 22.2 GiB). **Candidate A/B only** — restoring `expandable_segments` for ~1 GiB — if long-context headroom ever tightens. Not adopted. |
| `main`'s docs corrected the checkpoint to `DeepSeek-V4.1-Flash-1017 @ 1bae0e10`, fixed the shape table to match `cluster.json`, updated NCCL to `v2.32.3-1`, and **now record the external four-node 4 KiB receipt this lane's shape comes from** (10.5 GiB / 16 sequences on the stock 4 KiB kernel). | Our shape is now upstream-documented as the external receipt, not just a site invention. The vendored copy is the tag's (pre-correction); cite `main`'s `memory-profiles.md` when that matters. |

**decisions:** no re-pin, no vendored-tree change; keep `copy_drafts_max_drafts: 30` (KV basis);
keep `prompt_logprobs` off the endpoint; #1393 as a deferred A/B; and watch the next tag — it is the
natural carrier for the #1388 quarantine fix, which is the one open upstream defect that can take
this lane down.

**files:** `README.md` (drift row, the #1388 row, new #1395/#1393 rows), `upstream/VENDORED-AT.md`
§Upstream drift, this entry.

---

## Open items — the live list (updated 2026-12-31)

This is the **durable** list; nothing in it blocks the lane. Dated entries below are the
receipts. The tables under "Historical snapshot" are the 2026-12-09 state carried forward; the
current state is the table immediately below.

| item | state | consequence |
|---|---|---|
| **serving** | last recorded live state: `spark-ds41f:1221-sparknet-stability` on all four nodes, shape `tp4-ring`, deployed from `dev @ e403037` during the validation window. The promotion is merged to `main` (`0350850`, filtered export of `dev@fa51825`); this review did not re-sync or inspect the nodes. Pin `spark-ds41f-1221` @ `4167330a5e`; the 1221 release plus site-temporary SparkNet 0006/0007/0010 (issue #1490). Rollback images `spark-ds41f:1221` and `spark-ds41f:1214` remain on every node | after the merge, re-sync each node to `main`; flip `IMAGE`/labels (+ restart) to roll back |
| **1221 re-vendor** | vendored 2026-12-23, built and serving; qualified `tp4-ring` (32 seqs, 16.5 GiB KV / 17.71×, 1221's own benchmark suites). Details and receipts in the 2026-12-23/24 entries | supersedes 1214; 1214 was the rollback until the patched image took over |
| **temporary SparkNet series** | `experiments/2026-12-24-site-sparknet-stability/` (0006/0007/0010; patch_count 8, sparknet tree `4e83dcdd…`). Candidate-90 carries the same SparkNet 12-patch series (patch head `ee0e701e2f21`), and open issue #1516 reports the same stall signature on candidate-90 r10h | keep the series; watch for a **promoted** `spark-ds41f-*` release carrying #1490, then remove the site folder and restore the 1221 manifest/lock/labels |
| **F1 — delete `tp4-ring-4k` rollback** | open; the retained `tp4-ring-4k` needs `SHAPE_UNQUALIFIED=1` | delete after a settled healthy period on 64 KiB `tp4-ring` (post-promotion) |
| **F3 — promotion** | **merged 2026-12-31**: `main` is `0350850`, the filtered export of `dev@fa51825` (tree `2f2e9c1…`, parent `898354c`); the 2026-12-24 exit-criteria receipts were not re-verified by this review | complete; node re-sync is a separate step |
| **R2 `site.json` `set{}` migration** | available at this pin, deferred by choice | recipe-only change: move `master_addr`, `home`, `deployment.*` and socket names into `set{}`, then point the drift check at the resolved config |
| **R1 un-vendor upstream subdir** | deferred | revisit only alongside a planned redeploy |
| **H2 GPU clock cap / H3 `iommu.passthrough=1`** | H2 unproven (no A/B); H3 applied, unmeasured | H2: A/B against stock or narrow range. H3: one boot-`=0` / boot-`=1` A/B; both need a maintenance window, schedule after promotion |
| **branch split** | `main` = filtered export (recipe + `upstream/` + `site/fabric/` + proxy); `research.md` and `site/bench/**` are **dev-only** | the divergence table in `README.md` ships on both branches; the receipts behind it exist only on `dev` |

### Historical snapshot — recipe state at 2026-12-09

| item | state | consequence |
|---|---|---|
| **1209 re-vendor** | **built, synced and serving on `dev`** (`spark-ds41f:1209`, image `b5dab2dd78…`, all four nodes, `dev` @ `48b43a8`). Phase A gates A1–A11 all pass, including a **1,012,108-token prefill the engine survived** (TTFT 143.9 s, `MemAvailable` min 22,219 MB). Phase B adopted `copy_drafts_max_drafts: 30` on the **KV capacity** (+15.8 %, 10,394,503 → 12,032,860 tokens / 9.91× → 11.48×; the decode claim is retracted — 44–65 tok/s per request across boot ages). `transfer_host` measured **8.1× / 7.0×** over CX7 and wired for ranks 1 and 3. **B3 remains unproven:** the corrected probe (attribute-name fix confirmed) clears the transport gate and compiles the one-shot kernels, then all four ranks die in the first eager check with `CUDA_ERROR_LAUNCH_FAILED` and **no Xid on any node** | `main` untouched, nothing promoted. **O5 is prepared and delegated** (`dev-tools/handoffs/HANDOFF-ds41f-1209-o5-request-error-20261210.md`): carry upstream PR #1389 so a `SinkOutcome.CORRUPTED` request fails retryably instead of killing rank 0, rebuild as `spark-ds41f:1209-o5`, validate with a CPU-only before/after test, then restart. After O5: promotion (owner), the node re-sync, and optionally the B3 `--lengths 64` diagnostic |
| **1126 re-vendor** | superseded by 1209 without ever being built | nothing to do; 1209 replaces it, and the 1120 image stays as the rollback |
| **`host.home` → `$HOME`** (setting 1) | **adopted 2026-12-06** (`6371047`), still the pin's value at 1209 | nothing left to verify statically; the next boot exercises it |
| **`site.json` `set{}` migration** (R2) | **available at 1209, deferred by choice** — doing it in the same change as an engine re-base would put two variables in flight, and `bin/start.sh`'s drift check reads `cluster.json` directly | a recipe-only change of its own: move `master_addr`, `home`, `deployment.*` and the socket names into `set{}`, then point the drift check at the resolved configuration |
| branch split | `main` = filtered export (recipe + `upstream/` + `site/fabric/` + proxy); `research.md` and `site/bench/**` are **dev-only** | the divergence table in `README.md` ships on both branches; the receipts behind it exist only on `dev` |

### Outside this repo — host, owned by `ansible-sparks`

| item | state | consequence |
|---|---|---|
| **`cpu-clocks.service` boot survival** | installed 2026-11-27; the 2026-12-11/12 migration rebooted every node ~10 times, and all four come back with `performance` / 3000000 kHz / `auto_select=0` and `ExecMainStatus=0` (verified 2026-12-12). `WantedBy=multi-user.target`, `RemainAfterExit=yes`, `After=nv-cpu-governor.service`, and **no timer or CPU-cap post-boot check exists in this repo** | re-applies each boot, but nothing here reports it: the `ansible-sparks` play's `cpu-clocks` role asserts the measured cap; the play's `host-baseline` clock-sync line and the preflight 5b WARN cover **chrony/time sync**, a different failure mode. Verify the cap with `cpuinfo_avg_freq` under load, never `scaling_cur_freq` |
| `cpu-clocks.service` source of truth | unit file and playbook live in `ansible-sparks` (`roles/cpu-clocks/templates/`, `roles/nvidia-gpu/templates/`); installed on all four | a reimage restores both with one playbook run (H1/H2 do not depend on the Wi-Fi flag); the management link needs the separate per-node `-e wifi_provision=true` step — see `FROM-ZERO.md` §1 steps 0–1b |
| GPU lock changed `-lgc 250,2100` → `250,2000` | live on all four, undocumented in this repo | every number since 2026-11-28 is at ~1976 MHz, not ~2073; the pre-cap `2026-11-22` receipt is reference-only |
| 64 KiB kernel + memory-saver | **complete on all four, 2026-12-11/12**: kernel pair installed, `kho=off`, driver 580.178.04, swap/policy, MOK enrolled, saver `0.4.1` loaded (packing `Y`); the lane serves `tp4-ring` and the 2026-12-12 receipt reads 16,126,901 tokens (15.38×) | fan control stays off (EC `0x03000d07` refuses floor writes); open items F1 (delete the `tp4-ring-4k` rollback after a soak) and F3 (promotion). See the 2026-12-11/12 entries |
| 8 other `doctor --live` WARNs | NVMe APST, NVMe coalescing, wifi-off, desktop services, DRM modeset, UEFI order ×2, fragmentation | all pre-existing and deliberate; do not `nmcli radio wifi off` (the mgmt network **is** `wlP9s9`) |

### Upstream faults and reports — current

| fault | state | what we do about it |
|---|---|---|
| **#1490 — silent tp4-ring DirectMesh hang** | **closed upstream 2026-12-24**, fixed in the `candidate-89` pre-release by SparkNet #15 (honor `SPARKNET_ROCE_TIMEOUT_MS`), #16 (bounded ring4 relay wait under host wake) and the failed-worker wait release. This lane carries those three patches as the site-temporary series on 1221. Candidate-90 carries the same SparkNet series. **Open #1516** reports the signature recurred on candidate-90 r10h twice on 2026-12-26/27 (first report retracted as a health-check restart; second confirmed after pausing the probe). No promoted release carries the fixes | keep the temp series; do not treat candidate-90 as a fix before a promoted release and validation; remove the temp series when a promoted release carries it; see the 2026-12-24, 2026-12-25 and 2026-12-31 entries |
| **#1470 / #1474 — RoCE rank-0 fail-stop** | PRs **merged upstream after the 1221 pin** (`a943de2c`, `f16bf8ad`) but not in a release. Deaths #3–#5 (2026-12-23) match this family | 1221 ships `SPARKNET_ROCE_TIMEOUT_MS=60000`; next re-vendor material, no action now |
| **#1526 — MHC grid-barrier counter wrap** | **open PR**, not merged as of 2026-12-31: the 32-bit monotonic counter in `tl_mhc_grid_barrier_seq` wraps after ~1.34M decode steps at hidden size 5120; a reporter reproduced the hang on 1221 as well | do not hand-carry; watch merge/release. A restart resets the counter if this signature appears |
| **#1525 — runaway guard false positives** | **open**: 64 similar rows in a single tool argument trip `tool_arg_ngram_repetition` on 1221, candidate-89 and candidate-90 | no fix yet; long repetitive tool arguments can be stopped by the guard |
| **#1356 — short prompt-logprobs request beside live decodes** | **closed 2026-12-14**: fixed in 1209 (`be8ec8de`) and the candidate-82 follow-up, shipped in 1214 | no open action |
| **#1036 — XID 43 engine deaths** | **closed 2026-12-14**: the Engram row-gather deadlock was fixed in 1209 (`e8dfb805`), shipped in 1214; Xid 43 alone does not identify the failing wait | no open action |
| **#1492 / #1496 / #1499 / #1498** | still open (TinyERC3 `ultra` sink corruption; 1214 renderer; tp4-ring secondary-graph padding; weightless/lite proposal) | `ultra` stays refused (optional LoRA dir absent); the rest are watch items |

### Engine-side, not started

| item | why it is still here |
|---|---|
| **NCCL proxy thread** — `VLLM::Worker` at ~99 % of a core, `ncclProxyProgress` → `this_thread::yield()` | the largest remaining prize (`sparknet-proxy` was only ~55 % and is now parked). Needs a patch inside the in-image NCCL build plus a rebuild, with NCCL-init-hang as the failure mode. A separate decision |
| energy per token | computable now from the committed receipts' `completion_tokens` plus the plug data; never computed. The forum quotes −9…−13 %; we only have watts |
| S1-b landed +6.3 W above the accepted 361.92 W point | the shipped boot measured 368.21 W — below the 379–383 W control band but above the point reading. Records "below the band", not "−19.6 W reproduced". Resolving costs an off-arm run; not worth it |
| `3a+3b` non-additivity (−10.8 W vs −19.6 W for 3b alone) | unexplained. Arm 4 (1000/2000) is what ships, so it is not in the delivered path. Worth noting if the power ever looks wrong |
| E-core pinning of `VLLM::EngineCore` (`taskset -a -p -c 0-4,10-14`) | never tried on this lane. Cheap, revertible; jetspark measured −30 % when the *whole* process moved and "no cost" for the narrow variant, so it needs its own measurement |
| `shm_broadcast` WFE (the original forum handoff's item A) | probably never: already bounded by site patch 0821's 2 ms window and absent from `perf` |
| our own qualified shape | none; promoting a run into `upstream/manifests/suites/` would drop `--unqualified-shape` |

### Watch items

| item | action |
|---|---|
| upstream `christopherowen/spark-ds41f` | deploy only promoted `spark-ds41f-*` tags. **Pin is `spark-ds41f-1221`** (`4167330a5e`, unchanged); no newer promoted release as of 2026-12-31. Pre-release `candidate-90` is now tagged and frozen (`c8d4602d` → `408d19a2`, published 2026-12-25 17:38Z); its own release notes say 1221 remains the promoted recipe. Candidate-91/92 exist only on experiment branches (site reports #1540/#1552). The three #1490 patches stay site-temporary; #1516 reports the signature recurred on candidate-90 r10h. If a promoted release lands, prefer re-vendor over promoting the temp series — check `releases/`, tags, #1490 and #1516 before flip-back |
| upstream `main` | ahead of pin by **297** commits at `1809f381` (swept 2026-12-31): since the 12-25 sweep — candidate-90 merge/tag/frozen manifest, PR #1503 (`5da4b65d`, `56e00e12`: prepare nodes by NVIDIA driver and move the memory saver to 0.4.2; the qualified kernel/driver are unchanged and our 580.178.04/0.4.1 host is unaffected), docs/inspiration-watchlist/community-page posts. No serving change; no vendor action while the temp-patched 1221 serves |
| issues **#1490/#1516**, **#1526**, **#1525** | #1490 closed in candidate-89, but **#1516 open** reports the same stall on candidate-90 r10h (one occurrence retracted, one confirmed). **#1526 open PR** fixes a 32-bit MHC barrier-counter wrap after ~1.34M decode steps; the reporter reproduced the hang on 1221 — watch, do not hand-carry. **#1525 open** false-positive runaway-guard stops legitimate repetitive tool arguments on 1221/candidate-89/90. Older #1356/#1036 closed (fixed in 1209/1214); #1470/#1474 merged on main but unreleased. Re-read before any boot, bench or endpoint-probe window |
| **adaptive verification and quality** (forum #257, 2026-12-08) | a reporter's sampler-policy ablation on the `candidate-78`-era candidate lifts a 43-question GPQA subset when adaptive verification is off; the owner's answer (#259) is that the flag is meant to be distribution-preserving, so that is not an intended trade, and he is investigating. Our `tp4-ring-4k` inherits the base shape's `adaptive_verification_c1_concave` and `copy_drafts_max_drafts: 31` (both new at 1209), so re-run the quality probe at the cut-over and A/B `enable_adaptive_verification` if the lift reproduces |
| 1209's own quality evidence | wide determinism bit-identical to 1120 and 1126 (0 token diffs, 0 logprob diffs; golden hashes `18d61961`/`d6568649`/`0a2dacdd`/`12fd8257`) and `tool_gate` 80/80 strict PASS on `tp4-ring` — that is the baseline this lane's cut-over gates must match, not beat |
| forum `t384438` | 401 posts (highest #405), last activity 2027-01-01 00:00Z; new #400–405 are workload/cost discussion and a TP2 compact Rust API-server suggestion — no action for our stock TP4 lane. Read before any re-pin; external receipts and next-release announcements appear there |
| HF checkpoint `…-1214` | `main` head is `1589ebaa` "Update README.md (#17)" (2026-12-14) against our pinned `8108c1f4` ("Release DeepSeek-V4.1-Flash-1214"); the README-only delta is why the model block pins the revision. Checked 2026-12-31 — no movement, no newer checkpoint in the family, nothing to do |

---

## 2026-12-10 — Phase A + B run on `dev`: the #1391 A/B landed, and one gate could not be run

**what:** the gates handoff (`HANDOFF-ds41f-1209-gates-and-promotion-20261210.md`) was executed in one
run by the agent holding the window (`~/spark-hold.json` holder `agent-lead-ds41f-1209-gates-20261210`,
removed at the end). Phase A ran against the boot already serving; Phase B took four boots. The full
record is `dev-tools/handoffs/REPORT-ds41f-1209-gates-and-ab-20261210.md`. **Phase C was not touched**:
no flip-back, no promotion, nothing pushed to `main`, nothing committed on a node.

**measured before/after:** the `copy_drafts_max_drafts: 30` block on `shapes.tp4-ring-4k` (commit
`31dc04e`, applier knob `RECIPE_COPY_DRAFTS` default-unset in `ad46f23`) took on boot #2 and moved the
KV line from **10,394,503 tokens / 9.91×** to **12,032,860 / 11.48×** — **+15.77 %**, and within **830
tokens (0.007 %)** of the 1120/1126 reference line, so #1391's padding is gone at this pin. Post-warm
decode did not regress: c1 **92.96 → 92.96 tok/s**, c8 per-request **51.5 → 63.05 tok/s** (+22.4 %), c8
aggregate **≈343 → ≈434 tok/s** (+26.6 %), c8 median TTFT **0.448 → 0.331 s**. Steady `MemAvailable`
head 22.2 GiB before / 22.2 GiB min during the 1.01 M-token prefill / 22.7 GiB after; workers
23.9–24.4 GiB; swap unused; zero real-OOM phrases, zero Traceback/EngineDeadError/msgspec, zero Xid
13/43/79/119 on all four. **Decision: keep 30** — capacity reproduces and the discriminator cell moved in
the favourable direction. Ready times per boot: +83.9 s (Phase A's warm boot), **+317.1 s** (the A/B boot,
JIT recompile of the affected kernels), +83.2 s (B2 idempotence, KV line identical, no container left),
+81.7 s (hand-back). #1384 stands (a `thinking_token_budget: 50` call spent 17,746 reasoning tokens);
#1387 stands (structured median TTFT 0.457 s vs plain 0.213 s = 2.14×); A5 answered #1366 correctly
without looping to the cap; A10 completed at **1,012,108 prompt tokens**, TTFT **143.9 s**, engine alive
after — it did not die at any token count.

**gotchas:** B3 could not be executed under this run's rules — `bin/spark topology probe` takes no
`--apply` at this pin (only `-h`, `--master-port`, `node`), so the model-free ring check can only be run
by executing its rendered `docker run` on each node, and it needs all four ranks up at once. The gid gate
PASSes from the head; G5/G9 stay unanswered for good until the owner runs the probe or names an allowed
path. Second: `site-values.py` is not idempotent when re-run on an already-applied tree — it appends its
site note to `shapes.tp4-ring.notes` a second time (caught and reverted before committing); verified in a
scratch run that, with `RECIPE_DEPLOY_BRANCH=dev RECIPE_COPY_DRAFTS=30`, it otherwise reproduces the
committed block byte for byte. Third: the TileLang "process-based prepare fell back to threads" line is a
designed fallback — one match in the cold-compile capture, none on any warm boot in this run; recorded,
not chased.

**files:** `dev-tools/handoffs/REPORT-ds41f-1209-gates-and-ab-20261210.md`,
`dev-tools/vendor/appliers/site-values.py`, `upstream/config/cluster.json`, this entry. The lane is
handed back serving from `dev` @ `31dc04e` on all four nodes.

**review of that run (captain, 2026-12-10):** the A/B holds up on the raw samples, not just the
medians — the before arm's eight c8 samples range 50.51–51.82 tok/s and the after arm's eight
63.02–63.09, i.e. **non-overlapping distributions with ~22 % between the nearest edges**; the KV
gain is deterministic (12,032,860 vs 10,394,503 tokens is the block-stride arithmetic, not a
measurement noise question). Two caveats recorded rather than argued away: it is **one boot per
arm** (no repeat arm), and boot #2 was a JIT-recompile boot whose "warm" sample was taken sooner
after ready than boot #1's 62-minute sample — both biases run *against* the after arm, so the
direction is safe but the exact magnitude deserves a repeat when convenient. Verified
independently: live KV line `12,032,860 tokens (11.48×)`, engine argv `"copy_drafts_max_drafts":30`,
`kv_cache_memory_bytes 11274289152`, all four nodes `dev` @ `31dc04e`, image `spark-ds41f:1209`,
0 Traceback/EngineDeadError/msgspec, 0 Xid. `site-values.py` is now **idempotent** (the site note
is appended only once; verified by running the applier twice on a fresh extraction — the result is
still byte-identical to the committed tree), and `VENDORED-AT.md` plus the vendor README record
that this tree is reproduced with `RECIPE_DEPLOY_BRANCH=dev RECIPE_COPY_DRAFTS=30`. Open: B3 (the
model-free probe needs an allowed `docker run` path — `topology probe` has no `--apply` at this
pin), the flip-back + promotion, and an optional repeat of the c8 arm.

---

## 2026-12-10 — O5: carry upstream PR #1389 so a corrupted request fails instead of killing rank 0

**what:** site patch **O5** (the fifth) — PR #1389 applied verbatim to `packages/spark_ds41/`:
`_quarantine_corrupted_sink_outputs` now stores a `RequestError(code="numerical_corruption", …,
retryable=True)` in `grammar_compile_error_reqs` instead of the bare f-string, plus the PR's
msgpack round-trip assertions in `tests/v1/worker/test_blast_radius.py`. Both post-images hash to
the PR's own blobs (`d0aaeebc3`, `7f6bdd2ef`), so this is the PR as filed, not a paraphrase. The
fix exists **only as that unmerged PR**: `main` carries no `packages/` change, so re-pinning could
not have picked it up. Commit `0aa36fc`; no promotion.

**evidence it was not active before O5:** the running image is the release build — its
`spark_ds41.tree` label is `f35e4da7…`, which is the pre-O5 tree; in that file the assignment was the
bare f-string and `RequestError` appeared 0 times (checked in the live container 2026-12-10, and again
in the vendored tree before this commit). Upstream's own lab plus several sites reproduce the crash on
the released tag (#1388), so the exposure is live on this lane: one `SinkOutcome.CORRUPTED` request
would take rank 0 — and the cluster — down.

**validation plan** (`dev-tools/handoffs/HANDOFF-ds41f-1209-o5-request-error-20261210.md`): derive the
new `spark_ds41` tree on a Linux node (`tree_digest` hashes `str(relative)`, so a Windows run gives a
different value), pin it in `upstreams.lock.json` + `config/cluster.json` + `site/lane.env`, build
`spark-ds41f:1209-o5`, prove the fix CPU-only — the **old** image must fail the PR's assertion and the
new one must pass — then the only lane-down part: stop, sync, start, KV line must stay
12,032,860 / 11.48×, health + spot gates. `build prepare` must not rewrite the lock: if it does, the
derived value was wrong.

**retirement:** O5 retires at the next re-pin that carries #1389 upstream — then the local edit is
replaced by the tag pin per upstream's change discipline (do not carry both). Until then it is a
load-bearing site patch and must be re-applied on every re-vendor.

**measured:** `dev-tools/handoffs/REPORT-ds41f-1209-o5-20261210.md`. The CPU-only A/B read **fail then
pass**: `1 failed, 5 deselected in 4.93s` on `spark-ds41f:1209` (the stored value is the bare str, so the
PR's `isinstance(req_err, RequestError)` fails) and `1 passed, 5 deselected in 4.92s` on
`spark-ds41f:1209-o5`; the source probe reads False then True. The tree the build produced is
`326e9d8cba909f2475201d11ed59583ac1a78d11b42384bc8815e32bfde55a64`, `build prepare` left the lock
untouched, doctor OK, and the restart kept the KV line at **12,032,860 / 11.48×** with health 200, 0
Traceback/EngineDeadError/msgspec and 0 Xid on all four. Two things worth keeping: `build image --apply`
refuses a host with a serving container (`require_idle_build_host`), so the lane had to be down before it
— the handoff's Phase 3 order assumed otherwise — and rank 2 has no `transfer_host`, so its image copy
took 5,614 s over the wireless mgmt link against 171 s / 135 s for ranks 1 and 3 on CX7. Lane serving
`spark-ds41f:1209-o5` on `dev` @ `bafbab6`, hold removed, nothing promoted.

**files:** `dev-tools/handoffs/REPORT-ds41f-1209-o5-20261210.md`,
`upstream/packages/spark_ds41/{spark_ds41/scheduler/mixin.py,tests/v1/worker/test_blast_radius.py}`,
`upstream/upstreams.lock.json`, `upstream/config/cluster.json`, `site/lane.env`, this entry.

**review of that run (captain, 2026-12-11):** verified independently rather than taken on
trust — our two patched files hash to the PR's own blobs (`d0aaeebc…`, `7f6bdd2ef…`), so they are
the PR as filed; `tree_digest(packages/spark_ds41)` on the head equals both the lock's
`expected_tree` and the config's label (`326e9d8c…`, MATCH); and the A/B was re-run from scratch:
`spark-ds41f:1209` → probe `False` / pytest **FAILED**, `spark-ds41f:1209-o5` → probe `True` /
pytest **1 passed**. The lane is on `-o5` with the KV line unchanged, 0 errors and 0 Xid. Two doc
gaps in that run were fixed here: `site/lane.env` still listed the **old** `spark_ds41.tree`
(`f35e4da7…`) while the image and config carried `326e9d8c…`, and the recipe README still said
"four site patches" / `spark-ds41f:1209` — it now documents O5, the five-change site layer, the
`-o5` image as the running one with `:1209` as rollback, and the client-visible semantics (a
request returning `numerical_corruption` + retryable is the fix working). `AGENTS.md` now says five
site patches and names the validation-window exception to the `main` branch rule. Also recorded
from the run: **`transfer_host` paid off 33×** — the CX7 legs copied the image in **171 s / 135 s**
against the previous 767 / 691 s, while rank 2 (no direct CX7 path) stayed at 5,614 s (was 5,975).
Rank 2 is now the whole distribution cost; a relay through rank 1 or a second path would be the
next idea, and it is not needed often enough to chase now.

---

## Template for the next entry

```markdown
## YYYY-MM-DD — <what changed>
**what:** …
**measured before/after:** … (numbers, and how they were measured)
**gotchas:** …
**files:** …
```

---

## 2026-12-11 — host baseline → the upstream kernel pair; lane PARKED on the 4 KiB fallback (MOK enrollment pending)

**what:** the one-shot host migration (work order `dev-tools/handoffs/HANDOFF-20261211-host-baseline-64k.md`,
run ledger `dev-tools/handoffs/RUN-20261211-host-baseline-64k.state.md` — the full step-by-step
receipts live there) moved all four nodes onto the kernel pair upstream qualifies `tp4-ring` on:

| item | before (2026-12-10) | after (2026-12-11) |
|---|---|---|
| DGX OS OTA meta | 26.04.1 (×2) / 26.09.2 (×2) | **26.09.2 uniform, held**, full-upgrade applied (415–472 pkgs/node, 0 removals) |
| BIOS / EC / SoC / PD | 0ACUM018 ×2 / 0ACUM027 ×2, EC `0x03000508`, SoC `0x02009b0b`, PD `0x00000516` | **`5.36_0ACUM028` / `0x03000d07` / `0x02009e0f` / `0x00000519` uniform** (fwupd capsules; udisks2 had to be unmasked for staging) |
| CX7 NIC firmware | 28.45.4028 | **28.50.1002 on all four** (6d90 caught up after the 2026-12-11 record; verified 2026-12-12) |
| kernel | `6.17.0-1032-nvidia` (4 KiB), pinned + held | **`7.0.0-1019-nvidia-64k` installed + GRUB-pinned** (5 pkgs @ `7.0.0-1019.19~24.04.2`, modules pkg `+2` resync), retained fallback `7.0.0-1019-nvidia` (4 KiB) installed, 23 holds |
| driver | 580.173.02 | **`580.178.04`** — exact Canonical build `580.178.04-0ubuntu0.24.04.1` (13 arm64 debs from Launchpad prerelease-drivers builds 33482155/33482154: the live pockets superseded it with 580.196.07 and the archive's `+2` modules package strictly bounds `nvidia-kernel-common-580 == 580.178.04`; the CUDA repo's `-1ubuntu1` build fails that bound) |
| time sync | systemd-timesyncd (arms the kernel's RTC write — the EC latch cause) | **chrony without `rtcsync`** (`configure-time-sync`, all four) |
| swap / memory policy | `/swap.img` 16G | `/swap-64k.img` 16G (64 KiB header) + `/swap.img` `noauto`; `spark-ds41f-kernel-memory.service` active; THP `never`; `min_free_kbytes` 45166 — verified on the 64 KiB boot before parking |
| kho | absent | **`kho=off` on every `/proc/cmdline`** via `nvidia-spark-grub-kho` (the KHO root cause fixed; measured below) |
| boot-log reserved | 6,324,652K ≈ 6.03 GiB (6.17-4k) | **4,129,792K ≈ 3.94 GiB on 7.0-64k+`kho=off`** — the feared 15.33 GiB reservation never appears; the fallback boot reads 6,329,200K ≈ 6.03 GiB, same as 6.17 |

**E/F blocked by Secure Boot (owner decision 2026-12-11):** the fan-control and memory-saver DKMS
modules need the signing key enrolled at a firmware console; the owner had no keyboard/monitor
attached, so the run **parked**: keys staged (`mokutil --list-new` on all four, password
`Ds41f-64k-MOK-20261211` in the ledger), fan control installed to the staging point (nothing
registered in DKMS), **memory saver not installed**, `host.fan_control` stays `false`, and the
lane serves the **retained fallback kernel with the repointed `tp4-ring-4k` shape** (GRUB pin →
`7.0.0-1019-nvidia`; the shape's kernel was repointed from the retired 6.17 at `2628b2e`).
`cluster start` keeps `--unqualified-shape` (`SHAPE_UNQUALIFIED=1`).

**measured before/after (same shape `tp4-ring-4k`, same image `1209-o5`, same bench; host is the
only variable — 6.17-4k → 7.0-4k+`kho=off`):** baseline = the 2026-11-22 `bench --full` receipt
(research.md above; no fan control in either run — measured on NVIDIA's curve). After = `bench`
`20261211T134306Z` (quality+decode) and `bench --full --prefill-sizes 32768,…,1048576`
`20261211T135458Z`, ≥30 min warm, engine at rest:

| point | 2026-11-22 (6.17-4k) | 2026-12-11 (7.0-4k) | Δ |
|---|---|---|---|
| quality | 5/5 | **5/5** | — |
| prose-c1 | 76.0 ±3.8 | **81.0 ±2.2** | +6.6 % |
| prose-c2 | 129.3 ±3.5 | **149.6 ±1.9** | +15.7 % |
| prose-c4 | 236.6 ±3.4 | 254.4 ±21.3 | +7.5 % |
| prose-c8 | 372.5 ±4.4 | **445.7 ±1.3** | +19.7 % |
| prose-c16 | 559.0 ±3.2 | **643.3 ±10.5** | +15.1 % |
| code-c1 | 97.8 ±0.7 | 92.4 ±31.6 (n=4, one wild sample) | noise |
| code-c2 / c4 / c8 | — | 186.9 / 320.6 / 510.1 (±≤2.3 %) | no baseline row |
| code-c16 | 726.9 ±0.6 | 710.2 ±20.4 | −2.3 %, wide CI |
| prefill 131072 | 7708.5 ±0.4 | **8001.5 ±1.75 %** | **+3.8 %** |
| prefill 32K / 262K / 524K | — | 7845.8 / 7916.8 / 7789.9 | no baseline row |
| prefill 1M | — | **median 7522.0** (mean polluted by a prefix-cached sample; TTFT median 135.2 s) | first 1M-row on this lane |
| min MemAvailable | 22.2 GiB (through a 1M prefill, 1209 cut-over) | **20.85–23.33 GiB, swap growth 0.0 GiB** | same band |

KV capacity on boot: **12,032,860 tokens / 11.48×** — identical to the pre-migration lane
(the shape did not change; upstream's `tp4-ring` reference is 6,512,700 at the 16,384 budget and
does not apply until the flip). RDMA on the new kernel: `gate-gid-slot.sh` PASS (one IPv4 RoCE v2
GID per routed PF, all nodes), `ib_write_bw` at 4096 B: head↔6d14 **93.9/95.3 Gb/s**, head↔6d24
**100.5/95.0 Gb/s** (both directions). `doctor --live`: "configuration OK; live cluster matches
with 8 warnings" — no kernel findings, no `nodes differ`, no saver error (recommendations only).
`site/fabric/preflight.sh` passes with the new host-baseline gate; `CONTRACT_DIGEST`
`ebb97333…` unchanged. Start: API ready at **+69.4 s** (warm JIT caches are host bind-mounts —
the kernel change cost no cold compile). 0 NCCL WARN / Xid / ibv_reg_mr lines on all four.
Proxy on `:4000` restarted with `BACKEND_MODEL=deepseek-v41-flash` (it had been left down after
the lane stop; 200 + `spark-llm`).

**gotchas:**
- **The work order's A3 ordering bug:** it holds `dgx-spark-ota-update-meta` only *after*
  `full-upgrade`, which had already moved it to 26.09.3 on the first node — hold **before** the
  upgrade (fixed in the ledger; all four uniform at 26.09.2).
- **A fallback boot needs `linux-modules-nvidia-580-open-7.0.0-1019-nvidia`** — the work order's
  C3 installs only the fallback image, so the first fallback boot had no NVIDIA driver at all.
  Installed + held on all four (`8228a95`).
- **The first 64 KiB boot silently reformats `/swap.img` with a 64 KiB swap header** (writer not
  identified: no unit/init/cron references mkswap; journal silent; mtime = that boot on all four).
  On a fallback boot the memory service then fails and **no swap is active**; repair with
  `sudo mkswap /swap.img && sudo systemctl start spark-ds41f-kernel-memory.service`. Harmless on
  64 KiB boots. Also: `mkswap` on an *active* swapfile silently fails — deactivate first.
- fwupd's capsule staging needs `udisks2` (masked by headless hardening): unmask → stage →
  re-mask before the flashing reboot.
- `fwupdmgr` applied the head's PD capsule only on a second boot (ESRT took EC+SoC first).

**decisions recorded:** D5 ("4 KiB because the host is pinned to 6.17") is **retired** — the
reason was the KHO root cause, fixed by `kho=off`; the hosts now run upstream's kernel pair and
the 4 KiB shape survives only as the MOK-parked rollback. **Open item F1:** delete the
`tp4-ring-4k` shape + applier branch once 64 KiB has served validated and healthy for a settled
period. **F2:** re-open `copy_drafts_max_drafts` only if the post-flip `tp4-ring` capacity is
materially below upstream's 6,512,700 (D7: no site mitigation on the qualified shape).

**to finish the migration (owner: enroll MOK at 4 consoles — Enroll MOK → Continue → Yes →
`Ds41f-64k-MOK-20261211` → Reboot):** re-run `sudo scripts/install-fan-control` (completes the
module + service; then `host.fan_control` → `true` in the applier, regenerate), then
`sudo scripts/install-memory-saver` (packing `Y`, CUDA validation per node), repoint GRUB to the
64 KiB entry, regenerate with `RECIPE_SHAPE` unset (`tp4-ring`), set `SHAPE="tp4-ring"` +
`SHAPE_UNQUALIFIED=0`, restart, bench — that bench is what D4/D7 have been waiting for.

**files:** `dev-tools/handoffs/RUN-20261211-host-baseline-64k.state.md` (the run ledger; every
step's raw output), `dev-tools/vendor/appliers/site-values.py` (env-driven shape), `site/lane.env`,
`site/fabric/scripts/node/bootstrap/versions.env`, `site/fabric/preflight.sh`,
`site/fabric/scripts/node/host/{kernel-align-64k,driver-align-178,hold-existing}.sh`,
`site/FROM-ZERO.md`, `README.md`, `upstream/VENDORED-AT.md`, `AGENTS.md`, `upstream/host/kernel-memory/`
(closure gap), bench receipts `upstream/results/private/bench/20261211T{134306Z,135458Z}/`;
dev HEAD `8388b3f` at the time of writing.
#### 2026-12-12 — latch cleared by AC walk; `tp4-ring` QUALIFIED BENCH (receipt `20261212T041511Z`)

The §5.2 escalation cleared exactly as documented: a brief AC interruption per node (~22:37, all
four power-cycled within 10 s) restored **1969–1989 MHz / 40–43 W under load** on every node
(P8 idle 208–253 MHz is normal). Lane restarted on the qualified shape: API ready **+73.2 s**;
`doctor --live`: **configuration OK** (no clock error, no kernel/saver findings, no nodes differ);
transport **0 warnings**; KV **16,126,901 tokens / 15.38×** (16.5 GiB, 32 seqs); `:8000`/`:4000`
200; preflight green, `CONTRACT_DIGEST` unchanged; boot-log reserved **3.94 GiB** on all four
(`kho=off` — the 15.33 GiB hazard never appeared); serving-idle `free -g` available 15–17 GiB.

**Qualifying bench** (`--full --prefill-sizes 32768…1048576`, ≥30 min warm, 2 h28 m incl. no-fan
cooling waits; NVIDIA's curve — F4 caveat):

| point | 4 KiB history (11-22, 16 seqs) | **tp4-ring 64k (12-12, 32 seqs)** | Δ |
|---|---|---|---|
| quality | 5/5 | **5/5** | — |
| prose-c1 | 76.0 | **81.4** | +7.1 % |
| prose-c2 / c4 / c8 | 129.3 / 236.6 / 372.5 | **150.5 / 271.1 / 442.2** | +16 / +15 / +19 % |
| prose-c16 | 559.0 | **666.1** | +19.2 % |
| prose-c32 | — (16 seqs max) | **753.5** | new |
| code-c1 / c16 | 97.8 / 726.9 | **101.8 / 760.5** | +4 / +4.6 % |
| code-c32 | — | **851.1** | new |
| prefill 32K / 131K / 262K / 524K | — / 7708.5 / — / — | **7989.4 / 8085.2 / 8052.2 / 7921.0** | 131K **+4.9 %** |
| prefill 1M | — | **7635.3** | first row |
| admission | — | ok, 0 preemptions | — |
| min MemAvailable | 22.2 GiB | **12.41–14.91 GiB, swap 0.0** | smaller headroom (16.5 GiB pool + 32 seqs) |

**D7/F2 settled:** upstream's 6,512,700-token reference line was 1025-era two-chunk accounting;
1209's engine reads **16,126,901 (15.38×)** on this shape — 2.5× the reference, materially HIGHER,
so the `copy_drafts_max_drafts` question is closed (upstream's `31` inherited verbatim).

**F1 stays open** (delete `tp4-ring-4k` only after a settled healthy period — one boot is not that).
**F3:** the 1209 validation-window gates are now green on `dev`; promotion (flip-back to `main` +
PR) is the owner's move per AGENTS.md.

#### 2026-12-12 — upstream check: no working fan-floor driver exists for EC 0x03000d07 yet

Checked `christopherowen/dgx-spark-fan-control` for d07 support (the EC-gate refusal recorded above):

- **Issue [#6](https://github.com/christopherowen/dgx-spark-fan-control/issues/6)** (open, 0 comments): our exact failure — probe `-EBADMSG`/`-EIO` on EC `0x03000d07`, driver validated against EC 3.5.8. Maintainer has not engaged.
- **PR [#5](https://github.com/christopherowen/dgx-spark-fan-control/pull/5)** `fix/ec-firmware-0x03000d07` (open, +186/−29, conflicts with main): accepts both observed capability profiles (d07 reports a symmetric **975–4350 RPM** range; the driver pinned 1260–9000/1890–13500). An independent user (stefanomaxenti, 2026-12-08) tested its head on P4242/0x03000d07/7.0.0-1025: **probe binds, telemetry works — but floor WRITES fail** (`set-state 1` → EREMOTEIO, then −121 until reboot). *"Floor writes appear unsupported on this firmware."*
- **PR [#4](https://github.com/christopherowen/dgx-spark-fan-control/pull/4)** (open, transport-discovery rework) does not change the write path.
- main (6de7583, Dec 2) ships the probe-failure logging and platform match, not d07 support. No release since 0.1.5.

**Conclusion: the fan floor is unavailable on this EC firmware today, by firmware design** — the d07 EC took over fan management itself (the BIOS maps levels to 975 + 33.75 × level RPM targets; owners report the same on the forums), and the driver's floor-write interface is not answered. A bind-only driver adds telemetry without the floor's function. **`host.fan_control: false` is therefore not a waiting state — it is the correct state for this EC revision.** Practical consequences: (a) all benches run on NVIDIA's curve — internally comparable with each other, not with fan-curve references (F4 durable); (b) thermals are fine regardless — qualifying bench peaked at GPU 64 °C / board 67.8 °C, 30 °C under limit. **Watch:** issue #6 / PRs #5, #4 for a working write path, and any NVIDIA EC firmware that restores it. Re-test only then; do not patch the refusal out (EC-mailbox writes over an out-of-spec interface are the latch-investigation territory).

#### 2026-12-12 — H1/H2/H3 boot-survival verification (the top standing risk, retired)

The migration's ~10 reboots per node (kernel swaps, capsule flashes, full AC power cycles) were
the first real test of the `ansible-sparks` thermal/scheduling settings. All three survived on all
four nodes: `cpu-clocks.service` active with the P-core cap at 3.0 GHz; `nvidia-gpu-clocks.service`
applied `-lgc 250,2000` at boot (journal `22:37:38`, SUCCESS) and matmul probes read ≤2000 MHz;
`iommu.passthrough=1` on every cmdline and all four CX7 PFs report `identity`. H2 readback caveat: `nvidia-smi
--query-gpu=clocks.max.sm` reports the hardware 3003 MHz even with the lock applied and re-applied
by root on driver 580.178.04 — verify the lock via the journal plus a load probe, not `max.sm`.
README's stale "top standing risk" paragraph replaced with this evidence. H1/H2 are versioned in
`ansible-sparks` and restored by its play; H3 is this repo's `zz-tp4-perf.cfg`/`tp4-iommu.sh`.
`site/fabric/preflight.sh` 5b/5c now warns if the time-sync or IOMMU state drifts; `tp4-iommu.sh
--status` remains the authoritative H3 check. A reimage still needs the explicit play and
host-script steps in `FROM-ZERO.md` §1–§2.

#### 2026-12-13 — recipe README rewritten to the served state (the review's documentation gate)

The README now describes the lane as it runs and nothing else. Removed: the "parked on the 4 KiB
fallback" framing, the divergence rows that no longer differ (`host.home`, `NCCL_IB_GID_INDEX`, the
allocator override, the sparknet idle-parking knobs, the container cpuset, `NCCL_LL128_BUFFSIZE`),
the retired S1 patch, the 1209 release changelog with its issue table, "Three earlier claims that
were wrong", and the 2026-12-06 branch-reorg narrative (its live outcomes are already the R1–R4
rows and the branch paragraph under *Starting and stopping*). Added: a contents table with working
anchors, an *Upstream status* section carrying only the three open upstream faults that change how
the lane is operated (#1036, #1356/#1394, #1388/#1389/#1392), and a two-column layout for the
divergence tables — the four-column form (with a verdict column whose every row said "Keep")
overflowed GitHub's content width. *Troubleshooting* replaces "Things that bite".

Counts re-derived from the pin by blob hash, not by prose: the bare clone at
`.research/ds41f-1209/upstream.git` at `dd884172` against `git ls-files -s`. Result **1,093 tracked
files, 1,090 from the pin, 1,084 byte-identical, 6 edited, 3 added** — the sixth edited file is
`upstreams.lock.json`, which O5 re-derives for the patched `spark_ds41` tree and which both the old
README and `VENDORED-AT.md` had left out of their counts. `config/cluster.json` differs from the
release's own profile (`releases/spark-ds41f-1209/cluster.json`) in **36 leaf values**: 13 changed,
13 added (the `tp4-ring-4k` block plus `host.fan_control`), 10 removed (the `glp` block plus
`upstreams_config`). This supersedes the "32 leaf values" figure.


## 2026-12-15 — re-vendor to `spark-ds41f-1214` (tree + docs on branch `dsv41-1214`; nothing built, nothing downloaded, no node touched)

**what:** moved the pin from `spark-ds41f-1209` (`dd884172`) to **`spark-ds41f-1214`**
(`585cf27c`, annotated tag, released 2026-12-14 16:02Z), replaced `upstream/` with the 1214
closure, re-applied the site layer (O1–O4; **O5 retired**), updated `site/lane.env`, the recipe
`README.md`, `site/FROM-ZERO.md` and `upstream/VENDORED-AT.md`. Everything is on the topic branch
**`dsv41-1214`** off `dev`. The lane itself is untouched: the nodes still serve `spark-ds41f:1209-o5`
on 1209 and the tree has not been built or synced.

**why:** 1214 is the release for the new checkpoint `deepseek-ai/DeepSeek-V4.1-Flash-1214`
(`8108c1f477ea`, HF lastModified 2026-12-14, ≈510 GB). Beyond the weights it carries the fix that
makes the switch safe: **checkpoint-fingerprinted Engram packs (#1407)**. 1017 and 1214 share
Engram tensor shapes and byte lengths, so the legacy name+size check silently reused 1017's packed
tables — the forum author's own caveat (#284) and the release notes agree that a bare weight swap
needs a cache purge. 1214 additionally brings tokenizer/prompt-encoding parity for 8 visual/GUI
grounding control tokens (`0009`), vLLM `0.35`, CUDA `13.5.79`, typed `ced`/`l2_prefetch`/
`scheduler`/`sink` blocks, and PR #1389 merged. It is a **checkpoint release without benches**
(author's words on the thread: "shadow release… no benches"); every shape still names its 1209
reference.

**tree check (blob hashes, not prose):** bare clone `.research/re-vendor-1214/upstream.git` at
`585cf27c`, `closure/extract.py` with the four 1209 suites → **1,109 files** from the pin, 130
executables (same census as 1209). After the site layer: **1,112 tracked, 1,109 from the pin,
1,106 byte-identical, 3 edited** (`config/cluster.json`, `spark_ds41f/config.py`,
`spark_ds41f/cluster.py`), **3 added** (`config/nodes-ring4.json`, `config/site.json`, this
record's `VENDORED-AT.md`). CR scan: only the pin's own bytes (two PNGs + four `.csv` audit files).
Modes: `git add` on Windows recorded 100644, but the old index preserved the executable paths with
`core.filemode=false`; the 130 `100755` entries were diffed against the extractor's census and
match exactly.

**config delta vs the release profile** (`releases/spark-ds41f-1214/cluster.json`): **13 leaf
values** — 10 changed (deployment path/repository/branch, `distributed.*`, the three socket
interfaces, served name, shape note), 2 added (`host.fan_control: false`, `deployment.branch`),
1 removed (`upstreams_config`). `glp` is absent upstream at 1214 too, so that row retires.
Note: 1214's base `tp4-ring` now ships `speculative.copy_drafts_max_drafts: 30`, the value our
`tp4-ring-4k` rollback already used; #1391's KV padding is moot on both shapes, and the served
`tp4-ring` KV capacity should be re-measured rather than compared with the 1209 receipt.

**verification (static + WSL, nothing on the cluster):** appliers ran their own asserts; the CLI
imports `fcntl`, so `verify-vendor.sh` ran under WSL from a stand-in repo: **`doctor` =
configuration OK**, `render spark-0f0b` shows `spark-ds41f:1214`, the weights path
`/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214/snapshots/8108c1f4…` and
`--served-model-name deepseek-v41-flash`; the start plan reads `image spark-ds41f:1214`, shape
unchanged (`tp4-ring`, qualified via the 1209 suite).

**weights state at the time of writing (read-only SSH):** the head node holds a **partial 57 GB**
of 1214 under the HF **`main`** revision `1589ebaad…` (8 `.incomplete` files); the three workers
have none. HF `main` differs from the pinned `8108c1f4` only in `README.md`, but the model block
names the pinned snapshot, so the download must be resumed at `--revision 8108c1f4…`
(`bin/spark doctor --download` does this per node). Free disk: 953 G / 1.1 T / 1.2 T / 1.2 T.

**next (owner-run):** resume the 1214 download on all four nodes; `bin/stop.sh`; `rm -f
upstream/cache/spark-ds41f/engram-264-v1/*.packed`; `build prepare` → `build check` → `build
image` → `build distribute`; `cluster sync`; `bin/start.sh`; `doctor --live`; then bench and a
quality probe — the first 1214 numbers are ours to produce. Rollback image: `spark-ds41f:1209-o5`
with the 1209 tree (the branch keeps it reachable). **Open:** upstream's promised 1214
qualification round, a 1214 GLP vector, and F1 (delete `tp4-ring-4k` after a settled period).

## 2026-12-16 — 1214 lane up: weights in, image built, gates green

The `dsv41-1214` validation branch is now the served lane. Nodes are detached at `e25c79b`
(origin/dsv41-1214 tip) by `cluster sync`, all four hold `spark-ds41f:1214`
(sha256 `da5df4af…`), and the endpoint serves `deepseek-v41-flash` (1M ctx) on :8000.
Rollback remains `spark-ds41f:1209-o5` + the `dev` tree.

- **weights:** `doctor --download` from the head materialized the pinned `8108c1f4` snapshot on
  all four nodes — the earlier partial HF-`main` download shared its blobs, so this was instant.
- **disk (6d14 only):** the download pre-check wants ≥220 GiB free under `~/.cache`; 6d14 had
  115 GiB. Freed it by deleting `models--zai-org--GLM-5.3-Flash` (306 GiB — the **archived FP8
  GLM lane's** checkpoint, regenerable via `hf download`) → 421 GiB free. 1017 and NVFP4 caches
  untouched. Worth doing on the other three when disk pressure appears.
- **Engram packs are root-owned** (the container writes them as root): `rm` as `sdrew` fails;
  `sudo -n rm` works. Cleared 2 packs/node before the switch; after boot each rank wrote **two
  fingerprinted packs** (`engram-layer{1,14}-tp4-rank{N}-<hash>.packed`) — #1407 working as
  designed, no manual prune needed on future checkpoint switches.
- **build:** `build prepare`/`check` clean (4 tree labels match the lock); image built in
  1,036 s (lowest MemAvailable 109.2 GiB); distribute ~20 min for the three workers.
- **boot:** cold start **894 s** — TileLang compiled a 4-job wave (`gemm_mxfp8`, `rope`,
  `indexer_score`, `quarantine_with_cols`, …); caches should make the next start ~2–4 min.
  **KV capacity 18,701,429 tokens / 17.84×** at `tp4-ring` — above the 1209 receipt
  (16,126,901 / 15.38×), consistent with upstream shipping `copy_drafts_max_drafts: 30` in the
  base shape (#1391 padding gone). This is the new tp4-ring reference until the first 1214 bench.
- **gates (all green):** `/v1/models` one name, `max_model_len` 1,048,576; emoji/CJK probe
  `ok 😀 中文`, **0 × U+FFFD**; forced tool call returns `get_weather({"city":"Tokyo"})`;
  **0 NCCL WARN** on all four ranks; head log 0 ERROR/Traceback; SpecDecoding mean acceptance
  **5.62** (draft rate 97.4%) from the probe traffic.
- **not done:** no bench (30-min warm-up rule; 1214 is unbenched upstream — first numbers are
  ours), no promotion work, `main` untouched.

## 2026-12-20 — live-lane engine death: Xid 43 → CUDA 719 on shutdown; `bin/` restart cleared it

- **symptom:** clients of the stable `:4000` name saw **502 Bad Gateway** from ~23:00Z. nginx
  and the model-name-proxy were alive and merely reporting unhealthy — the backend `:8000` was
  dark. The proxy was restarted by no one and recovered on its own; its healthcheck failure was
  a symptom, not a cause.
- **root-cause chain (evidence):** head container `spark-ds41f` Exited(0) at
  2026-12-20T22:49:49Z (`OOMKilled=false`, empty error) — exit 0 is vLLM's orderly shutdown on a
  fatal engine error, not a clean stop. Engine log: an in-flight `POST /v1/chat/completions`
  from `127.0.0.1:54896` got **500** (the engine core was already dead beneath it) → uvicorn
  graceful shutdown → during teardown `model_runner.shutdown()` hit
  `torch.AcceleratorError: CUDA error: unspecified launch failure` (**719**) at
  `vllm/v1/worker/gpu/model_runner.py:3401`, "Sticky error detected" → force-kill of EngineCore
  and `VLLM::Worker_TP` → container exit → 502s.
- **Xid 43 in the kernel journal (first live-lane occurrence):**
  `Dec 20 17:49:44 spark-0f0b kernel: NVRM: Xid (PCI:000f:01:00): 43, pid=1893744,
  name=VLLM::Worker, channel 0x00000002` — node-local EST, 5 s before the container exit,
  matching the dying pid. The README watchlist row for upstream **#1036 (open)** describes the
  signature as dying *with no request-level error*; here it **did** surface with a request-level
  500, so that precondition is not required. Xid 43 is a launch fault in the dying process's GPU
  context: it killed the process but left the device clean (`nvidia-smi` after the failure:
  46 °C, persistence on, no processes) — lane restart clears it; no node reboot.
- **not involved:** workers show no ring faults in the window (spark-6d14's log since 22:40Z is
  only the sink-detector INFO line, 265 flagged rows); the O5 patch (`SinkOutcome.CORRUPTED` →
  retryable, upstream #1389) does not apply — this was a driver-level sticky error, not sink
  corruption. Teardown noise (2 leaked `psm_*` shared-memory objects, nanobind/Triton leaks) is
  the known benign residue of a force-kill. Distinct from the earlier probe-era CUDA 719 entry:
  that one had no Xid on any node and was probe-construction, not a serving fault.
- **recovery:** `bin/stop.sh` captured all four engine logs first (head **49,179 lines** — the
  Xid-43/CUDA-719 evidence — workers 1,454 each), stopped the memguards, removed the containers
  and verified absence. `site/fabric/preflight.sh`: **ALL CHECKS PASS** (kernel
  `7.0.0-1019-nvidia-64k`, page size 65536, kho=off, driver 580.178.04). `bin/start.sh`: guard
  clear, worker-first, **API ready at +77.9 s** (warm JIT caches — compiles already done),
  steady memguards on all four. Served shape `context 1,048,576, KV 16.5 GiB` — the qualified
  `tp4-ring` shape, no `--unqualified-shape` flag.
- **verification (all green):** 4 × `Up`; `/health` 200 on `:8000` and `:4000` (also 200 from
  the workstation over the LAN — the original 502 path); `/v1/models` one name `spark-llm`;
  smoke completion through the stable name echoed `你好🚀 ok` exactly, **0 × U+FFFD**. No bench
  (30-min warm-up rule).
- **watch:** #1036 stays open — if Xid 43 recurs at the next boot, escalate past lane restart
  (preserve logs, then a node reboot). Recurrence across boots would change the story from a
  one-off launch fault to a device/driver issue.
- **docs:** the repo AGENTS.md still says the lane is "PARKED on `tp4-ring-4k`" pending MOK
  enrollment — stale since the 12-16 boot: today's restart again came up on the qualified shape
  with no flag and the preflight passed the saver checks. Flag to the owner rather than edit.

## 2026-12-20 — second engine death 23:32Z: sticky 719 in TileLang `ced.copy_rows`, no Xid; head reboot recovered

- **symptom/timeline:** 502s again on the stable `:4000`, ~43 min after the death-#1 restart.
  The fresh process came up at 23:09:07Z (warm JIT caches; Engram packs
  `engram-layer{1,14}-tp4-rank2-*.packed` `reused=True`; checkpoint snapshot
  `8108c1f477ea07125394e8be834696f6f9b13cfe`; memory_breakdown rank 2: weights 73.42 GiB,
  KV 16.5 GiB). spark-6d90's only runtime line was a sink-detector INFO at 23:30:18Z (1 flagged
  row, draft zero — informational). The GPU wedged ≤ 23:31:42Z (the watchdog window that closed
  at 23:32:42 had ≤ 60 s to run); the sticky error surfaced 23:32:40Z; the fail-stop raised
  23:32:42Z; `:8000` dark → 502 on `:4000`. Process age at death: ~23.5 min.
- **root cause (verbatim chain, head capture `20261220-185750-spark-0f0b-spark-ds41f.log`
  L404–480, every frame tagged `23:32:42 [multiproc_executor.py:1360]`):** a sampling-path
  TileLang kernel launch failed —
  `spark_ds41/worker/mixin.py:1636 _roce_sample_tokens_guard` →
  `vllm/v1/worker/gpu_worker.py:1678 sample_tokens` → `torch inference_mode` →
  `vllm/v1/worker/gpu/eplb_utils.py:58 wrapper` → `model_runner.py:3010 sample_tokens` →
  `model_runner.py:2195 sample` → `spark_ds41/runner/mixin.py:2972 _spark_try_sample`
  (`tilelang_inputs.gather_hidden_rows(hidden_states, input_batch.logits_indices)`) →
  `spark_ds41/sampling/tilelang_inputs.py:923 gather_hidden_rows` →
  `spark_ds41/tilelang/ced.py:635 copy_rows`
  (`copy_rows_kernel(*copy_rows_key(dtype, tail, tail_strides, row_stride, scatter))(...)`) →
  `<unknown>, line 0, in __tvm_ffi_ced_copy_rows` →
  `/workspace/tilelang/3rdparty/tvm/src/runtime/cuda/cuda_module.cc:367
  CUDAWrappedFunc::operator()` → `tvm.error.InternalError: CUDALaunch Error:
  CUDA_ERROR_LAUNCH_FAILED`; the guard raised the fail-stop RuntimeError at
  `spark_ds41/worker/mixin.py:1641`. The sticky face: `torch.AcceleratorError: CUDA error:
  unspecified launch failure` and `Returning 719 (CUDA_ERROR_LAUNCH_FAILED) from
  cuEventSynchronize` (23:32:40Z). Propagation: EngineCore `core.py:1996` "Worker failed with
  error 'Engram…'" → APIServer `async_llm.py:1123` `EngineDeadError`. The traceback is dumped
  twice (L428–455 and L502–529).
- **no Xid anywhere:** explicit MARK_BEGIN/MARK_END kernel-journal sweep on all four nodes —
  genuinely no Xid 43 (or any Xid) for this death. Death #1 carried Xid 43 on rank 0,
  channel `0x00000002`, 5 s before its container exit. Same sticky-719 class, different face: a
  mid-serving sampling launch fault instead of a shutdown-time detection, and it recurred
  within ~45 min.
- **Engram watchdog is the secondary symptom:** the fail-stop reporter (`mixin.py:286` at
  23:32:40, `mixin.py:1640` at 23:32:42) blames the Engram readers of
  `language_model.model.layers.1.engram.embed_tokens` and `layers.14` — "the reader is failed
  on step 40, last published 39", "the GPU waited 0 us for the rows of Engram step 40", "the GPU
  is blocked before the step's Engram staging", 60.0 s timeout. Read as symptom, not cause: the
  wedged stream never reached the step's Engram staging, so the readers timed out.
- **rank captures are not uniform at death:** the fail-stop line and traceback are captured on
  the head (rank 0) and on workers rank 1 (`spark-6d14`) and rank 3 (`spark-6d24`), identical in
  form at 23:32:42Z. spark-6d90 (rank 2)'s 78-line capture ends at its 23:30:18Z sink-detector
  line with no error text — the ring went down together, but what each rank's captured log shows
  is not uniform. Verify per rank before claiming rank-wide symptoms.
- **mixed-TZ hazard:** the kernel journal is node-local EST, vLLM log tags are UTC, and
  `bin/stop.sh` capture filenames are node-local EST printed with a literal `Z` by
  `--time-style=+%Y-%m-%dT%H:%M:%SZ`. Today's captures: `20261220-180530-*` = 23:05:30Z
  (death #1), `20261220-185750-*` = 23:57:50Z (death #2). Never read capture filenames as UTC.
- **recovery ladder (executed, user-authorized):** `bin/stop.sh` captured all four engine logs
  under distinct names (the death-#1 `20261220-180530-*` set untouched); skipped a second
  `bin/`-only restart — death #2 arrived 23 min into the fresh process the previous restart
  created, so the lane-restart-only ladder had already failed once; **head-node reboot**;
  `site/fabric/preflight.sh` **ALL CHECKS PASS**; `bin/start.sh` worker-first; lane up on the
  qualified `tp4-ring` shape.
- **post-reboot gates (all green):** health battery (`Up` ranks, `/health` 200 on `:8000` and
  `:4000`, `/v1/models` one name `spark-llm`); corruption probe through `:4000`
  `model=spark-llm` echoed `你好🚀 ok` exactly, 0 × U+FFFD; forced tool call HTTP 200,
  `finish_reason:"tool_calls"`, `get_weather {"city":"Tokyo"}`, id
  `chatcmpl-tool-9d35696bafbc2c00`; GPU temps head 45 °C / spark-6d14 44 °C; serving pid
  4038157 holding 97,465 MiB. No bench (30-min warm-up rule).
- **upstream sweep — no applicable fix since the pin:** all 21 commits on `main` since pin
  `585cf27c` are site/community cosmetics (merges #1444, #1446–#1451, #1453, #1454, #1460–#1462,
  #1464, #1465); HEAD `1f9ef290` (PR #1465 merge, 2026-12-20T21:04:10Z). Zero engine commits
  touch `tilelang/ced.py`, sampling, the Engram reader or the executor.
- **#1458 (open, luckyjc, 2026-12-19 — strongest match):** same pin and checkpoint
  `8108c1f477ea…`; GB10 TP2 direct, packed Engram 264-v1, 262,144 ctx; reproducible text-only
  two-hop retrieval suite — six 16K cases HTTP 200, the first 32K case fails (step 13418 on the
  full suite, 180 retrieval-first); "GPU waited ~30,000,024 µs for Engram rows"; Xid 43 on both
  attempts; "unspecified CUDA launch failure at `expert_slots/cache.py:5169`" — a different
  failing file from our `ced.py`, so the unspecified-launch-failure surface moves between
  kernels (an async/wedged-stream surface point, not one bad kernel). Reader idle at error
  collection; the reporter flags ext4 loop-backed NVMe scratch as possibly material;
  `SPARK_DS41F_ENGRAM_IDS_TIMEOUT_MS` governs the reader-side direction. No fix.
- **#1419 (open, hama-jp, 2026-12-15):** same image/kernel/driver/checkpoint, `tp3-triangle`;
  two rank-0 stalls → Xid 43 within 7 min, long context in flight (~262K prompt, ~102K-token
  response being generated). Event 2's fail-stop line is verbatim-identical in form to ours
  (reader failed step 40, last published 39, 60.0 s gather timeout) plus "No available shared
  memory broadcast block found in 60 seconds"; Xid 43 logged AFTER the fail-stop, rank 0 only,
  channel `0x00000002` — the same channel as our death #1; workers kept running after rank-0
  exit (the #1417 pattern). Our death #2 is that event-2 pattern minus the Xid.
- **search sweep:** "unspecified launch failure" also hits #1036 (closed — 1107 Xid 43 in the
  sparse-attention indexer BF16 projection; stays the watchlist row for the Xid-carrying face),
  #1272 (open — 1120 tp3-triangle operational traps), #1337 (closed —
  `VLLM_DS41_CED_REPLAY_WINDOW` decouples CED replay from 128-row CUDA graphs; adjacent CED
  machinery, not a fix), #860 (closed, CopyDrafter). `copy_rows` has zero public hits — our
  exact failing kernel is unreported. "GPU fail-stop root cause" matches only #1419. NVIDIA
  forum pass: nothing beyond the DGX Spark/GB10 category index; the nearest adjacent report is
  an SGLang Xid 31 MMU-fault thread (different class). The vendored
  `upstream/docs/recovery.md` kernel section covers the 64 KiB kernel/KHO/RTC only — there is
  no Xid-43 or unspecified-launch-failure playbook upstream to fold in.
- **corrections to the death-#1 entry (8371dae):** its "one-off launch fault" framing and "lane
  restart clears it; no node reboot" are partially moot: the sticky-719 class recurred within
  ~45 min, without Xid, mid-serving, and a lane restart alone did not prevent it. The watch
  bullet's escalation ladder (preserve logs → node reboot) is what we executed. Read both
  deaths as two faces of one family — Xid-carrying (our death #1, #1458 both attempts, #1419
  event 2) and Xid-less (our death #2); the failing file moves (`ced.py` here,
  `expert_slots/cache.py` in #1458). #1036 stays on the watchlist for the Xid face.
- **watch:** a third face (another failing file, or Xid returning) or any post-reboot
  recurrence → escalate to a driver-level upstream report (owner approval required to file).
  Keep the request-type caveat: both deaths had a tool-shape request in flight at ~step 40 of a
  fresh process — insufficient evidence for request-type specificity (attempt 3 post-reboot
  passed the identical gate), but noted.
- **docs:** the repo AGENTS.md staleness stands confirmed: it still says the lane is "PARKED on
  `tp4-ring-4k`" with `SHAPE_UNQUALIFIED=1`, while `site/lane.env` verifiably says
  `SHAPE="tp4-ring"`, `SHAPE_UNQUALIFIED=0` (qualified shape, preflight clean, 1,048,576 ctx).
  `DEPLOY_BRANCH` (`site/lane.env` line 47) and `deployment.branch`
  (`upstream/config/cluster.json` line 218) both verifiably say `dsv41-1214` — the declared
  validation window (the lane.env lines 40–47 comment), the sanctioned exception, not drift.
  Flag both to the owner rather than edit.
- **owner decisions (2026-12-20):** the death-#2 data stays local — no comment on #1458 or
  #1419. Publishing policy, set repo-wide by the owner and simpler than any upstream rule:
  keep everything local, publish nothing; ignore upstream fork rules unless a local rule or
  the owner explicitly countermands them. The star-the-repo rule is satisfied by the owner's
  manual star (per-user state is not verifiable from here without owner credentials).

## 2026-12-23 — deaths #3 and #4: RoCE rank-0 fail-stop twice in one morning, Xid 43 on every rank; full-fleet reboot recovered; first stable cycle

Two more deaths on 2026-12-23, ~64 min apart, both showing a face this family has not shown
before: rank 0's RoCE reader fail-stop (`mixin.py:286` — the same raise site as death #2's
Engram blame, but the cause string is the RoCE reader, "saw nothing from rank N, HCA 0,
10.000 s"), bracketed by Xid 43s. Death #3 cleared with a warm boot; death #4 hit ~27 min
after the lane came back and needed the first full-fleet reboot of the family. The lane
returned clean, passed both gates, and — sampled 14:04 EST — had survived 46 min past
API-ready with zero new Xids on all four nodes, past the 27–31-minute post-bring-up window in
which every death so far has landed. First stable cycle since the deaths began.

- **death #3 — 16:19:45Z–16:20:12Z (11:19:45–11:20:12 EST):** Xid ordering spark-6d14 first
  (16:19:45Z), head 16:19:48Z; rank-0 RoCE fail-stop 16:19:54Z, seq **355700**
  (`mixin.py:286`); spark-6d90 last (16:20:12Z). A warm boot cleared it.
- **death #4 — 17:23:41Z–17:24:05Z (12:23:41–12:24:05 EST):** Xid 43 on **all four** ranks.
  Ordering spark-6d14 first again (17:23:41Z), head 17:23:44Z, spark-6d24 17:23:49Z,
  spark-6d90 last (17:24:05Z); rank-0 fail-stop 17:23:51Z, seq **6351** — "saw nothing from
  rank 2, HCA 0, 10.000 s" (`mixin.py:286`). Head container `Exited(0)` ~17:28Z. Trigger
  context: the lane had been idle since 17:21:29Z (~2 min) with the third functional probe
  (the U+FFFD recheck) in flight; process age at death ~27 min. Same request-type caveat as
  death #2: a probe in flight is not evidence of request-type specificity.
- **same fail-stop reporter, different cause string:** `mixin.py:286` is the shared raise
  site — death #2 raised there blaming Engram readers; #3/#4 raise there on the RoCE reader
  timeout. The face now matches #1419's verbatim fail-stop (minus Xid) with #1458's Xid 43s
  attached.
- **seq counters reset per boot:** 355700 vs 6351 is one boot's counter vs the next's; never
  compare RoCE seqs across deaths.
- **death-#3 open question settled — no TileLang face:** a re-grep of
  `20261223-115218-spark-0f0b-*.log` for `mixin.py:(286|719)|RoCE|copy_rows|tilelang_inputs`
  hits only the `mixin.py:286` RoCE seq-355700 lines (capture lines 23359, 23394,
  23427–23428, 23464); zero `719`/`copy_rows`/`tilelang_inputs` hits — the earlier bare-`719`
  grep had matched numerics only. Death #3 is not the sticky-719 class.
- **captures:** #3 → `20261223-115218-*`; #4 → `20261223-125146-*`, verified present for all
  four ranks (head 468 lines; workers 77 lines each — boot banner + idle lines, genuinely
  empty windows, "silent waiters"). The 0-byte spark-6d90 capture anomaly from the #3-era set
  did not recur. `docker logs --since` is unreliable on the head, so the full head log was
  pulled locally to `.research/death4-head-dockerlogs-20261223.log` (589 lines: fail-stop
  L402, traceback L403–409, shutdown L560–567, last healthy L384–386). Reminder: capture
  filenames are node-local EST with a literal "Z" — never read them as UTC.
- **evidence tension, recorded not resolved:** rank 0's timeout names rank 2 as the silent
  peer, yet spark-6d90's Xid lands last in both deaths and spark-6d14's lands first (also
  first in death #1). The capture set cannot settle which rank faulted first; record both
  observations and do not over-read the attribution string.
- **recovery #4 — full-fleet reboot:** dmesg showed Xid 43 contexts on every GPU, and death
  #2 proved sticky contexts survive warm restarts; spark-6d14 had never been rebooted across
  the whole family. Under the standing authorization ("feel free and restart/reboot anything
  you need to do to get everything healthy again"): `bin/stop.sh` first (captured
  `20261223-125146-*` before any removal), parallel `sudo -n systemctl reboot` ×4, post-boot
  verify (kernel `7.0.0-1019-nvidia-64k`, `kho=off`, driver 580.178.04, dmesg clean ×4),
  `site/fabric/preflight.sh` ALL CHECKS PASS (CONTRACT_DIGEST `ebb97333…f323`; nccl-patched
  2.30.7 SHA `8de68def…`; 23 held packages), then `bin/start.sh` — the first attempt failed
  fail-closed on a transient spark-6d90 wireless-mgmt (`wlP9s9`) SSH blip with nothing
  launched; the retry brought the lane up clean.
- **lane up (fresh state, ~13:18 EST):** containers head `b179103f…`, spark-6d14 `678dfd6c…`,
  spark-6d90 `264df3f0…`, spark-6d24 `f5f0fe58…`; warm JIT; API ready +74.1 s; memguards ×4
  live — they are **system** units (`spark-ds41f-memguard.service`, verified via
  `ps -o unit=`), so `systemctl --user is-active` misleadingly reports `inactive`;
  `:8000/health` 200, `:4000/health` 200 (proxy healthy), `/v1/models` → `spark-llm`,
  `max_model_len` 1,048,576.
- **post-recovery gates — both pass (do not re-run without a new death):** corruption probe
  ~13:27 EST via `:4000` (model `spark-llm`, "Reply with exactly: 你好 world 🚀 and nothing
  else.", max_tokens 40, temp 0) → exact `\u4f60\u597d world \U0001F680`, **0 × U+FFFD**,
  `finish_reason: stop`. Forced-tool probe ~13:29 EST (`tool_choice` → `get_weather`) →
  clean `tool_calls` args `{"city": "Paris"}`, `finish_reason: tool_calls`, empty content
  (normal for a forced call). The 502s / `http_code 000` in the 17:23–17:28Z window were the
  death itself, not gate failures.
- **first stable cycle (sampled 14:04 EST, 46 min post API-ready):** all four nodes booted
  12:57 EST (`uptime -s`), **0 Xids since boot** on every node (each kernel journal holds
  only the NVRM module-load line), memguards ×4 live, proxy + engine healthy. Deaths #3 and
  #4 both landed 27–31 min after their lane's bring-up; this cycle has passed that window
  untouched.
- **watch:** (1) mitigation menu still pending with the owner — A) watchdog/restart ladder
  (recommended), B) typed `cluster.json` `ced` replay-window shrink (weak; the env-var form
  is forbidden and the 128-token floor equals the default, so the window is raise-only),
  C) context/seq caps (weak); the dead ends stay dead (drafts-disable — gather is
  pre-drafter; engram env is detection-only; shape rollback is shape-independent). (2)
  spark-6d90's wireless mgmt NIC (`wlP9s9`) flaked twice today (post-reboot SSH blips; the
  wired `enP7s7` is still down). (3) spark-6d14 appears in all four deaths (first Xid in
  #1/#3/#4) and was rebooted for the first time today — watch whether the family recurs
  post-reboot before reading more into that.
- **docs (flag, never edit):** the repo-root AGENTS.md is stale — it says the lane is PARKED
  on `tp4-ring-4k` / `SHAPE_UNQUALIFIED=1` / 10.5 GiB KV, while `site/lane.env` verifiably
  says `SHAPE="tp4-ring"`, `SHAPE_UNQUALIFIED=0` and the live KV is 16.5 GiB; it also says
  `deployment.branch` is `main` while the declared validation window runs `dsv41-1214`
  (`site/lane.env` line 47 and `cluster.json` line 218 agree). Node checkouts sit detached
  at `e25c79b`, an older tip of `dsv41-1214` from their last `cluster sync` — newer branch
  commits are workstation-side, serving is unaffected, and node trees stay pristine.
- **upstream — nothing new since the pin:** the RoCE fail-stop face matches #1419 (verbatim
  fail-stop, minus Xid) and the Xid 43s match #1458; per the 2026-12-20 sweep the pin
  `585cf27c` (2026-12-14) has no applicable fix upstream (`main` at `1f9ef290`), and the
  RoCE-reader specifics have no public hits. Publishing policy (owner, 2026-12-20) stands:
  keep everything local, publish nothing, no comments on #1458/#1419.

## 2026-12-23 — upstream sweep after deaths #3/#4: 1221 ships the RoCE wait raise; the death
class is alive upstream; menu gains B2 (config knob) and D (re-vendor, deferred)

Follow-up sweep (~17:30 EST; blobless temp clone re-tagged through `spark-ds41f-1221`, forum
via `curl.exe` — web tools still out). Upstream moved past the 2026-12-20 baseline
(`1f9ef290`): `main` tip is now `c95561a0`, and **`spark-ds41f-1221` (candidate-87) was
promoted 2026-12-21 11:12:45 +0100** — a week after our pin. sparknet 0.6.0 → 0.9.4 per the
1221 docs row; `config/cluster.json` alone diffed 390+/118− vs the pin.

- **the knob our deaths died on was raised upstream:** pin
  `585cf27c:config/cluster.json:112` = `"SPARKNET_ROCE_TIMEOUT_MS": "10000"` — the exact
  budget deaths #3/#4 raised at ("saw nothing from rank N, HCA 0, **10.000 s**",
  `mixin.py:286`). Upstream r13z7 `00f9055e` raises it to 60000 "for multi-rank direct weight
  load skew", and **1221's main config ships 60000**
  (`spark-ds41f-1221:config/cluster.json:115`). Caveat recorded: upstream's stated rationale
  is boot-time multi-rank direct weight-load skew, not mid-serving stalls; whether a stalled
  mid-serving rank recovers in a longer window is unproven, and our deaths continued into
  Xid 43s that a longer wait may merely delay.
- **death-class convergence — upstream is actively fixing this family:** #1419 (verbatim
  fail-stop, minus Xid) is still open but two merged fixes reference it (r13z5 `1143a38b`
  "3-part Engram timeout pause"; `0420f3bb` P0/P1/P2 blockers + affinity). #1458 (Xid 43 /
  30 s GPU wait on packed Engram rows, ext4 loop-backed NVMe scratch hypothesis) stays open
  with **0 comments**, TP2-only repro. Its corroboration is forum topic 391122 (12-04,
  harald14): GB10 GPU reads of an ext4 file mapping through ATS sometimes return another
  page's bytes when the access must fault; NVIDIA's zneill confirmed the shape (only
  translation-resolving accesses are wrong; tmpfs/4 KiB folios clean; wrong pages hold bytes
  of the first page of their 64 KiB block) and said "We're going to report a bug". Relevant
  to us only if our scratch rows are ext4-file-backed MAP_SHARED reads through ATS — our
  observed face is the RoCE reader timeout, not corruption; recorded, not claimed.
- **the family is alive on 1221 itself:** forum 384438 post #382 (12-21 12:54, 19491841) —
  crash report on **spark-ds41f-1221 / tp2-direct**: "(1) TP2 RoCE collective desync +
  numerical corruption under dyn-draft7 (~100K ctx); (2) AttributeError
  sync_lite_requests_device when mixing lite + T>0", with the same 10 s-window rank-0
  RoCE-timeout signature in the body; Owen replied "checking" (#383). Open PRs continuing
  the class: **#1470** (fix `sync_lite_requests_device` + TP CPU barrier after direct weight
  load — matches #382 verbatim), **#1474** (sync TP ranks after Engram disk open), **#1466**
  (stop surviving workers after confirmed head-container failure — the response hygiene we
  do by hand), #1472 (TP3 DirectMesh Engram arena overwrite), #1483 (prefill layer-segment
  starvation), #1476 (inactive-GLP stalls). Merged r13z RoCE/Engram work: `05c1ddf7`
  (roce_wait_reduce_bf16 + preserve DirectRocePending fusion on unsteered graphs),
  `e861b18b` (gate decode_w2_1bit_roce dead-row doorbell + forward direct_roce in
  slot_cache), `1eb36182` (multi-stream disk Engram reader), `7e677527` (device-Engram
  lookback / TP2 slot_cache banded deadlock).
- **mitigation menu updated (owner pick on A/B/C still pending):**
  - **B2 (new — config-only site patch):** raise `SPARKNET_ROCE_TIMEOUT_MS` 10000→60000 in
    our vendored `upstream/config/cluster.json`, documented in `upstream/VENDORED-AT.md` like
    any site mod (config is serve-time-read; no re-vendor). This is exactly the knob
    upstream raised — upstream-aligned and cheap. Unproven for mid-serving stalls (caveat
    above), and it delays every legitimate fail-stop 6×. Medium confidence.
  - **D (new — re-vendor to spark-ds41f-1221, deferred):** carries the 60 s knob, the #1419
    timeout-pause fixes and the r13z RoCE/Engram work — but 1221 already has adverse reports
    (#382 RoCE desync + numerical corruption; #388 tp3-triangle retrieval regression vs
    candidate-86-r1), the named fix PRs (#1470/#1474) are still open, and sparknet
    0.6.0→0.9.4 is a major jump: full re-vendor review + rebuild + bench + gates, owner-run.
    Watch 1221 / wait for #1470+#1474 before considering; A remains the near-term mitigation.
  - **rejections recorded:** cherry-picking r13z commits onto the pin (the series is
    interdependent with sparknet 0.9.4 — breaks vendored-closure hygiene); immediate
    re-vendor today (unproven release with open crash reports).
- publishing policy (owner, 2026-12-20) untouched by all of this: keep everything local, no
  comments on #1458/#1419.

## 2026-12-23 — death #5: same fail-stop family (rank 0 saw nothing from rank 2, 10 s) with
simultaneous Xid 43 on all four ranks; lane stopped, captured and re-up

- **timeline:** booted 12:57 EST; death at **17:40:26–17:40:39 EST** (vLLM tags 22:40 UTC) —
  ~4h43m uptime, by far the longest survivor (#3/#4 landed 27–31 min after bring-up, so the
  family is **not** confined to the post-boot window). Detected at 17:53 by the scheduled
  spot-check: proxy :4000 → 502, engine :8000 → 000, `XIDS=1` on all four journals.
- **root cause (rank-0 log, `mixin.py:286`):** "RoCE collective on rank 0 saw nothing from
  **rank 2**, HCA 0, for 10.000 s (timeout 10 s) at sequence 741149; the GPU was stopped
  there" — identical family to #3/#4; the silent rank varies (rank 2 this time).
- **the whole ring went down together:** Xid 43 on all four GPUs within ~13 s of the
  fail-stop (0f0b/6d14/6d24 at 17:40:26, 6d90 at 17:40:39), channel `0x00000002`, pid
  `VLLM::Worker` on every node — not a head-then-workers cascade. Rank 0's container had
  already exited on its own; worker containers hung "Up" until the stop.
- **teardown (standing authorization):** `bin/stop.sh` 17:55:56 EST — captured
  `logs/20261223-175556-*` (spark-0f0b 2079 / 6d14 80 / 6d90 263 / 6d24 80 lines), delegated
  to upstream cluster stop (memguards stopped too), verified no containers remain. Node
  trees untouched. Lane re-up followed the same day.
- **menu impact:** none of A/B2/D would have *prevented* this stall; the 60 s knob (B2/D)
  would only widen the window before the same fail-stop, and whether rank 2 recovers by
  60 s is unproven. Menu and recommendation (A) stand.

## 2026-12-23 — re-vendor to spark-ds41f-1221

**Decision.** Owner directive: re-vendor to the 1221 release now. This supersedes the earlier
"immediate re-vendor rejected" note above (that note weighed the missing bench receipts; 1221
ships its own `2026-12-21-spark-ds41f-1221-tp4` suites, so the shape is bench-qualified by
upstream's own runs and this site's receipt re-measures on the first lane run — **no bench
numbers of ours in this entry; point at the suite manifests**).

**Pin.** `spark-ds41f-1221` = commit `4167330a5ed427130c5c40873842bafc83b9b189` (268 commits
over `585cf27c..4167330a5`). Tag `2c3ad0c7` is annotated but its message is EMPTY — the release
notes live in the pin commit's message (`git log -1 4167330a5`); they are also not on the
Releases API. Highlights: #1407 default, vLLM 0.35 + 44-patch series, a new `docs/love` page,
lite/ultra/draft_quantization variants, moe grid 4. Weights unchanged: the 1214 checkpoint
(`8108c1f4`) is still what serves. O5 stays retired — upstream's own since 1214; the 4 appliers
ran; never invent `packages/` edits.

**Closure.** 1,229 files from the pin; appliers edited 3 and added 2 (+1 re-vendor record =
`VENDORED-AT.md`) → 1,226 byte-identical / 1,232 tracked; 130 executables (set via
`git update-index --chmod=+x` from `executables.txt` — `core.filemode=false` on /mnt/c).
`check-pin.py` PASSED; byte-identity holds with only CR bytes differing on 4 PNGs + 4
re-rendered CSVs (`.gitattributes` `* -text` is load-bearing).

**experiments-dir fix.** The closure references patch series across directories: the vLLM
series lives in `experiments/2026-12-18-tilelang-prefill/vllm/`; TileLang is 21 = 8 local
`0014`–`0021` + 13 relative paths into
`../../2026-10-26-spark-ds41f-candidate/{1107,candidate-77,candidate-83}/tilelang/`. The extract
step needed an experiments-dir fix because series patches point outside their own directory.
Series counts are ground truth — vLLM 44, TileLang 21, sparknet 5, nccl 4; **always `cat` a
series before counting** ("20" for TileLang is wrong).

**cluster.json deltas (site layer vs the release's own profile; README carries the full 34-leaf
account):** RoCE timeout default is now 60 s (upstream adopted the knob from this lane's death-#5
menu); `glp` is re-introduced at profile level (the community
`msuiche/DeepSeek-V4.1-Flash-1214-msuiche-cyber-GLP-L40` vector) with nested `"glp": false`
flags — we keep the block absent (a divergence again); `tp4-ring-4k` is dropped from the
upstream profile and our 12-leaf rollback block re-adds it; `upstreams_config` is structurally
absent at 1221; `GID_INDEX` is a no-op via `site-values.py` L85 pop (we pin none); shapes carry
their own `copy_drafts_max_drafts` (30/30/23/15). **`cluster-diff.txt` (871 lines) is the
served-1214-vs-served-1221 diff, NOT the site-delta** — never use it as the site-delta source.

**Verify lessons (keep for the next re-vendor):**
- `verify-vendor.sh` scope-git-checks are non-idempotent — run once per tree, never re-run
  after edits.
- `doctor` has a source-manifest gap: it does not validate the cross-directory series; check
  the series manually.
- NEVER run `verify-vendor.sh` against a /mnt/c copy — DrvFs census artifacts; the census must
  run on the WSL-filesystem copy. Anything needing fcntl runs in WSL `Ubuntu`, never Windows
  Python.
- Shell-variable losses (×2) and wsl.exe quote-stripping (×3): no shell variables or `$` refs
  inside `bash -lc '…'` through pwsh→wsl.exe — literal absolute paths only.
- Appliers are two-pass and non-idempotent — they already ran for this re-vendor; never re-run.
- pycache-from-render contamination: the rendered tree picked up `.pyc` caches — strip before
  the census.
- `/tmp` is not durable (×2) — scratch only in `.research/`.
- sources = 42 at this release (a stale count said 43).

**Serving record.** `site/lane.env`: PIN `4167330a5…`, PIN_TAG `spark-ds41f-1221`, IMAGE
`spark-ds41f:1221`, benchmark_reference `2026-12-21-spark-ds41f-1221-tp4`, five EXPECTED_LABELS
(`spark_ds41` = `52cdb543…`). Rollback image `spark-ds41f:1214`. Deployment branch stays
`dsv41-1214` through validation; the flip-back to `main` happens before owner promotion. Node
deploy + bring-up + validation follow this commit.

## 2026-12-24 — spark-ds41f-1221 deployed and serving: distribute, three bring-up attempts, gate receipts

**Distribute.** Image `spark-ds41f:1221` built in 528 s (`sha256:3bf4ba85…604341`) and
SHA-verified on all four nodes. The distribute tool retired: pushes went per-leg by hand —
6d24 direct (~15 min), 6d90 via the 6d24 ProxyJump route (~9 min). Never run two bulk streams
at once; the direct-air path is dead. Lane pin `8f814dc` ("dsv41: re-vendor to
spark-ds41f-1221") pushed on `dsv41-1214`.

**WLAN ledger (mgmt NIC `wlP9s9`), the day's four flaps.** #1 ~04:56 EST transient; #2
~07:07–08:12 EST outage; #3 ~09:44Z (14:44 EST) during `cluster sync` — self-healed; #4 10:02
EST — killed attempt#2 mid-NCCL-bootstrap. Control traffic rides the mgmt WLAN; the QSFP fabric
is unaffected. **6d90 WLAN instability is a pre-existing site risk, not a re-vendor regression.**
du-probe of `/var/lib/docker` was a dead end (non-root, and bulk streaming head→6d90 direct also
dead) — the working monitor is `/proc/net/dev` RX-delta per leg.

**Ops lessons this round.** Detached remotes need full fd redirect (`nohup … < /dev/null` or the
SSH call hangs on the held tty); kill the head-side WRITER pid, never the workstation job wrapper;
the poller's `tail | grep` silently missed the readiness line — grep the whole log; nested
`docker images --format` quoting through ssh-in-ssh does not survive — avoid `--format` there;
every attempt writes a FRESH log name (`start-1221.log` is attempt#3's, never overwrite);
`/tmp` is not durable (again).

**`cluster start` does NOT auto-sync workers — standalone `cluster sync --apply` is required**
(confirmed twice now). Attempt#1 died in preflight on exactly this: worker HEADs at `e25c79b`
vs lane pin `8f814dc`; the standalone sync fixed it. Passing preflight ⇒ boot may still fail —
budget real attempts.

**Attempt#2 (failed, root-caused, clean rollback).** Preflight passed; startup memguards
pre-armed fail-closed (5 GiB / 0.25 s before launch); launch skew across ranks; the optional
LoRA TinyERC2 adapter WARN'd and was ultra-refused (expected, optional). Rank 1 (6d14)
exited(1) at 249 s. Root cause: WLAN flap #4 on 6d90 during NCCL bootstrap —
`socketProgress: Connection closed by remote peer spark-6d90-wifi`. Failure bundle:
`results/private/failed-starts/20261224T150237Z-cec2uzbn/rank-{0..3}.log` (privacy rule: share
only spark-report lines + redacted description, never raw private-log contents). Rollback was
clean; retried after the link settled.

**Attempt#3 (SUCCESS — serving).** Launched 10:35 EST (`bin/start.sh`, fresh log
`/home/sdrew/start-1221.log`). `cluster ready; memory guards are active on all nodes` at
**+1312 s (~21.9 min)** vs 1214's 894 s — the delta is first-start TileLang JIT on the fresh
1221 cache: warm index `0 fast-loaded, 281 compiled/missed in 581.46 s`. MemAvailable ~33 GiB
during JIT is normal; the 60-s `shm_broadcast` INFO is benign. Steady memguards (3 GiB / 2 s)
engaged per node after readiness. Next start fast-loads; budget the JIT wave on any fresh cache.

**Gate receipts (§E 5 — all pass; no benches, no warm-up run, per gate rules).**
- `/health` 200 on BOTH `:8000` and `:4000`; proxy `/v1/models` presents `spark-llm` first, plus
  `deepseek-v4.1-flash-lite` and two `modelperm-*` entries (observed, expected for this image).
- `max_model_len: 1048576`; **KV cache 18,568,594 tokens → 17.71x concurrency for 1M-ctx
  requests** (config 16.5 GiB; 1214 was 18,701,429 — close, expected).
- **NCCL WARN count = 0** (head container, full log). **Xid == 1×4 baseline** on all four
  nodes — every journal line is `Dec 23 17:40` (pre-existing), none today.
- **SparkNet RoCE-only communicator of ranks (0, 1, 2, 3) on ALL FOUR ranks**
  (`cuda_communicator.py:196`). Log-shape change: 1221 retires the 1214-era `RouteFinal` /
  "Connected all rings" lines; the per-rank evidence is this communicator line plus zero NCCL
  WARNs. Head `Route:` lines are vLLM API registrations, not sparknet rings — don't confuse.
- **Engram `reused=True`, `written_bytes=0`** (`engram.py:862`; ~26.2 GB per layer-pack; host
  cache `upstream/cache/spark-ds41f/engram-264-v1/`) — full reuse on second start.
- **DSpark speculator captured FULL**: dspark 26/26, context-local 96/96, context 96/96, 3.41 GiB.
- Smoke echo `你好🚀 …` → `'ok'`, **0×U+FFFD**. Forced tool call with
  `chat_template_kwargs:{"thinking":true}` → `get_weather({"city":"Tokyo"})` exactly, reasoning
  present. **SpecDecoding mean acceptance length 4.00 / 6.00 / 5.00 > 1** (draft acceptance
  63.6% / 100% / 92.3%) under the smoke load.

**Watchlist carried from this deploy.** Upstream issues #1470/#1474; check for a newer
spark-ds41f release before the next window; forum thread `t384438`. Root `AGENTS.md` is stale
(its parked-shape/rollback-kernel paragraphs no longer describe the deployed 1221 state) —
flagged to the owner; agents never self-edit it.

## 2026-12-24 — docs: root AGENTS.md reconciled to the 1221 lane (owner-authorized); star request closed; README re-validated; upstream stability sweep (248 commits)

Docs-only round — the lane kept serving `spark-ds41f:1221` (attempt #3) throughout; no bench, no
promote, no re-vendor, no cluster action. Committed on `dsv41-1214`.

### The star request, closed for good
The recurring "would you like to star christopherowen/spark-ds41f" never came from this repo's
own rules: it is the vendored upstream's agent guide (`upstream/AGENTS.md`, "Working in a fork
or clone" → "Star the repository" — the same guide that holds the unreleased-work bench and
send-improvements-back requests). DSH re-injects that guide whenever a session works under
`upstream/`, so it re-arms every session and every re-vendor. The owner has starred the
repository: **request permanently closed — never offer again on any lane task.** Recorded here
and as a line in the root `AGENTS.md` do/don't list. The vendored `upstream/AGENTS.md` itself is
untouched (editing it would break the byte-identity census).

### Root AGENTS.md — updated with the owner's authorization
The standing "agents never self-edit it" stance from this morning's deploy entry is superseded
by the owner's explicit request. The file is identical on both branches; the edit lands on
`dsv41-1214` and reaches `main` via the next owner-run promotion.

- Lane table: weights `DeepSeek-V4.1-Flash-1017 @ 1bae0e10` → `DeepSeek-V4.1-Flash-1214 @
  8108c1f4`; context/KV cell now reads serving `tp4-ring` (32 seqs / 16.5 GiB) with
  `tp4-ring-4k` as the retained rollback; pinned tag named (`spark-ds41f-1221`).
- Invariants: the "PARKED on the rollback / MOK enrolment pending / needs
  `--unqualified-shape`" block replaced with the live state (MOK enrolled, memory saver + fan
  control load, `SHAPE_UNQUALIFIED=0`, no flag; the rollback needs `SHAPE_UNQUALIFIED=1` and
  the flag returns). Kept: the kernel-trial parenthetical and "6.17.0-1032-nvidia pin retired
  2026-12-11".
- Site-patch bullet: "five site patches (O1–O4 plus O5)" → O1–O4 plus the `config/cluster.json`
  site rewrite; O5 merged upstream at 1214 and retired (all five tree labels are upstream
  digests); rollback image corrected `spark-ds41f:1209` → `spark-ds41f:1214`.
- Failure modes: the two "while parked" rows reworded — the shape-refusal row now names the only
  legitimate flag path (`SHAPE=tp4-ring-4k` + `SHAPE_UNQUALIFIED=1`), and the 4096-pages row no
  longer calls the fallback kernel "correct".
- Untouched: one-lane guard, teardown rule, never-push-`main`, owner-run promotion,
  flip-back-before-promote, whitelist and deployment-facts sections, the other failure-mode
  rows, archived-lane NCCL artifacts, topology tables.

### Recipe README — re-validated against `site/lane.env` + `upstream/VENDORED-AT.md`; no edit needed
Every checked fact agrees: pin `spark-ds41f-1221` @ `4167330a5e`; model
`DeepSeek-V4.1-Flash-1214` @ `8108c1f477ea`; `SHAPE=tp4-ring`, `SHAPE_UNQUALIFIED=0`; image
`spark-ds41f:1221`; `DEPLOY_BRANCH=dsv41-1214` with flip-back-before-promote; patch counts vLLM
44 / TileLang 21 / NCCL 4 / sparknet 5; `tp4-ring` `benchmark_reference` → the 1221 suites. The
census line ("the three edited and three added files", 1,226 byte-identical → 1,232 tracked)
reconciles with VENDORED-AT's "edits 3 of them and adds 2": the third edit is the
`config/cluster.json` site rewrite and the third added file is `VENDORED-AT.md` itself — the
O-table alone (2 edited + 2 added) is not the full census. The suspected 2+2-vs-3+3 discrepancy
was arithmetic, not an error; the line is correct as written.

### Upstream stability sweep — pin `4167330a5` → `c815a3bf`, 248 commits (ahead_by 248, behind_by 0)
- A dedicated 1221-stabilization program exists upstream: vLLM series locks 0045–0047
  (`4ccaf92b`, `6488cb90`), stabilization profiles + the two-boot TP4 qualification plan
  (`81493613`), a patch-validation plan (`507161ce`); TP sync fixes after direct load
  (`f861eceb` #1470, `a2365da8` #1474 — both closed post-pin).
- A dense crash-adjacent fix run lands exactly where our deaths came from: the
  allocator/prefill-pause family (`9ca19383`, `ae48823b`, `d235a2bc`, `c0a679cf`, `6c8f641c`);
  KV/io_uring (`b28b26f6`, `0873c54f`, `61b5a04b`, `c9a9571d`, `16670a09`, `800bf6f4`,
  `62019f0c`, `4d4aa402`); streams/sockets (`715ad984`, `a7caf913`, `48ef4fab`, `5d3e0bfe`,
  `a82b5c9e`); prefill/KV ordering (`cfe9fddc`, `7e3c9067`, `e592eb21`, `bc340d9b`+`73a1d889`,
  `ee5224a7`/`719f2734`/`4db0b67a`, `0fef6683`, `f27a89b1`/`1e3b567c` — NaN logits now raise,
  sinks rejected; `21ef6d1c` TileLang ThreadSync #5371); and a long cluster start/teardown
  robustness line (`39adacab` survive dropped SSH, `53b123d6`, `0cd57fb5` roll back touched
  nodes, `1b73e58c`, `ea80144c` one op per node, `f37e5be4`, `cf300386`, `505d9b24`,
  `75c9d8be`, `c3ac1e21`, `9a689b28` `doctor --live`, `837be779` orphaned ranks, `ce4af661`,
  `6ba4cfe9`, `1b59e513`, `05ad29d0`).
- The rest is feature/consolidation work, not stability: "only way" simplifications, switch/env
  cleanup, pipeline-parallel removal, NVMe persistence, >262K deep-prompt pacing, SavedEnds
  cached prompts, tokenizer subchunking, site API key, route removals, a train fix, the
  candidate-88/89 perf line, docs/community.
- Reading: the RoCE rank-0 fail-stop family (deaths #3–#5) matches the post-pin fix volume; our
  pin predates most of it. No newer tag exists. **Next re-vendor material — no action now**; the
  lane stays pinned and stable.

## 2026-12-24 — death #6: 1221 DirectMesh ring4 relay wake bug + ignored 60 s timeout; candidate-89's SparkNet 0006/0007/0010 adopted temporarily

**What happened.** The lane came up from `dev @ 3937d2c` at 13:59 EST (containers started
18:59:08–09Z; API-ready ~19:02Z). At **19:17:05Z** the last request completed (`Running: 0`).
Ten seconds later ranks 0, 1 and 3 logged
`[sparknet-mesh rank=N] op=2 seq=17230 failed: roce_mesh_allgather_ring timeout seq=17230
done=0/0 cw=1 ccw=1`; rank 2 logged at **19:17:53Z**
`[sparknet-mesh rank=2] op=1 seq=17231 failed: roce_mesh flag wait timeout seq=17231`. From
19:18:05Z to 19:32:05Z EngineCore printed `No available shared memory broadcast block found in 60
seconds` once a minute, then raised `TimeoutError: RPC call to execute_model timed out`; APIServer
raised `EngineDeadError`; the head container exited 0 at **19:32:07Z**, the three worker containers
exited 1 at **19:32:36–37Z** after `headless_watchdog`'s 30 s grace ("Rank-0 RPC XPUB stayed
disconnected for 30.0s; exiting orphaned --headless worker"). Uptime ~33 min. **No Xid** on any
node since the 2026-12-23 17:40 set (each `journalctl -k -b` holds only that pre-existing line),
no OOM (`OOMKilled=false`, no kernel OOM line) and no NCCL WARN. This is a new face of the
family: no fail-stop raise and no Xid — just the sparknet-mesh timeout, then a 15-minute silent
hang into the shm_broadcast timeout.

**Root cause — upstream issue #1490, fixed in candidate-89.** Upstream issue
[#1490](https://github.com/christopherowen/spark-ds41f/issues/1490) was opened 2026-12-24 02:03Z
with exactly this face (silent `Worker_TP0`, `shm_broadcast` dequeue `TimeoutError`, no Xid) and
closed 11:56Z as fixed in the `candidate-89` pre-release; the comment names SparkNet
[dgx-spark-networking#15](https://github.com/christopherowen/dgx-spark-networking/pull/15) and
[#16](https://github.com/christopherowen/dgx-spark-networking/pull/16). #15:
`DirectMesh.__init__` defaulted `timeout_ms` to the literal 10 000 and
`SparknetOneShotAllReduce` never passed `self._runtime.timeout_ms`, so
`SPARKNET_ROCE_TIMEOUT_MS=60000` was ignored on that path — our failure lands exactly 10 s after
the last step (19:17:05 → 19:17:15). #16: with `SPARKNET_ROCE_HOST_WAKE=1` (our config), the ring4
relay parked on an untimed futex; a neighbour's hop-1 relay descriptor arrives as an RDMA write
with no local post or CQ event, so a relay that parked before a late rank posted never woke, the
opposite rank never received that rank's data, and the allgather timed out. The long hang is the
separate DirectMesh worker-failure bug: on failure only that operation's done word was set, so
the GPU waits of the operations queued behind it never ended and the EngineCore step hung until
its 900 s `execute_model` RPC timeout. `seq` 17230/17231 is per-boot — never compare it across
deaths.

**Evidence.** Full logs were pulled at 14:44 EST, before touching the containers, to
`.research/death6-{spark-0f0b,spark-6d14,spark-6d90,spark-6d24}-dockerlogs-20261224-144411.log`
(head 717 lines; workers 115/116/116) plus nodeinfo files; `docker logs --timestamps` confirmed
the 19:17:15Z sparknet-mesh line. **The teardown capture lost stderr:** `bin/stop.sh`'s
`logs/20261224-145259-*` has 613 head lines and no `sparknet-mesh` line because `run_on` discards
ssh's stderr, so only container stdout was captured. Fixed `bin/stop.sh` this round to run the
remote `docker logs <ctn> 2>&1` (container stderr merged on the remote side); a pre-teardown
`docker logs --timestamps … 2>&1` copy remains the rule when the signature is stderr-only.

**Upstream sweep.** `main` is still `c815a3bf` — the 248 commits from pin `4167330a5` are the
ones already swept at 12:44 EST (`.research/upstream-post-pin.txt`); no new commits since. The
only post-pin artifact is the `candidate-89` pre-release (tag `8c6383c8`, frozen manifest
`manifests/frozen/candidate-89.json`, published 11:54Z): vLLM 44→58 patches, TileLang 21→23,
SparkNet 5→12 (v0.9.4 + 0001..0012 via
`experiments/2026-12-23-no-default-off/sparknet/series`), `packages/spark_ds41`
`52cdb543…`→`981a142e…`; image `spark-ds41f:exp-candidate-88-performance-r9e`; profile
`experiments/2026-12-22-candidate-88-performance/tp4.json`. No new official
`spark-ds41f-*` release followed 1221 (GitHub `latest` is 1214).

**Temporary adoption (owner directive: anything that helps until officially released).** Take
only the three SparkNet patches from candidate-89 that address #1490, on the pinned 1221 series:

- **0006** (`a82b5c9e`, dgx-spark-networking#15) — honor `SPARKNET_ROCE_TIMEOUT_MS` in DirectMesh
  and the vLLM adapter.
- **0007** (`5d3e0bfe`, #16) — bound the ring4 DirectMesh relay's idle wait under host wake.
- **0010** (`719f2734`) — release every GPU wait when the DirectMesh worker fails (C hunk kept;
  the two test hunks are omitted because they depend on the skipped 0008/0009 tests).

Site series `experiments/2026-12-24-site-sparknet-stability/sparknet/series` includes the 1221
five plus these three. `patch_count` 8, `patchset_sha256`
`62858431e4728575f4052690e09098fd7c15cb91341b8e588db5cfd961fbc5b8`, `patch_head`
`6bde8c24685b9faff90ac072bd548c76bca4bf27`, `expected_tree`
`4e83dcdd5ba23938f4c57791447257a20ed16a16` — derived with `build prepare --only sparknet --lock`
in a WSL copy, then re-verified on the head node (`build prepare --only sparknet`). The active
source manifest and root `upstreams.lock.json` sparknet records point at it; the other four
source trees and labels are untouched. New image tag **`spark-ds41f:1221-sparknet-stability`**
(sha256 `4bbe1a9023d53d71e05ec8d6a8e1c68be70300112224c8b91b999f225d1bc96d`, 29.3 GB), built on
the head with `build image --apply` in **28 s** (cached layers) and labels verified:
`sparknet.tree=4e83dcdd…`, the other four labels 1221's own. `spark-ds41f:1221` and `:1214`
remain on every node as rollbacks. **Not taken:** candidate-89's SparkNet 0008/0009/0011/0012
(split-gather chunk overlap, sliced send, routing-setting vote, switch removal — none is #1490)
and the candidate-88 vLLM/TileLang/spark_ds41/package jump; that full re-vendor belongs to a
promoted release. No bench (bring-up gate rules). Docs updated: README (image, counts, #1490),
VENDORED-AT.md (temporary site patch, patch counts), `site/lane.env` (image + sparknet label).

**Bring-up and receipts (same day).** `dev @ e403037` pulled on all four nodes; `site/fabric/preflight.sh`
ALL CHECKS PASS (`CONTRACT_DIGEST ebb97333…f323`); guard clear; no hold. `bin/start.sh` launched the
lane at 20:38:13Z: **API ready at +86.1s**, cluster ready +86.3s, steady memguards active on all
four nodes. All four nodes carry the same image digest
`sha256:4bbe1a9023d53d71e05ec8d6a8e1c68be70300112224c8b91b999f225d1bc96d` — distributed leg by
leg (6d14 direct ended 15:10:32 EST, 6d24 direct 15:21:25, 6d90 via 6d24 ProxyJump 15:36:44;
~10–11 min per leg). Container labels: `sparknet.tree=4e83dcdd…`, `sparknet.patch-head=6bde8c24…`;
the other four tree labels are 1221's own; the image is `spark-ds41f:1221-sparknet-stability`.
**Functional gates (no bench):** `:8000/health` and `:4000/health` both 200; proxy
`/v1/models` = `spark-llm` + `deepseek-v4.1-flash-lite`, `max_model_len` 1,048,576; KV cache
18,568,594 tokens / 17.71× (same as the 1221 bring-up); **0 `NCCL WARN`** in all four logs; Xid
count 1×4 is the pre-existing 2026-12-23 17:40 set, none new; **0 `sparknet-mesh` /
`No available shared memory` lines** in the boot logs. Corruption probe via :4000 returned
`你好 world 🚀` exactly, 0×U+FFFD, `finish_reason: stop`; forced tool call returned
`get_weather({"city": "Paris"})` (`tool_calls`, finish stop). The optional TinyERC2 LoRA
directory is still absent (same WARN as the earlier start; flash/lite serve, ultra refused).

**Soak sample (21:22Z, 44 min after container start).** Past the 33-minute death window and the
18-minute stall: all four containers up, steady memguards active, `:8000` and `:4000` `/health`
200. The two bring-up probes plus five follow-up chats (one 140-token answer, `finish_reason:
stop`) all returned 200; 0 `sparknet-mesh`, `shm-timeout` or `NCCL WARN` lines in any of the
four logs; Xid count 1×4 is the pre-existing 2026-12-23 17:40 set. Lane left serving.

**Watch:** `candidate-89` is a pre-release; the three SparkNet patches are a site-temporary
adoption. Remove the site series and return `IMAGE`/labels to the official release when a
promoted `spark-ds41f-*` release carries them (check `releases/`, the tag list and #1490).

## 2026-12-24 — validation-window exit criteria; stop.sh timestamps; read-only health probe; live open-items list refreshed

**State.** Lane serves `spark-ds41f:1221-sparknet-stability` on all four nodes, shape `tp4-ring`,
deployed from `dev @ e403037` (`3040c62` and `03acb27` are receipts only). The nodes are in a
declared validation window; before the window can close, commit the flip-back
(`DEPLOY_BRANCH`/`deployment.branch` → `main`) and run `dev-tools/promote-to-prod.sh` (owner-run
PR → `main`).

**Exit criteria (all required before flip-back/promotion).**
1. **Soak:** ≥8 h continuous serving under realistic load (agent-shaped requests plus periodic
   small chats), past the 33-min death window and the 4 h 43 m worst case of the RoCE family (#5).
2. **Clean logs:** 0 `sparknet-mesh`, 0 `No available shared memory broadcast` / `shm-timeout`,
   0 `NCCL WARN`, 0 `EngineDeadError` in all four container logs, and no kernel Xid beyond the
   pre-existing 1×4 (2026-12-23 17:40 set).
3. **Health:** four containers up, steady memguards, `:8000/health` and `:4000/health` 200 at the
   end of the soak.
4. **Bench:** one qualified `tp4-ring` bench receipt on `spark-ds41f:1221-sparknet-stability`
   (not run yet — bring-up rules).
5. **Patch behavior receipt:** the `0007` `simulate` tests and a release-waits check for `0010`
   run against the patched tree (pending; needs no image change).
6. **No newer release supersedes it:** check `releases/`, tags and #1490; if a promoted release
   carries the fixes, re-vendor instead of promoting the temp series.

**Rollback.** Patch-introduced regression (throughput/latency/relay CPU): flip `IMAGE`/labels
back to `spark-ds41f:1221` + restart (re-exposes #1490). #1490 recurs or worse:
`spark-ds41f:1214` (pre-DirectMesh rollback). Both images stay on all four nodes.

**Done this round (dev-only; no container restart, no node changes).**
- `bin/stop.sh` log capture now runs `docker logs --timestamps $ctn 2>&1` remotely, so the
  teardown artifact carries the timeline; keep a manual pre-teardown copy only when container
  state (not just logs) must be inspected.
- `dev-tools/health-probe.sh` — read-only probe on the head: container state per node, local
  `:8000`/`:4000` `/health`, container-log crash/hang signatures, kernel Xid count vs baseline
  (`XID_BASELINE`, default 1). Exit 0 healthy / 1 unhealthy / 2 unreachable. Not on the prod
  whitelist.
- `research.md` live open-items list refreshed to the patched 1221 state; 2026-12-09 tables kept
  as the historical snapshot.

---

## 2026-12-25 — full recipe update pass (dev only, no re-vendor): pin stays `spark-ds41f-1221`, temp SparkNet series stays, `candidate-90` in flight

**Scope and result.** Full update pass for the lane — forum, upstream repo (tags, releases, `main`,
issues/PRs, SparkNet), HF checkpoint, host baseline — with no node, container or image action.
**Nothing is vendored or adopted this round**: the newest official tag is still
`spark-ds41f-1221` (`4167330a5e`, unchanged), no promoted release carries the #1490 SparkNet
fixes, so the site-temporary series `experiments/2026-12-24-site-sparknet-stability/` (0006/0007/
0010) and `IMAGE=spark-ds41f:1221-sparknet-stability` stay exactly as deployed from
`dev @ e403037`. The vendored tree, site edits O1–O4, `config/cluster.json`, `site/lane.env`, the
image and both READMEs are untouched by this pass.

**Upstream tags / releases.** Tags unchanged: newest `spark-ds41f-1221`; newest GitHub release
`candidate-89` (pre-release, published 2026-12-24T11:54Z, tag `8c6383c8`); GitHub `latest` is
still `spark-ds41f-1214`. `manifests/frozen/` still ends at `candidate-89.json` (tp4/tp4-switched/
tp3-switched/tp6-switched/tp2-switched/tp1 `verified=true`, the rest `verified=false`; issue #1495
adds an external tp3-triangle PASS + soak). No `candidate-90` tag, release or frozen manifest.

**Upstream `main`.** `c815a3bf` → **`cac4a5fc`** (2026-12-25T14:40Z); ahead of the pin by **249**
commits. The 5 commits since the 12-24 sweep are non-serving: `8c8493ac` (`spark_ds41f/doctor.py`
+49/−1, `tests/test_doctor.py` +31: warn when profile mount sources reside on network filesystems),
`0209ad10` / `085b9e1c` (methodology "coupled-constant retuning rule", inspiration-watchlist docs)
and `c815a3bf` / `cac4a5fc` (community page). None fixes an engine fault and none is in a release —
**not hand-carried**; re-vendor material.

**`candidate-90` (in flight, not adopted).** Branches `exp/2026-12-24-candidate-90` and
`exp/2026-12-25-candidate-90-r10h` both sit at `86ed7d1c`; its README says "**Status: measured on
`tp1`, `tp2-switched`, `tp3-switched` and `tp4-switched`; not tagged or promoted**" and was run on
the author's nodes with kernel `7.0.0-1027-nvidia` (4 KiB) and driver `580.196.07`, not our host
baseline. Lock (`experiments/2026-12-24-candidate-90/upstreams.lock.json`): vLLM 44→**58** (adds
`0059` reasoning_content + `finish_reason: length` on truncated tool calls, `0060` scheduler-picked
draft depth), TileLang 21→**23**, SparkNet still **12** patches (same series as candidate-89:
`patch_head ee0e701e`, tree `e22b3d5a`), `spark_ds41` tree `311c560e…`; image
`spark-ds41f:exp-candidate-90-r10h`. Notable changes: 64 concurrent sequences from TP4 up
(`max_num_seqs: 64`), 64-deep waiting-queue scan and every-second pause keeping, Engram row cache
sized from free memory, parallel cold-boot kernel compile (351 s vs 1,093 s), draft depth 7/5 from
the scheduler, cache eviction on numerical fault, cached image chats. Broad serving/scheduler/patch
change and no release — **wait for promotion**, then re-vendor instead of cherry-picking.

**SparkNet repo.** `dgx-spark-networking` `main` unchanged at `6838c9b7` (`v0.9.4`, 2026-12-17).
PRs #15 and #16 were **closed unmerged** on 2026-12-24T11:55Z with the owner's note that both were
"incorporated into `spark-ds41f`'s SparkNet series … in `candidate-89`" (authorship preserved at
`a82b5c9e672` / `5d3e0bfe47f` — the commits our site series carries). PR #17 (duplicate timeout
fix) remains open. So the #1490 fixes live only in the upstream `spark-ds41f` pre-release series;
candidate-90's series equals candidate-89's 12 — no newer SparkNet patch to weigh.

**Forum `t384438`.** Post numbers now run to **#399** (395 posts). New since the 12-24 review: #397
(reporter retracts their 1017-vs-1214 TP3 bench — self-inflicted 2,000 MHz GPU cap, not our lane),
#398 (reporter happy staying on 1214 until candidate-89 fixes the 1221 many-stream regression),
**#399 (2026-12-25T03:12Z, owner): "there's a candidate-90 also polishing things stuff up before
release."** #1490's closure comment (12-24T11:56Z) confirms the fixes are in candidate-89. General
sweep (`after:2026-12-23`): nothing else recipe-relevant; adjacent only — t393494 (SparkBreeze
third-party fan controller on kernel 7.0.0-1025, Secure Boot intact), an outside-repo host item
while our fan control stays EC-refused (`host.fan_control: false`).

**Checkpoint / host baseline.** HF `deepseek-ai/DeepSeek-V4.1-Flash-1214` `main` is `1589ebaa`
("Update README.md (#17)"); pinned `8108c1f4` unchanged and still what `config/cluster.json` pins —
no movement. Upstream `config/kernel-trial.json` on `main` equals the vendored one
(`7.0.0-1019-nvidia-64k`, `kho=off`, driver `580.178.04`, memory saver `0.4.1`).

**Watchlist / open items refreshed** (see the live tables above): candidate-90 pre-release status,
`main` ahead-by 249 at `cac4a5fc`, new open issues #1499 (tp4-ring CUDA-graph padding cliff for
lite/weightless mixed batches at C=13..20 — perf only), #1498 (proposal), #1492 (TinyERC3 `ultra`
sink corruption; `ultra` refused here today), #1496 (1214 renderer); HF row re-pointed to the 1214
checkpoint.

**When to deploy for testing.** Not from this pass — no node change. Two independent triggers:
(a) **re-vendor** when a promoted `spark-ds41f-*` release (beyond 1221; candidate-90 is expected to
be its base) carries the #1490 SparkNet fixes — then drop the temp series, re-vendor, rebuild and
bring up; (b) **close the validation window and promote** once the 2026-12-24 exit criteria are met
(the ≥8 h soak, clean logs, and the two still-pending receipts: one qualified `tp4-ring` bench on
`spark-ds41f:1221-sparknet-stability` and the 0007 `simulate` / 0010 release-waits checks), then
flip back to `main` and run the owner promotion. Do **not** deploy candidate-90 or the post-pin
`main` commits now.

---

## 2026-12-31 — full recipe update pass (dev only, no re-vendor): pin stays `spark-ds41f-1221`; candidate-90 tagged pre-release; promotion merged

**Scope and result.** Full update pass for the only non-archived recipe — forum `t384438` plus
category 721/723 sweeps, upstream GitHub tags/releases/main/issues/PRs, and HF. No node,
container, image, vendor or site action. **Nothing adopted this round**: the newest promoted
`spark-ds41f-*` tag remains `spark-ds41f-1221` (`4167330a5e`), matching `VENDORED-AT.md`; no
promoted release carries the #1490 fixes. The site-temporary SparkNet series, image, site edits
O1–O4 and all serving config stay untouched.

**Repo/promotion state.** The prepared promotion was merged by the owner: `origin/main` is now
`0350850` (filtered export of `dev@fa51825`, tree `2f2e9c1…`, parent `898354c`). Local `main` was
fast-forwarded and the merged `prod-staging` branch removed. `site/lane.env` and `cluster.json`
already carry `main`; the README's remaining `dev` deployment-window wording was corrected in
this pass. No node re-sync was performed or inspected.

**Upstream tags/releases.** Newest `spark-ds41f-*` tag is still `spark-ds41f-1221`; GitHub's
latest full release is still `spark-ds41f-1214`. `candidate-90` is now a tagged **pre-release**
(`c8d4602d` → `408d19a2`, published 2026-12-25T17:38:58Z) with a frozen manifest; its release
notes explicitly say `spark-ds41f-1221` remains the promoted recipe. It carries the candidate-89
SparkNet series unchanged (12 patches, patch head `ee0e701e2f21`). Candidate-91 and candidate-92
exist on experiment branches only — no tag or release; site reports are #1540/#1552. Not adopted:
pre-release, no promoted-release trigger, and #1516 is open against candidate-90 r10h.

**Upstream `main`.** `cac4a5fc` → **`1809f381`** (2026-12-30), **297** commits ahead of the pin
(was 249 at the last sweep). Since the 12-25 sweep: the candidate-90 merge/tag/frozen manifest;
PR #1503 (`5da4b65d`, `56e00e12`) prepares nodes by installed NVIDIA driver and moves the
memory saver to 0.4.2 — the qualified kernel/driver are unchanged, our host's 580.178.04/0.4.1 is
not affected, and the change is unreleased so it is not hand-carried; plus docs, inspiration
watchlist and community-page posts. No serving change and no vendor action.

**Issues/PRs.** #1356 and #1036 are closed (fixed in 1209/1214, so present at our pin);
#1470/#1474 were merged on upstream main after the 1221 pin and are not yet in a release (next
re-vendor material). #1490 is closed as fixed in candidate-89, but **#1516 is open**: candidate-90
r10h showed the same `shm_broadcast` stall signature twice on 2026-12-26/27 — the first report
was retracted as a health-check restart, the second confirmed after pausing the probe. New
relevant: **#1526** (open PR) replaces the 32-bit MHC grid-barrier counter that wraps after
~1.34M decode steps at hidden size 5120; the reporter reproduced a hang on 1221 as well.
**#1525** (open) reports the runaway guard stopping legitimate repetitive tool arguments on
1221/candidate-89/90. #1492/#1496/#1499/#1498 remain open and unchanged for us. #1534 is a
candidate-90 tp4-ring report (including a 1.0 GHz clock-latch plateau); #1524 a candidate-90
tp3-triangle NVMe-slab failure. None has an adopted fix.

**Forum `t384438`.** Now **401 posts** (highest #405), last activity 2027-01-01T00:00Z. New
#400–405: workload/cost accounting and a TP2 compact Rust API-server recommendation — no action
for our stock TP4 lane. General category sweeps found adjacent-only topics: NVFP4/MiaAI ring
report t391888, 8-node stock-NCCL TP8 t393043, SparkBreeze fan controller t393494 (fan control
stays EC-refused here), abliterated/flare 10M turn t394317, clock-latch root cause t391208 and a
580.178.04 desktop Oops t390580 (host-wide, not recipe inputs).

**Checkpoint / host baseline.** HF `deepseek-ai/DeepSeek-V4.1-Flash-1214` `main` is still
`1589ebaa` ("Update README.md (#17)", 2026-12-14), pinned `8108c1f4` unchanged; no newer
checkpoint in the family. Upstream `main` moved the memory-saver pin to 0.4.2 and added driver
1025/1027 archive sets for 580.196.07; the qualified 7.0.0-1019-nvidia-64k + 580.178.04 host
baseline is unchanged and we are still on saver 0.4.1.

**Watchlist / open items refreshed** (live tables above): #1490/#1516, #1526, #1525, the
closed #1356/#1036, merged-but-unreleased #1470/#1474, candidate-90 tagged pre-release,
candidate-91/92 branch-only, `main` ahead-by 297, HF row re-checked. **When to deploy:** no
change this pass; wait for a promoted `spark-ds41f-*` release (candidate-90 is not one) and
validate #1490/#1516 before re-vendor.
