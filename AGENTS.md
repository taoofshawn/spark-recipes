# AGENTS.md

Operational guide to this repository for agentic/automated contributors. **Scope: one active
lane** (`deepseek-v41-flash-christopherowen`) on the 4-node DGX Spark (GB10) switchless ring.
The other three 4x lanes (GLM-5.3-Flash FP8, GLM-5.3-Flash NVFP4, DeepSeek-V4.1-Flash SGLang)
and the whole 2-node era are archived under `.archived/`; do not resurrect archived flows.
This file describes the live lane only. History, dated changelogs and receipts live on `dev`.

## Branches: `dev` (work) → `main` (prod)

- **`main` is prod**: exactly what the four nodes pull and serve — the lane, its vendored
  `upstream/`, its ops docs, and `model-name-proxy/`. Prod carries **no** `research.md`, no
  `site/bench/`, no `.agents/`, no `.archived/`, no `.research/` and no other lane.
- Prod is produced **only** by a filtered promotion of `dev`:
  `dev-tools/promote-to-prod.sh --dry-run` first, then the same without `--dry-run`; the
  commit is built with git plumbing from `dev`'s tree (never a filesystem copy — `upstream/`
  is `* -text` and a CRLF rewrite breaks `git am`), its parent is the previous `main`, and it
  names the `dev` commit it was cut from. **Never force-push `main`.** Pushing `main` is an
  owner action.
- **`dev` is the working branch**: research, receipts, handoffs, archived lanes, skills, and
  the promotion tool land here first. Direct pushes to both branches are blocked; agents push
  topic branches and the owner merges. **Do NOT open PRs** — push the commits, report the
  branch name + commit range, and stop.
- `deployment.branch` (recipe `upstream/config/cluster.json`) and `DEPLOY_BRANCH`
  (`site/lane.env`) are `main`. **Do not change them**: `cluster sync` requires the deployed
  commit to be published on `origin/main`, so a node-side branch switch would change the
  served artefact just to reorganize files.

## What this repository is

One **discrete, self-contained** serving recipe on the **4-node DGX Spark (GB10) switchless
ring**, TP4 across all four nodes. The recipe carries its own fabric facts, netplan generator
+ committed netplan, host bootstrap, `/etc` set, kernel/driver pins, preflight, from-zero
runbook and `bin/{start,stop}.sh`. NCCL ships inside the lane's own image.

| lane | weights | context / KV | control | upstream |
|---|---|---|---|---|
| `deepseek-v41-flash-christopherowen` | stock `deepseek-ai/DeepSeek-V4.1-Flash-1017` @ `1bae0e10` (zero weight mod, MIT) | 1M / 10.5 GiB KV per rank (16 seqs) | `./bin/start.sh` → `upstream/bin/spark cluster start` | vendored `christopherowen/spark-ds41f` `spark-ds41f-1126` @ `890f8654` |

The lane serves `deepseek-v41-flash` on `:8000` behind the model-name proxy, which presents
the stable client name `spark-llm`, so clients never change when the engine does.

**There is no lane-switching document, and none is needed.** The one precondition that cannot
be derived — "only one lane at a time" — is executable: `bin/start.sh` refuses while anything
else serves (`bin/guard.sh`, fail-closed) and `bin/stop.sh` captures logs then removes this
lane's containers. `bin/guard.sh`'s `GUARD_KNOWN` table still lists the archived lanes'
container patterns **on purpose**: it must detect a stale container from a retired lane.

## Deletion rule (dev only — still true)

**Any recipe directory may be deleted at any time; the others must keep working.** Nothing
under a recipe reads a sibling recipe's files. With one active lane this is mostly vacuous,
but keep it: it is what makes the archived trees safe to delete and it is why the proxy is
the only deliberate repo-root exception. If a lane is ever deleted, remove its rows from this
file, `README.md` and the skills, and its names from the proxy's `SPOOF_FROM`, in the same
commit.

## Cluster topology (four fixed nodes, switchless ring)

| rank | host | mgmt IP | notes |
|---|---|---|---|
| 0 (head, API server) | `spark-0f0b.shawndo.intra` | 10.69.43.170 | hosts the API process; the launcher runs here |
| 1 | `spark-6d14.shawndo.intra` | 10.69.43.171 | worker |
| 2 | `spark-6d90.shawndo.intra` | 10.69.43.172 | worker |
| 3 | `spark-6d24.shawndo.intra` | 10.69.43.173 | worker |

**2026-10-19 move:** the cluster is now on the wireless mgmt NIC `wlP9s9`
(10.69.43.0/16) — the wired `enP7s7` is DOWN. The QSFP56 fabric (10.10.x) is unaffected.
The recipe pins `MGMT_IPS=10.69.43.x` / `MGMT_IF=wlP9s9` in its own facts file
(`deepseek-v41-flash-christopherowen/site/fabric/cluster.env`).

- **Fabric:** 4 QSFP56 cables in a switchless ring rank0→1→2→3→0; each cable presents
  **2 PFs per PCIe root** (`enp1s0f0np0`/`enp1s0f1np1` = the f ports,
  `enP2p1s0f0np0`/`enP2p1s0f1np1` = the second PCIe views). The committed netplan for every
  node (`site/fabric/netplan/<node>/40-cx7.yaml`) addresses **all four views** — P2 octet =
  f octet + 2, additive over the old 2-PF plan. MTU 9000. The old `192.168.0.x` crossover
  IPs no longer exist. The active lane then selects a **2-PF subset per neighbour** (sparknet
  refuses four PFs on a ring); the four-PF addresses remain part of the host contract.
- **Host four-PF NCCL artifact (archived-lane knowledge):** `~/.local/lib/nccl-patched-4pf`
  (SHA `8de68def…`, othexmr stack @ `94c2669` + one-line site GID patch, reproducible via
  `.archived/2026-12-archive/glm-v53-flash-nvfp4-tp4-switchless/site/nccl-4pf/build-4pf.sh`).
  Contract env: `NCCL_SWITCHLESS_RING_ONLY=1`, `NCCL_IB_MERGE_NICS=0`,
  `NCCL_IB_EXTENDED_IPV4_GIDS=1`, `NCCL_IB_PRESERVE_PCI_DOMAIN=1`, 4-PF `NCCL_IB_HCA`.
  The active lane does **not** use it — its NCCL is inside the image and it runs
  `NCCL_IB_MERGE_NICS=1` in the vendored `cluster.json` (inert here: the ring map gives each
  rank a distinct vdev). Keep both host lib dirs (`nccl-patched-4pf` and the legacy 2-PF
  `nccl-patched`, `afe5f486…`); never swap them in place, the four-PF lib hard-rejects
  merged vdevs and vice versa.
- **SSH** to nodes via DNS hostnames from the workstation; never fabric IPs.
- **GPU contention rule:** the lane uses all reserved GPUs and binds `:8000`. One lane at a
  time — enforced by `bin/start.sh`; do not start a second lane by hand.

## Where the knowledge lives

| doc | contents |
|---|---|
| `<recipe>/README.md` | that recipe's ops doc: start/stop via `bin/`, invariants, gates |
| `<recipe>/research.md` | audit trail: provenance, dated changelog, watchlist, receipts — **dev only**, not on prod |
| `<recipe>/site/fabric/` | fabric facts, netplan + committed netplan, vendored host bootstrap, preflight, `REUSE.md` |
| `<recipe>/site/FROM-ZERO.md` | rebuild the lane from wiped nodes |
| `<recipe>/upstream/VENDORED-AT.md` | upstream pin + every site modification and its re-apply recipe |
| `<recipe>/site/gate-gid-slot.sh` | exactly one IPv4 RoCE v2 GID on every routed PF — this lane discovers GIDs by address |
| `<recipe>/site/fabric/check_switchless_nccl.py` | NCCL artifact identity check |
| `.archived/2026-12-archive/` | the three retired 4x lanes (dev only): trees, research, receipts |

## Lane invariants (christopherowen — not transferable to other images)

- **2-PF subset per neighbour** (sparknet refuses four PFs on a ring), **NCCL inside the
  image**, `tp4-ring-4k` at the external 4 KiB receipt's sizing (1M ctx / 16 seqs / 8,192
  batched / 10.5 GiB KV). It is **not** the qualified upstream `tp4-ring` shape, so
  `cluster start` needs `--unqualified-shape` (baked into `bin/start.sh`) until our own bench
  run is promoted.
- Its **four site patches are load-bearing** (`upstream/VENDORED-AT.md`); a re-vendor that
  drops part of the patch closure is a hard `build prepare` failure.
- **Never rename the node map** to `*.local.json` — `doctor` reports "tracked secret-like
  path" and `cluster sync` refuses.
- **Never `--apply` a start without this recipe's `bin/start.sh`** — it carries the pin,
  shape, container name and guard.
- `deployment.branch` / `DEPLOY_BRANCH` are `main`; the image is built locally
  (`upstream/bin/spark build image`), not pulled from a registry.
- Shared: port 8000, served name `deepseek-v41-flash`, offline serving, one container name
  (`spark-ds41f`) on every node, all-ranks teardown.

## Teardown rule (repo-wide — every recipe, including future ones)

**Stopping a lane removes its containers.** Every recipe's `bin/stop.sh` must:

1. **capture `docker logs` first** for every rank into a lane-owned file (the container is
   the only place some lanes keep their log — removal destroys it, so this step is not
   optional);
2. delegate to the recipe's own stop/teardown;
3. **remove** the recipe's containers (`docker rm -f` its own names only) and verify absence;
4. `--keep-containers` is the explicit, single-inspection opt-out.

Never leave stopped containers behind: a preserved container blocks the next `serve` on lanes
whose preflight refuses existing names, and it makes "delete any recipe dir at any time" false
in practice. Warm JIT caches are unaffected — they live in host bind-mounts
(`~/.cache/tp4-vllm-cache`), not the container layer.

New recipes inherit this rule; do not copy the upstream "stop but preserve" behaviour.

## Failure modes (each cost a boot)

| symptom | cause / fix |
|---|---|
| `cluster start` refuses "no release benchmark qualifies this shape" | expected — this lane is `--unqualified-shape` (baked into `bin/start.sh`) until our own bench run is promoted |
| a routed PF has 0 or 2 IPv4 RoCE v2 GIDs | `site/gate-gid-slot.sh` names it; fix the netplan. This lane finds GIDs by address and has no `NCCL_IB_GID_INDEX` pin |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` site patch was lost in a re-vendor — re-apply per `upstream/VENDORED-AT.md` |
| `doctor` says "tracked secret-like path" | the node map was renamed to `*.local.json`; it must stay `config/nodes-ring4.json` |
| `build prepare` reports a missing patch | a re-vendor dropped part of the patch closure — regenerate it with the closure script, never hand-copy |
| image build refuses | needs ≥64 GiB MemAvailable and no `spark-ds41f`/`^dsv41-` container; stop the lane first |
| `fcntl` import error on the workstation | its CLI is Linux-only — run `doctor`/`build`/`cluster` on a node |
| container name/overlay path refused | a container from a previous run still exists — `bin/stop.sh` captures logs and **removes** this lane's containers, so re-run it, then start |
| two lanes "running" at once | impossible by construction — `bin/start.sh` refuses while anything else serves (`bin/guard.sh`, fail-closed). If you see it, someone bypassed the guard; stop both and use `bin/start.sh` |
| a live recipe directory rename pulls mounts out from under a running engine | do renames with the lane **DOWN**: tear down → pull → preflight → bring up |
| re-deploying an old 2-address netplan | strips the P2 addresses and breaks the four-PF listener contract; the committed netplan always has both views |
| ring decode far below switched fleets | expected — c1 is latency-bound; compare against the lane's own bench history only |
| bench right after boot reads ~30% slow | JIT/TRITON warm-up — wait ~30 min, never bench cold |

## Agents: do / don't

- **Do** read the lane's `README.md` (start/stop, gates) and its latest `research.md` entries
  (on `dev`) before touching it.
- **Do** run `site/fabric/preflight.sh` before every switch; record anomalies (failed/retried
  boots, NCCL WARNs, gate failures, config changes, doc fixes) in `research.md` on `dev` — a
  clean switch with no surprises updates nothing.
- **Do** keep site mods documented in `upstream/VENDORED-AT.md` with re-apply recipes; keep
  generated files generated (never hand-edit).
- **Do** promote with `dev-tools/promote-to-prod.sh --dry-run` and inspect the file list
  before an owner pushes `main`.
- **Don't** resurrect archived flows (`.archived/`), 2-node compose pairs (`.env.nodeN`,
  crossover IPs, sparkrun) or retired lanes. They are reference only.
- **Don't** tune shared knobs across lanes as if they were common (KV pins, mem util, seq
  caps, backends are per-image) — and there is only one image now, so "shared" means the host.
- **Don't** restart the lane to "fix" slowness without captured evidence; diagnosis first.
- **Don't** edit files on the nodes over SSH (`sed -i`, `scp`, heredocs). Recipe changes
  flow: `dev` → promotion → `main` → `git pull` on the nodes. Node working trees stay
  pristine.
- **Do** keep `README.md` (recipe) an active-running doc: history, TODO and watch items
  belong in `research.md` (dev only).
