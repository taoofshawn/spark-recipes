# REPORT — `spark-ds41f-1209` bring-up run, 2026-12-09 (night)

Full record of the run of `HANDOFF-ds41f-1209-bringup-20261209.md` §1–§9 by the bring-up agent on
head `spark-0f0b` + workers `spark-6d14` / `-6d90` / `-6d24`. Everything below is what actually
happened, including the attempts that failed and the parts left incomplete.

**Where the run stopped:** §8, at the first gate failures (G7 on the cold compile boot, G9, G6).
Per the handoff's hard rules the agent captured the four engine logs with `bin/stop.sh`, tore the
lane down, and reported instead of working around. Gates **G3, G4, G5(partial), G8, G11, G12, G13,
G14** and both §9 A/Bs were never executed. The agent **stopped before §10**: no flip-back commit,
no promotion, nothing pushed, nothing committed on any node, `main` untouched.

Later the owner asked for the lane to be started again for review; it is running now (see §6).

---

## 1. Attempt log, in order

### §0 — reading (success)
Handoff + recipe `README.md` + `research.md` 2026-12-09 entries + `upstream/VENDORED-AT.md` read
before touching anything. Repo on the workstation: branch `dev`, HEAD at `34475f2`.

### §1 — workstation preconditions (success)
- `git fetch origin` → `origin/dev` tip = **`34475f2`** (`34475f27be9120b2eff9b65bc3aae9fe057014f2`) — the commit deployed.
- Workstation HEAD on `dev`, `status --porcelain` empty.
- `site/lane.env`: `PIN="dd884172"`, `PIN_TAG="spark-ds41f-1209"`, `IMAGE="spark-ds41f:1209"`,
  `SHAPE="tp4-ring-4k"`, **`DEPLOY_BRANCH="dev"`** ✓.
- `upstream/config/cluster.json` line 209: `"branch": "dev"` ✓. Both agree, so the hard rule was met.

### §1 — per-node preconditions (attempted, gate FAILED)
All four recorded before any change: on `main` @ `17280c4`, kernel `6.17.0-1032-nvidia`,
`getconf PAGESIZE` = 4096, model snapshot `…/snapshots/1bae0e1088993b9b82de08f59de5be5a34e42170`
present on all four, docker 29.2.1 + buildx present on all four, head disk 1008 GiB free.

**Failure:** `git status --porcelain` was **not empty on any node**. §1 requires it empty (tracked and
untracked) and forbids cleaning someone else's work, so the agent stopped and reported rather than
proceeding. Contents (all untracked; no tracked file modified anywhere):

| node | untracked files |
|---|---|
| `spark-0f0b` | `glm-v53-flash-fp8-tp4-switchless/upstream/cluster.env`; 8× `upstream/scripts/node/etc/<node>/{40-cx7.yaml,tp4-fabric-iptables.env}`; `glm-v53-flash-nvfp4-tp4-switchless/upstream/.env`; `…/upstream/bench/bringup-20261015-{accept,conc}.json`; `logs/` in both (gitignored) |
| `spark-6d14`, `-6d90`, `-6d24` | `glm-v53-flash-fp8-tp4-switchless/upstream/cluster.env` each |

Sizes: head 51 MB + 636 KB; workers 52 KB each. These are the archived FP8/NVFP4 lanes' derived
mirrors and old receipts that survived the 2026-12 reorg because they were never tracked.

Read-only nuance recorded at the time: the check that actually gates a deploy is site patch **O2**,
scoped to `upstream/`; run read-only on all four it reported clean, so §2/`cluster sync` would likely
have proceeded — but §1's gate as written failed, and the agent did not waive it on its own authority.

Also recorded: head `MemAvailable` was 22 GiB at that moment (the 1120 lane serving) — below the ≥64 GiB
the build needs; expected to free after §3, and it did (116 GiB).

### §1 — cluster window (success, with a later release/re-claim)
`~/spark-hold.json` on the head did not exist → no other agent held the window; no `~/spark-request.json`
existed, so no wait was needed. The agent wrote a hold (holder `agent-lead-ds41f-1209-bringup`),
refreshed its heartbeat during the long sync, removed it when it stopped at §8, and re-wrote it for
the restart. **The hold is currently active** until the owner takes the cluster back.

### Cleanup of the failed gate (success, on explicit owner instruction)
Owner answered: *"clean that up so it matches origin prior to proceeding"*. The agent moved files out
of each checkout — **nothing deleted** — with a guard that aborts if any tracked file is inside
(`git ls-files` count must be 0). Backup directory on every node:
`~/spark-recipes-untracked-backup-20261209/`. After the move, `git status --porcelain --untracked-files=all`
is empty on all four.

The owner then asked about `deepseek-v41-flash-tp4-switchless/logs` on the head; that was not a typo —
it is that archived lane's own log-capture directory (`*/logs/` is gitignored by design: "container log
captures written by each recipe's bin/stop.sh (evidence, not source)"), holding `20261122-…-{head,worker}.log`
from its last stop. It survived the archival move because gitignored files are not removed by a
checkout, and it never appeared in porcelain — which is why §1's gate did not surface it. Only the head
had it (the workers never ran that lane's stop). Moved to the same backup.

### §2 — switch (success, performed by the owner before this run)
Verified on all four: `dev` @ `34475f2`, clean, `lane.env`/`cluster.json` both reading `dev`. The agent
did not need to switch; nothing was stashed, no `--force` used.

### §3 — stop of the 1120 lane (success, performed by the owner)
Four logs captured at **19:58:42** (`logs/20261209-195842-spark-*-spark-ds41f.log`), then containers
removed; `docker ps -a --filter name=spark-ds41f` empty on all four. The agent verified this rather
than re-running `bin/stop.sh` (nothing left to capture).

### §4 — `build prepare` (success, table matched exactly)
Run from `upstream/` on the head; exit 0:

```
preparing .work/build/vllm-de7cf7f8cb5d-95bf9904
vllm: prepared ebbddec2e825 (tree 844016254286)
nccl: prepared cf042e6608b6 (tree bae6b6ad4d6c)
tilelang: prepared 04c7647a40f1 (tree 272ad5cae823)
tile_kernels: prepared edfa64d018bc (tree cb2fa41c8af2)
sparknet: prepared b969994b2134 (tree c30a397d4977)
build inputs ready: .work/build/vllm-de7cf7f8cb5d-95bf9904 (0 vLLM deletions)
```

Patch counts confirmed separately from `releases/spark-ds41f-1209/upstreams.lock.json`:
vllm **19**, nccl **4**, tilelang **14**, sparknet **2** (= the S1 check, no series edit);
`spark_ds41` expected tree `f35e4da7…` present. `.work/build` still holds two older prepared trees
(`vllm-19f2c20ed4d6-*`) from previous vendors — untouched.

### §5 — `build check` and `build image --apply` (success)
- `build inputs OK: .work/build/vllm-de7cf7f8cb5d-95bf9904`.
- Image built in **1117 s**, lowest MemAvailable 107.3 GiB; the three import smokes all passed
  (GPU / TileLang `0.1.16+snapshot.b3c34674…` / sparknet proxy ABI 10).
- Six labels verified against `EXPECTED_LABELS` — all six match (table in §2 below).

Read-only checks run while the image built: `site/gate-gid-slot.sh` → **PASS** (one IPv4 RoCE v2 GID on
each of the 4 routed PFs, all nodes); `site/fabric/preflight.sh` → **ALL CHECKS PASS**,
`CONTRACT_DIGEST=ebb9733317a47032e5e17fe37ba7dfcb3c30f006333bbda3eb27a5ba3103f323`.
Executable-mode count: first attempt was run from inside the recipe dir and returned **0** (wrong
scope); re-run from repo root → **130** ✓.

### §6 — `cluster sync --apply` (success, far over estimate)
Exit 0; all four detached at `34475f2…`, then image distributed. Per-node load times: 6d14 **767 s**,
6d90 **5975 s**, 6d24 **691 s** → total ~1 h 50 min against the handoff's 10–25 min estimate. The long
leg was single-stream over the wireless mgmt NIC (`wlP9s9`) at ~5 MB/s; during it two `docker load`
processes were visible on 6d24 at once (first had received ~0.5 MB, then a new pid reached 65%), which
is why the total was long. Post-check: commit `34475f2` and image id
`sha256:b5dab2dd782dd6144e36471729bdc9377c76c34dfccb92b1d34eb61b0b163743` on all four ✓.

### §7 — first `bin/start.sh` (FAILED, then success)
**Attempt 1 failed, exit 1:**

```
[start] wrong checkout: /home/sdrew/code/spark-recipes is on "HEAD", this lane pins "dev"
```

Cause: `cluster sync --apply` detaches the checkout at the deployment commit, and
`bin/start.sh` compares `git rev-parse --abbrev-ref HEAD` with `DEPLOY_BRANCH` (start.sh lines
76–79), so a detached tree cannot launch. The agent applied start.sh's own printed fix on all four —
`git checkout dev && git pull --ff-only` — which re-attaches to the **same** commit `34475f2`; trees
stayed clean, nothing content-wise changed. This is a §6/§7 conflict worth a line in the failure table:
after every sync, re-attach to `dev` before `bin/start.sh`.

**Attempt 2 succeeded**, exit 0: site-agreement line, guard clear, plan ran
(`drop clean caches and compact memory`, worker-first), API ready at **+1559.7 s**, steady memguards
on all four (threshold 3 GiB). Launch order was rank **1 → 2 → 3 → head** (`spark-6d14`, `-6d90`,
`-6d24`, `spark-0f0b`), not §7's "rank 3 first, then 2, 1, then 0".

### §8 — gates (partial; stopped on failure)
Executed: **G1 pass**, **G2 pass**, startup-gate reads for **G6 fail / G7 fail / G9 no evidence /
G8 unrunnable**, **G10 pass**. Then the run stopped. `bin/stop.sh` captured all four engine logs
(`logs/20261209-230120-spark-*-spark-ds41f.log`, 1506 / 1553 / 1360 / 1360 lines) and verified no
container from this recipe remained.

**Never executed:** G3, G4, G5 (only its NCCL WARN half), G8's command, G11, G12, G13, G14 — and the
two §9 A/Bs. Nothing was measured against the endpoint at all: no completion, no tool call, no probe.

### §9 — A/Bs (not run)
Skipped; the run had already stopped.

---

## 2. Deployed commit, image labels and gate table

**Deployed:** `dev` @ **`34475f2`** = `34475f27be9120b2eff9b65bc3aae9fe057014f2`, on all four nodes.
Image `spark-ds41f:1209`, id `sha256:b5dab2dd782dd6144e36471729bdc9377c76c34dfccb92b1d34eb61b0b163743`,
labels include `org.opencontainers.image.revision = 34475f27…` (the deployed commit).

| label | value | vs `EXPECTED_LABELS` |
|---|---|---|
| `vllm.tree` | `8440162542860fbc756e51821c36ac2505eae4ed` | ✓ |
| `nccl.tree` | `bae6b6ad4d6c885814fc36115821dbd5232c4217` | ✓ |
| `tilelang.tree` | `272ad5cae8234df9ceaacb93f93c8fb575510c34` | ✓ |
| `tile_kernels.tree` | `cb2fa41c8af290204c81c547ed678ebf957cca53` | ✓ |
| `sparknet.tree` | `c30a397d4977cb7fa29860cfe3d8e8baacf871e9` | ✓ — the S1 check: the pin's own value, no local edit |
| `spark_ds41.tree` | `f35e4da7cb03e8f4cd4a380158e8f59683e690ce457749a68bd2821cf79e4910` | ✓ — the new sixth label |

### Gates G1–G14

| gate | verdict | numbers / evidence |
|---|---|---|
| G1 health | **pass** | `HTTP 200 in 0.000892 s`; on the restart `200 in 0.78 ms` |
| G2 model name | **pass** | `"id":"deepseek-v41-flash"`, `max_model_len 1048576` |
| G3 corruption probe | **not run** | stopped before any request |
| G4 tool call | **not run** | — |
| G5 ring health | **partial / cannot be evidenced** | 0 NCCL WARN on all four ✓; no `RouteFinal` PF lines in any rank log (see §5.4) |
| G6 memory headroom | **fail** | 23.1 GiB at steady state vs gate ≥64 GiB; numbers in §3 |
| G7 compile errors 0 | **fail on the cold-compile boot** | 2 `error` matches on **every** rank (verbatim below). On the warm restart: **0** — the failure is specific to the process-based compile path |
| G8 cache identity | **gate not executable at this pin** | `ModuleNotFoundError: No module named 'vllm.sgl_memory_cache'`; actual root `/cache/spark_ds41f/jit/vllm` (host `upstream/cache/spark_ds41f/jit/vllm`, per node). The shared host root `~/.cache/tp4-vllm-cache` is stale, dated Nov 21 |
| G9 four rings | **fail / no evidence** | `grep -Eci "connected all rings"` = **0 on all four ranks** |
| G10 no OOM | **pass** | no OOM event; `journalctl --kernel` → 0 Xid/OOM matches on all four. The single `OOM` string in each engine log is the boilerplate inside the KV line (grep false positive) |
| G11 `max_tokens=1` | **not run** | — |
| G12 993K prefill | **not run** | — |
| G13 16×32K | **not run** | — |
| G14 repeat c1 | **not run** | — |

G7 verbatim, identical on all four ranks (03:34:40–41):

```
(Worker_TP0 pid=125) WARNING 12-10 03:34:40 [prepare.py:830] TileLang process-based prepare fell back to threads: InternalError: Check failed: bits == 8 (32 vs. 8) :
(Worker_TP0 pid=125) WARNING 12-10 03:34:40 [prepare.py:830] tvm.error.InternalError: Check failed: bits == 8 (32 vs. 8) :
```

The exception is caught and handled (`upstream/packages/spark_ds41/spark_ds41/tilelang/prepare.py:831`
logs the fallback to threads), so the engine served normally — but §8's own criterion
(`grep -Ei error` on every rank) produced matches, so it is recorded as a failure, not judged away.

`DEVSELECT_BUILD_FAILED`: **0 matches on every rank** (the research entry for it belongs to the retired
NVFP4 lane). `msgspec.ValidationError`: 0. No Xid anywhere.

---

## 3. Startup KV line and memory

Verbatim, head, first boot:

```
(Worker_TP0 pid=125) INFO 12-10 03:56:09 [gpu_worker.py:869] Initial free memory 112.35 GiB, reserved 10.5 GiB memory for KV Cache as specified by kv_cache_memory_bytes config and skipped memory profiling. This does not respect the gpu_memory_utilization config. Only use kv_cache_memory_bytes config when you want manual control of KV cache memory size. If OOM'ed, check the difference of initial free memory between the current run and the previous run where kv_cache_memory_bytes is suggested and update it correspondingly.
```

(workers identical but `113.82` / `113.84` GiB. Restart boot: `Initial free memory 112.95 GiB`, same line.)

The 993K prefill (G12) was **never run**, so "during" is the serving-state reading, not a prefill peak:

| when | head | workers |
|---|---|---|
| before boot (post-stop) | 116 GiB | 116 GiB |
| during TileLang compile wave, from the log line | **35.3 GiB** | — |
| steady serving, first boot | **23.1 GiB** | 24.5 / 24.9 / 24.6 GiB |
| after `bin/stop.sh` | 117 GiB | ~117 GiB |
| steady serving, restart boot | 23.3 GiB | — |

Accounting on the head during serving: `MemTotal 127600748 kB`, `MemFree 21296460 kB`,
`Cached 3039540 kB`, `AnonPages 5474812 kB`, `Shmem 472900 kB`, `HugePages_Total 0`, process RSS sum
≈ 8.2 GB — ~98 GiB charged as used with no matching process accounting, consistent with GB10 unified
memory (GPU-resident weights + KV charging host memory). It reversed on stop. Recorded as measured;
the ≥64 GiB gate is not reachable in this state.

---

## 4. What did not match the handoff

1. **§1 porcelain must be empty** — failed on all four nodes (see §1); resolved only by an explicit
   owner instruction to move the files, which the agent did without deleting anything.
2. **§6 vs §7 cannot both hold** — sync detaches, `bin/start.sh` requires the branch name; first start
   attempt failed for this reason and was fixed by start.sh's own printed remedy.
3. **Launch order** — rank 1 → 2 → 3 → head, not 3 → 2 → 1 → 0.
4. **G9 / G5 markers are retired-lane knowledge** — `RouteFinal` is printed by the host four-PF NCCL site
   patch (`.archived/2026-12-archive/…/nccl-2.30.7-dual-pf.site.patch`), which this lane does not use; its
   NCCL is inside the image (2.32.3) and logs at WARN, so neither `Connected all rings` nor `RouteFinal`
   can appear without raising NCCL logging — an env change the agent did not make. The same applies to
   G8's `vllm.sgl_memory_cache`, an SGLang-era module.
5. **Sync wall time** far over estimate (6d90 alone 5975 s), plus the two concurrent `docker load`
   processes observed on 6d24.
6. **§8 G10's grep** counts the word "OOM" inside the KV boilerplate line — false positive on every rank.
7. **G7's criterion** catches a handled fallback, not necessarily a compile failure; needs the owner's
   definition before it can be called pass or fail.

---

## 5. Restart for review (success) and what is still open

At the owner's request the agent re-claimed the window and ran `bin/start.sh` again — exit 0, API ready
at **+83.9 s** on warm caches, health `200 in 0.78 ms`, all four containers `spark-ds41f` up, all four
nodes `dev @ 34475f2` with clean trees. On that boot the head log had **0** `error` matches (the TileLang
process-based compile path did not run on a warm cache), ring lines still 0, 0 NCCL WARN.

Changes the agent made in total, for review:

1. moved untracked leftovers out of each node checkout to `~/spark-recipes-untracked-backup-20261209/`
   (per-node lists in §1); nothing deleted;
2. re-attached all four nodes from detached HEAD back to branch `dev` at the same commit, using
   start.sh's printed remedy;
3. created / released / re-created `~/spark-hold.json` on the head (currently active);
4. nothing else — no file edits on nodes, no env overrides, no `--apply` outside `bin/{start,stop}.sh`,
   no `--change-shape`, no `docker run/rm`, no commits on nodes, nothing pushed, `main` untouched.

**Still open / incomplete:**

- gates **G3, G4, G5 (full), G8, G11, G12, G13, G14** — never run; the two §9 A/Bs never run;
  any throughput number needs the ~30 min warm-up;
- the decision on whether G7's TileLang fallback counts as a gate failure;
- restating G6 for GB10 unified memory (or fixing the measurement point);
- a G5/G9 marker that exists at this pin, otherwise those gates are unjudgeable;
- updating G8's command to the 1209 cache root;
- §10 (flip-back + promotion) and the node-side re-sync that follows it — owner's, not run here;
- whether the lane should be left serving (it is, on `dev`) or rolled back to `spark-ds41f:1120` from
  `main` — the handoff's rollback path was not exercised.
