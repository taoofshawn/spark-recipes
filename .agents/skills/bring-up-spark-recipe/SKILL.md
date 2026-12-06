---
name: bring-up-spark-recipe
description: >-
  Use when bringing a recipe in the spark-recipes repo up on the 4-node DGX Spark
  switchless cluster — tearing down the currently-serving lane, running the fabric
  preflight, launching the FP8 (tp4ctl) or NVFP4 (start.sh) lane worker-first, and
  confirming health. Triggers: "bring up <recipe>", "start <recipe> on the sparks",
  "deploy the glm fp8/nvfp4 recipe", "latest recipe not running", "switch to the
  other lane", "fresh boot after a change".
---

> **Repo note (2026-12):** this repository now runs **one** lane
> (`deepseek-v41-flash-christopherowen`) — `main` is prod and `dev` is the working branch.
> The multi-lane tables and examples below are historical: the other three 4x lanes are
> archived under `.archived/2026-12-archive/` on `dev`, and prod carries one lane only.

# Bring Up a Spark Recipe (4-node switchless ring)

Deploy one of the three active recipes onto the 4-node switchless DGX Spark (GB10)
cluster and leave it serving healthily on port 8000. All 2-node recipes are archived
(`.archived/`) — do not use their flows.

**There is no switch runbook.** Each recipe is self-contained: read ITS README (start/stop,
gates) plus its latest `research.md` entries. The one precondition that cannot be derived —
only one lane at a time — is enforced by that recipe's `bin/start.sh` (`bin/guard.sh`,
fail-closed) and undone by its `bin/stop.sh`.

## The cluster (fixed, do not re-derive)

Four nodes, switchless QSFP56 ring (rank0→1→2→3→0), SSH via DNS hostnames from the
workstation, never fabric IPs:

| rank | host | mgmt IP (`wlP9s9`) | role |
|---|---|---|---|
| 0 | `spark-0f0b.shawndo.intra` | 10.69.43.170 | head — API server :8000 |
| 1 | `spark-6d14.shawndo.intra` | 10.69.43.171 | worker |
| 2 | `spark-6d90.shawndo.intra` | 10.69.43.172 | worker |
| 3 | `spark-6d24.shawndo.intra` | 10.69.43.173 | worker |

The wired `enP7s7` / 10.69.42.x is gone since the 2026-10-19 move.

Transport: four-PF NCCL (`~/.local/lib/nccl-patched-4pf`, SHA `8de68def…`) over a 4-view
netplan; the legacy 2-PF lib (`nccl-patched`, `afe5f486…`) is the FP8/NVFP4 rollback.
Every recipe carries its own build tree and pins. All recipes live on `main` — no branch
checkout at switch time, `git pull` on the nodes is enough.

## Scope boundary

This skill brings a lane up and keeps it serving. It does NOT research/update recipe
sources (`update-recipe`), benchmark an update (`bench-recipe-update`), or create new
recipes (`adopt-recipe`). It never merges PRs.

## The loop

1. **Assess state** (all 4 nodes): `docker ps` for the other lane's containers
   (`glm53_fp8_dflash_tp4` vs `glm53-nvfp4-r*`), node repo branch/log/status. One lane
   at a time — tear down the other lane first.
2. **Preflight (non-negotiable):** run the TARGET recipe's own
   `preflight.sh` (`<recipe>/site/fabric/preflight.sh` or `<recipe>/noswitch-prep/preflight.sh`)
   — must print `ALL CHECKS PASS` (committed netplan vs generator vs live host, fabric
   addresses, ring mesh, NCCL SHAs, host pins, CONTRACT_DIGEST). Failure text names the fix.
3. **Stale-mirror check** (the gotcha that costs boots): the FP8 recipe's
   `upstream/cluster.env` and `upstream/scripts/node/etc/<node>/*.yaml` are gitignored
   derived files — `git pull` does NOT refresh them. After any repo config change:
   copy `noswitch-prep/cluster.env` → `upstream/cluster.env` on all nodes, re-run
   `render-netplan.sh --write && --check` on the head, then `scripts/deploy.sh` FROM
   THE HEAD NODE (tp4ctl reads the DEPLOYED `~/.local/tp4/cluster.env`; the
   workstation run hits the Windows python3 stub).
4. **Tear down + bring up** through the recipe's own control surface:
   - stop whatever serves: `cd <its recipe> && ./bin/stop.sh` (captures logs, then
     removes that recipe's containers). Teardown always cycles ALL ranks together.
   - start the target: `cd <recipe> && ./bin/start.sh`. It delegates to
     `tp4ctl up` (FP8), `upstream/start.sh serve` (NVFP4) or `site/start-cluster.sh
     serve` (DeepSeek); worker-first ordering is the launcher's job.
   - `--dry-run` shows the guard verdict + the exact command without starting anything.
5. **Verify health**: `/health` 200 (not `/v1/models` — it returns 200 with a dead
   engine), `/v1/models` shows `glm-5.3-flash` (NVFP4 max_model_len 1,048,576; FP8
   262,144), boot log per rank shows `Connected all rings` + RouteFinal with ALL FOUR
   PFs (`rocep1s0f0/f1` + `roceP2p1s0f0/f1`). Any NCCL WARN = stop, capture
   `docker logs` BEFORE any `docker rm -f`.
6. **Gates** (functional only — a lane switch runs NO performance benches):
   corruption probe (0 U+FFFD, emoji + CJK intact) and forced tool call. NVFP4
   additionally `bench/prefix_scan.py` (`--base` WITHOUT `/v1`,
   `--model glm-5.3-flash`; run 1 may FAIL near boot — a fresh-boot warm-phase
   transient seen on 2 consecutive boots — the settled warmed re-run is the verdict,
   record the failed run). `accept_probe`/`conc_bench`/any throughput bench belong to
   `bench-recipe-update` when a config/weight change needs numbers — never as part of
   a routine bring-up or switch.

   A clean switch is DONE here: functional gates green = lane serving healthily.
   Do NOT wait out the ~30 min warm-up on a plain switch, do NOT run benches "for the
   baseline", and do NOT update the repo (research.md/changelog/README) for a
   routine bring-up — a switch is a routine operation. Record only in `research.md`
   when the bring-up surfaced something new: a failed/retried boot, a NCCL WARN, a
   gate failure, a config change, or a fix to the docs themselves.

## Hard rules

- **PR convention:** do NOT open PRs. Recipe changes flow topic-branch → push to
  origin → report the branch + commit range; that is the stopping point. The user
  opens/merges PRs themselves.
- **Never edit files on the nodes over SSH** (no sed/scp/heredocs on repo files). The
  sanctioned node-side steps are exactly the derived-file mirrors named above.
- **Never bench right after boot** — ~30 min warm-up first (cold JIT ~30% slow).
- Invariants are per-image and NOT transferable between lanes: KV pins, max_model_len,
  max_num_seqs, KV dtype, backend flags, scheduler classes. Don't "tidy" env vars.
- Warm-boot tip: relaunching against the same overlay root keeps JIT/TRITON caches
  (~3–4 min to /health vs ~7 cold). A fresh overlay should copy the old overlay's
  `cache/` first.

## Failure modes (4x-specific)

| symptom | cause / fix |
|---|---|
| NCCL init hangs / QP RTR timeout | wrong transport wiring — run the preflight; check the boot env shows `MERGE_NICS=0`, `SWITCHLESS_RING_ONLY=1`, `EXTENDED_IPV4_GIDS=1`, 4-PF HCA list |
| `wrong listener count` at ncclCommInitRank | four-PF lib without `NCCL_IB_EXTENDED_IPV4_GIDS=1` |
| FP8 launcher: "no usable automatic IPv4-mapped RoCE v2 fabric GID" on a P2 HCA | stale deployed cluster.env/gid-checker — see step 3; the allowlist must be `len(hcas)` entries |
| FP8 boots old config after a repo change | tp4ctl reads the DEPLOYED `~/.local/tp4/cluster.env` — run `deploy.sh` from the head |
| container name/overlay-path refused at launch | stopped containers from a previous `stop` not removed |
| `DEVSELECT_BUILD_FAILED` ×1 per rank at NVFP4 boot (~boot-moment, EVERY rank) | RESOLVED 2026-10-11: upstream platform limitation — device-side select NEVER arms on this driver stack; host fallback is the validated baseline. Zero action — expected boot line; re-verify only if the kernel/driver pin changes (nvfp4 research.md 2026-10-11 entry) |
| ring decode far below the switched fleet | expected on this ring; c1 is latency-bound — compare against the lane's own bench history, not other operators' numbers |
