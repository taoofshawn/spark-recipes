# HANDOFF — Phase 2: bring up `deepseek-v41-flash-christopherowen`

**Write this file's plan; execute it on the sparks.** Phase 1 is complete and pushed. Phase 2
needs the sparks stopped, so it runs in a session that is **not** hosted on the sparks.

| | |
|---|---|
| branch | **`adopt-ds41f-inrepo`** — work off this branch, not `main` |
| head commit at handoff | `e961c65` (`a1040d1` = the recipe, `33a55e5` = the branch pin, `e961c65` = research notes) |
| remote | `ssh://github.com/taoofshawn/spark-recipes` (authenticates as `taoofshawn`) |
| **do not merge** | the owner merges only after this handoff's gates pass and the lane is up and serving. Do **not** open a PR, do not merge, do not push to `main` |
| lane being replaced | `deepseek-v41-flash-tp4-switchless` (SGLang/knapcio): `dsv41-head` + 3× `dsv41-worker` |
| lane being added | `deepseek-v41-flash-christopherowen` (vLLM `spark-ds41f`): one container `spark-ds41f` per node |
| served name | `deepseek-v41-flash` (both DeepSeek lanes share it — **no proxy edit**) |

## 0. Read this first

1. `deepseek-v41-flash-christopherowen/README.md` — the ops doc (gates, failure table).
2. `deepseek-v41-flash-christopherowen/research.md` — decisions D1–D10 and what Phase 1
   already verified.
3. `deepseek-v41-flash-christopherowen/upstream/VENDORED-AT.md` — the four site patches. **If
   any of them disappears, weird errors follow far from their cause.**

**The lane runs off `adopt-ds41f-inrepo`.** `upstream/config/cluster.json`'s
`deployment.branch` is pinned to it, and `bin/start.sh` refuses to start from any other branch
or from a checkout with tracked modifications. `cluster sync` also refuses a commit that is not
published on that branch. When the owner later merges, flip `deployment.branch` to `main` in
the merge commit (`site/lane.env` `DEPLOY_BRANCH` too) or every future sync aborts.

**Every command runs on `spark-0f0b`** unless marked `[workstation]` or `[each node]`.

**Never edit files on the nodes.** Code arrives by `git checkout`/`git pull`. The only writes
Phase 2 makes are: the image, `{checkout}/cache`, container state, and the memguard units.

**One lane at a time.** Always stop with a lane's own `./bin/stop.sh` and start with its own
`./bin/start.sh`. The guard (fail-closed) is what enforces this; never bypass it.

---

## P2-0 — Window and baseline (5 min)

Confirm with the owner **in this session** that production traffic is off the sparks and this
window is granted. Then capture the "before" state — you will need it if you have to roll back.

```bash
for h in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh $h.shawndo.intra 'hostname -s; free -g | sed -n 2p; df -BG / | tail -1; docker ps --format "{{.Names}}"'
done
curl -s localhost:8000/v1/models | head -c 400; echo
```

Expect: `dsv41-head` on the head, `dsv41-worker` on 1–3, 8–12 GiB free while the lane serves,
≥1.1 TB disk free per node. **Save this output** to `/tmp/p2-0-before.txt`.

## P2-1 — Bring the branch to every node (10 min)

The nodes' checkouts are on `recipe-decoupling-phase1` @ `2231a08`, which is **not** an
ancestor of the branch. The branch contains `2231a08`'s entire content plus `main`'s
(`9065fc0`) — the three recipe directories are byte-identical across all three commits, so
the switch changes no other lane. The switch is a hard reset to a fresh branch:

```bash
for h in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh $h.shawndo.intra 'set -e; cd ~/code/spark-recipes
    git fetch --quiet --prune origin
    git checkout -q -B adopt-ds41f-inrepo origin/adopt-ds41f-inrepo
    printf "%-12s %s\n" "$(hostname -s)" "$(git rev-parse --short HEAD)"'
done
```

Accept: **all four print the same short SHA**, and it equals the branch tip
(`git -C ~/code/spark-recipes rev-parse --short HEAD` on any node).

If `git checkout` refuses because of local edits, **stop and report** — do not `reset --hard`
over someone's changes. The only known untracked files are two NVFP4 bench receipts on the
head (`glm-v53-flash-nvfp4-tp4-switchless/upstream/bench/bringup-20261015-*.json`); they are
untracked, do not block the switch, and must be left alone.

**Consequence to know:** because all four checkouts move to this branch, the **other three
recipes are now on a topic branch**. That is fine for this window (their files are identical),
but it is the reason the owner merges promptly after the gates pass. Do not start another lane
from a detached checkout — see the rollback section.

## P2-2 — Preflight the host, then tear down the SGLang lane (15 min)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
site/gate-gid-slot.sh          # expect: PASS, one IPv4 RoCE v2 GID on 16/16 routed PFs
site/fabric/preflight.sh       # expect: ALL CHECKS PASS, CONTRACT_DIGEST=ebb97333…
```

Then stop the serving lane — capture its logs before anything is removed:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-tp4-switchless && ./bin/stop.sh
for h in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh $h.shawndo.intra 'free -g | sed -n 2p; docker ps -a --format "{{.Names}}"'
done
```

Accept: **no** `dsv41-*` and **no** `spark-ds41f` containers anywhere; **≥100 GiB
MemAvailable** per node (the image build needs ≥64 GiB to start and more during the build).
`model-name-proxy` stays up. If any node is below ~100 GiB after a long uptime, **reboot that
rank** (memory fragmentation), then re-check.

## P2-3 — Build inputs and the image (~40–70 min)

Start on the head. This fetches 8 pinned sources and applies **702 vLLM + 14 TileLang + 3
sparknet + 4 NCCL** patches, verifying every patch head and tree.

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
git status --porcelain --untracked-files=no     # must be empty
python3 bin/spark --cluster-config config/cluster.json build prepare
python3 bin/spark --cluster-config config/cluster.json build check
free -g | sed -n 2p                             # need >= 64
python3 bin/spark --cluster-config config/cluster.json build image --apply
```

Notes:
- `build prepare` writes to `upstream/.work/` (git-ignored; ~20+ GB). Disk is not the
  constraint (1.1 TB free).
- The base image is pinned by digest `sha256:3cf14c52…`; its *tag*
  (`nightly-af1c0149…`) no longer resolves. If `build prepare` reports a pull failure, that is
  the digest path, not the tag — report it, do not substitute a tag.
- `build image` refuses on a dirty repository and next to a live DS4.1 container. Both are
  now satisfied.

Accept — this exact set of labels on the image:

```bash
docker image inspect spark-ds41f:1120 --format '{{json .Config.Labels}}' | python3 -m json.tool
```

```
local.spark-ds41f.vllm.tree          8fc99ca7546c5c538f0fe64e7c82954f1d2d7ae0
local.spark-ds41f.nccl.tree          6af10aa730a64fcee8781d62340a9c9184e79469
local.spark-ds41f.tilelang.tree      741806c7357102130a149cdcae2a5f22678eab67
local.spark-ds41f.tile_kernels.tree  cb2fa41c8af290204c81c547ed678ebf957cca53
local.spark-ds41f.sparknet.tree      e06f6a0675cb66638231d2c68948a2b315b69b07
```

Any mismatch = stop. Do not "fix" a label; it means a source fetched at the wrong revision.

## P2-4 — Distribute (10–25 min)

```bash
python3 bin/spark --cluster-config config/cluster.json build distribute --apply
```

Streams `docker save | ssh node docker load` and re-checks content identity per node (~30 GB,
~6 min/node at the measured 90–95 MB/s on `wlP9s9`).

Accept: `every node holds spark-ds41f:1120`.

Do **not** run `cluster sync` here: the checkouts are already at the branch tip (P2-1), and
`sync` would *detach* them, which then breaks `bin/start.sh`'s branch check.

## P2-5 — First boot (4–10 min cold)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/start.sh --dry-run     # drift + branch assert, then the guard
./bin/start.sh
```

`bin/start.sh` runs the guard, then
`python3 bin/spark --cluster-config config/cluster.json cluster start --apply --replace
--unqualified-shape`. The launcher defragments memory, arms a startup memory guard
(5 GiB / 0.25 s), launches **rank 3 → 2 → 1 → 0**, waits for `http://127.0.0.1:8000/v1/models`
(timeout 3600 s), then swaps in the steady guard (3 GiB / 2 s) as
`spark-ds41f-memguard.service` on each node.

Accept:

```bash
curl -s localhost:8000/v1/models | python3 -m json.tool | head -20
```

→ one entry, `"id": "deepseek-v41-flash"`, `"max_model_len": 1048576`. And
`cluster ready; memory guards are active on all nodes` in the launcher output.

A refusal reading *"no release benchmark qualifies this shape"* means `--unqualified-shape`
was not passed — it is baked into `bin/start.sh`; run that, not `bin/spark` by hand.

## P2-6 — Gates (all of them, before any measurement)

Run every gate. A failure means **stop, capture `docker logs spark-ds41f` from all four nodes,
then report** — do not tune around it.

| # | gate | command | pass |
|---|---|---|---|
| G1 | identity | `curl -s localhost:8000/v1/models` | `deepseek-v41-flash`, ctx 1,048,576 |
| G2 | round-trip | one chat completion, `max_tokens: 16`, `temperature: 0` | 200, coherent, `finish_reason` present |
| G3 | tool call | one function tool + `tool_choice:"required"` + `chat_template_kwargs:{"thinking":true}` | one `tool_calls` entry, no 500 |
| G4 | corruption | emoji + CJK prompt, 256 tokens | 0 × U+FFFD, characters intact |
| G5 | NCCL | `docker logs spark-ds41f` on **every** node | 0 `NCCL WARN`; capture the channel lines verbatim; only `rocep1s0f0`/`rocep1s0f1` used |
| G6 | memory | boot log + `free -g` during a ~99K prefill | record `GPU KV cache size` / `Maximum concurrency` verbatim; MemAvailable never below guard+1 GiB; zero swap growth |
| G7 | spec decode | boot log | `SpecDecoding` acceptance > 1 |
| G8 | 1M prefill | one ~993K-token request | completes; record MemAvailable low-water; no OOM, no retraction storm |
| G9 | lane isolation | `cd ../glm-v53-flash-nvfp4-tp4-switchless && ./bin/start.sh --dry-run` | **refuses**, exit 1, names `spark-ds41f` |
| G10 | upstream interlock | `cd upstream && python3 bin/spark --cluster-config config/cluster.json cluster start --apply` | refuses (`spark-ds41f` exists; use `--replace`) |

**D7 A/B (30 min, before the bench).** With the lane stopped, set
`shapes["tp4-ring-4k"].environment.NCCL_SWITCHLESS_BIDIRECTIONAL` to `1`, start, measure c1/c4
decode; then delete the key, start, measure again. Compare against the shipped `=2`. Record
both rows and keep the winner. (Warm JIT lives in `{checkout}/cache`, so the second start is
faster.) This is a **site** edit to `upstream/config/cluster.json` — commit it only if it wins,
and say so in `research.md`.

## P2-7 — Bench (60–90 min, ≥30 min warm-up)

```bash
python3 bin/spark --cluster-config config/cluster.json bench --suite single-stream --label 2026-11-23-site-shawndo-tp4-4k
python3 bin/spark --cluster-config config/cluster.json bench
```

Results land in `upstream/results/private/{bench,suites}/<UTC stamp>/`, which is **git-ignored
by upstream's `.gitignore`**. To keep a run as evidence you must copy it somewhere tracked
(e.g. `site/bench/2026-11-23-single-stream/`) in the same commit as the `research.md` entry —
otherwise the numbers exist only on the head node. Do not `git add -f` under `results/`.

`bench --suite release` is **refused on a production profile by design** (its `engine` step
needs `VLLM_SERVER_DEV_MODE=1`). Use `single-stream`, `sampled` or `c32`.

To drop `--unqualified-shape` (optional; only if the numbers are good and the owner wants it):
promote the run to `upstream/manifests/suites/<date>-site-shawndo-tp4-4k/`, set
`shapes["tp4-ring-4k"].benchmark_reference` to it, `doctor`, commit, push, `git pull` on all
four nodes, then start without the flag.

## P2-8 — Record and report

1. `research.md`: a dated entry — build time, image labels, the D7 A/B table, every gate
   receipt (verbatim log lines, not summaries), the bench table, and the 1M-prefill memory
   low-water.
2. If D7 changed a value, that edit and its measurement.
3. Commit on `adopt-ds41f-inrepo`, push, report **branch + commit range + gate results**.
   **No PR, no merge** — the owner does that after reviewing.

---

## Rollback (any point)

```bash
# 1. this lane, if it booted
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen && ./bin/stop.sh
# 2. restore the SGLang lane (its containers were removed in P2-2)
cd ~/code/spark-recipes/deepseek-v41-flash-tp4-switchless && ./bin/start.sh
```

Both recipes live on the same branch, so no checkout change is needed. Hosts change only in
container state, the image, and `{checkout}/cache`. The shared netplan, the four-PF NCCL
library and the other three recipes are untouched throughout this handoff.

If the **image build** fails and you need to hand the machine back immediately: stop here —
the lane is already down, so `cd ../deepseek-v41-flash-tp4-switchless && ./bin/start.sh`, then
report the failing build stage with its log.

## Facts you will want up front

| | |
|---|---|
| recipe dir | `~/code/spark-recipes/deepseek-v41-flash-christopherowen/` |
| deployment path | `…/deepseek-v41-flash-christopherowen/upstream` |
| container | **one name on all four nodes: `spark-ds41f`** (not per-rank) |
| memguard | `spark-ds41f-memguard.service` per node |
| JIT caches | `upstream/cache/spark-ds41f/jit/{nv-compute,tilelang,triton,vllm}` — git-ignored, survive container removal |
| weights | `~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/1bae0e10…` mounted read-only at `/hub`; no materialization step |
| proxy | untouched: `BACKEND_MODEL=deepseek-v41-flash` and `SPOOF_FROM` already contain the name |
| NCCL | **inside the image** (`local.spark-ds41f.nccl.tree`) — this lane does not load `~/.local/lib/nccl-patched-4pf` |
| transport | 2 PFs per neighbour (`rocep1s0f0`, `rocep1s0f1`), sparknet `oneshot-ring4`; GIDs found by address, no `NCCL_IB_GID_INDEX` |

### The 10 `doctor --live` warnings (all `Warn`, none blocking)

64 KiB page kernel, memory saver, NVMe sleep settings, NVMe interrupt coalescing, management
port on wireless, headless boot, `nvidia-drm` modeset, UEFI boot order (6d90, 6d24),
weight-shard de-fragmentation, and "build and distribute runtime image" (the last two clear
themselves in P2-3/P2-4).

**Do not act on them.** In particular **never run `sudo nmcli radio wifi off`** — this site's
management network *is* the wireless `wlP9s9`; that warning assumes a wired mgmt port.
64 KiB / memory-saver / modeset are a host baseline all four lanes share, deliberately not
adopted.

## Failure table (what these look like in practice)

| symptom | cause / fix |
|---|---|
| `wrong checkout: ... is on "X", this lane pins "adopt-ds41f-inrepo"` | P2-1 was skipped or `cluster sync` detached the checkout. `git -C ~/code/spark-recipes checkout -B adopt-ds41f-inrepo origin/adopt-ds41f-inrepo` |
| `cluster sync` says "not published on origin/adopt-ds41f-inrepo" | the commit is not pushed. Push from the workstation first |
| `cluster start` refuses "no release benchmark qualifies this shape" | expected without `--unqualified-shape`; use `./bin/start.sh` |
| `cluster start` refuses "container spark-ds41f already exists" | a previous run left it. `./bin/stop.sh` (captures logs, removes), then start |
| a routed PF has 0 or 2 IPv4 RoCE v2 GIDs | `site/gate-gid-slot.sh` names it; fix the netplan, never tune around it |
| `doctor`: "tracked secret-like path" | the node map was renamed to `*.local.json`; it must stay `config/nodes-ring4.json` |
| `build prepare`: missing patch | the vendored closure was hand-edited; re-vendor with the closure script |
| image build refuses | <64 GiB MemAvailable or a live `spark-ds41f`/`^dsv41-` container |
| NCCL hangs / QP RTR timeout | fabric wiring — `site/fabric/preflight.sh`, then `site/gate-gid-slot.sh` |
| NCCL "invalid usage" right after start | a GID moved; same two gates. The D7 A/B may also point at channel count |
| boot reads slow (~30% down) right after start | JIT warm-up. Never bench cold — wait ≥30 min |
| the engine found a container from another profile | `cluster start` refuses to replace across profiles; that is correct — stop it with *that* profile's stop |

## Appendix — commands in this handoff, and where they come from

Every command above was checked against the vendored tree at `33a55e5`:

| command | source |
|---|---|
| `build prepare` / `build check` / `build image --apply` / `build distribute --apply` | `spark_ds41f/cli.py:193-243`, `build.py:1362,1577` (`BUILD_MIN_AVAILABLE_GIB = 64`) |
| `cluster start --apply --replace --unqualified-shape` | `cli.py:128-148`; the refusal message is `cluster.py:1016` |
| `cluster stop --remove --apply --parallel` | `cli.py:149-161` |
| `bench --suite NAME` / `--label` / default matrix | `cli.py:244-271`; suites in `config/suites/{single-stream,sampled,c32}.json` |
| `--suite release` is refused in production | `bench.py:729` (engine step needs `VLLM_SERVER_DEV_MODE=1`) |
| image labels | `releases/spark-ds41f-1120/cluster.json` → `container.expected_labels` |
| branch pin | `config/cluster.json` → `deployment.branch`; enforced by `cluster.py:507-512` and `bin/start.sh` |
| the four site patches | `upstream/VENDORED-AT.md` |

Two things that look like CLI flags but are **not**: there is no `--branch` on `cluster sync`
(it reads `deployment.branch` from the profile), and no `--force` anywhere — every refusal in
this tool is deliberate.

## What Phase 1 already proved (so you do not have to re-derive it)

`doctor` → `configuration OK`; `doctor --live` → matches with the 10 warnings above and 0
errors; the start plan is `4 nodes, TP4, 1M ctx, KV 10.5 GiB, spark-ds41f:1120`; render
advertises only the two PFs with `NCCL_IB_GID_INDEX` unset and the correct
`SPARKNET_ROCE_SUBNETS`; `gate-gid-slot` PASS on 16/16 PFs; `preflight` ALL CHECKS PASS with
the shared `CONTRACT_DIGEST`; `render-netplan --check` 4/4 + 4/4 identical; both dry runs
behave; the four site patches assert clean (`profile_committed` True/False,
`tracked_secret_problems` `[]`, `repository_dirty` `''`).

What is **not** proved and is exactly your job: the image builds, it distributes, it boots,
the gates pass, and it serves at a speed worth keeping.