# deepseek-v41-flash-christopherowen — operations README

DeepSeek-V4.1-Flash **1017 release**
([`deepseek-ai/DeepSeek-V4.1-Flash-1017`](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017)
@ `1bae0e10`, MIT) served on the **4-node switchless ConnectX-7 ring** by
[`christopherowen/spark-ds41f`](https://github.com/christopherowen/spark-ds41f) — vLLM
(TP4) + sparknet one-shot ring collectives + the TileLang kernel family. Stock weights, zero
weight modification, no separate drafter (DSpark/Engram live inside the checkpoint).

This is the **second** DeepSeek-V4.1-Flash lane in this repo. It differs from
`deepseek-v41-flash-tp4-switchless` (SGLang/knapcio) in engine, transport
(`oneshot-ring4` + in-image NCCL vs the host four-PF lib) and shape. **Both serve the same
model name**, so switching between them needs no proxy edit.

| | |
|---|---|
| upstream pin | **`spark-ds41f-1126`** → commit `890f8654` (`VENDORED-AT.md`) |
| vendored | in-repo under `upstream/` (closure-only tree; 1,488 files after the site layer) |
| image | `spark-ds41f:1126`, built locally by `upstream/bin/spark build image` |
| shape | `tp4-ring-4k` — 1M ctx / 16 seqs / 8,192 batched / KV 10.5 GiB, stock 4 KiB kernel |
| control | `./bin/start.sh` → `upstream/bin/spark --cluster-config config/cluster.json cluster start` |
| endpoint | `http://10.69.43.170:8000/v1`, model `deepseek-v41-flash` |
| container | **one name on every node: `spark-ds41f`** (not per-rank) |

## This lane is not the qualified upstream shape

Upstream's promoted four-node shape is `tp4-ring` (32 seqs / 16.5 GiB KV / 64 KiB kernel +
memory saver). This site runs the **externally reported** 4 KiB variant that
`docs/setup.md` records for our exact host (`6.17.0-1032-nvidia`, Secure Boot on, no memory
saver): 16 seqs, 8,192 batched, 10.5 GiB KV. Consequence: **no release benchmark qualifies
it**, so `cluster start` needs `--unqualified-shape` until our own run is promoted (that flag
is baked into `bin/start.sh` via `site/lane.env`). See the `dev` branch's `research.md` D5.

**Why 4 KiB and not the 64 KiB kernel — and it is not for sibling compatibility.** Each recipe
in this repo says which kernel and page size *it* requires; nothing is shared. Two independent
reasons keep us on 4 KiB:

1. **The host baseline is a repo-wide, measured pin.** `6.17.0-1032-nvidia` was chosen because
   the 7.x line breaks switchless-ring NCCL/RoCE (`ibv_reg_mr_iova2` ENOMEM → OOM deadlock,
   forum 383023 / 381911). The kernel packages are `apt-mark hold`-ed on all four nodes, and
   the host is shared by every lane. Upstream's *qualified* `tp4-ring` wants
   `7.0.0-1019-nvidia-64k` **plus** the out-of-tree `dgx-spark-memory-saver` DKMS module — i.e.
   a different kernel line than this cluster runs.
2. **Our 4 KiB shape is upstream's own documented fallback**, not an invention. `docs/setup.md`
   calls it "the shortest path to a running service: it needs no kernel change and no
   out-of-tree module", and records an external site on **exactly our kernel** (`6.17.0-1032`,
   Secure Boot, no saver) holding 18–21 GiB free per node through a 993K prefill. Upstream also
   ships `tp3-triangle-4k` as a first-class 4 KiB shape. The cost is stated: 64 KiB + saver
   recovers ~1.8 GiB per node, which is what pays for 32 seats / 16.5 GiB KV.

A 64 KiB kernel *is* available for our line (`linux-image-6.17.0-1032-nvidia-64k` =
`6.17.0-1032.32` in `noble-updates`), so this is a choice, not a constraint — but the memory
saver is pinned to the `7.0.0-1019-nvidia-64k` candidate, so adopting the qualified shape means
**both** a kernel-line change and an out-of-tree DKMS module on a host that is currently
serving. That is a separate, reboot-heavy piece of work with a measured claim attached, not a
side effect of a re-vendor.

## How this recipe differs from upstream

**10 files differ from the pin; 1,476 are byte-identical.** Four are added by this site
(`VENDORED-AT.md`, `config/nodes-ring4.json`, `config/site.json`, the S1 sparknet patch), six
are upstream files edited in place (the sparknet `series` counts as one of the six). Nothing else is touched: the engine, the 742 vLLM patches, sparknet,
TileLang, the scheduler, the guards and the CLI are upstream's.

### Ours, outside the vendored tree

| | what | why |
|---|---|---|
| `bin/{start,stop,guard}.sh` + `site/lane.env` | the recipe's control surface | upstream refuses only its *own* container names; this repo needs one lane at a time across **all four** lanes, and a stop that captures logs then **removes** containers |
| `site/fabric/` | host fabric facts, committed netplan, preflight, NCCL identity check | the switchless ring's netplan/MTU/GID contract is site infrastructure, not a serving concern |

### The complete divergence table

Verified by `diff -r` against the pin tree (`890f8654`): **6 files edited, 4 added, 1,476
byte-identical.** "Revert" means "adopt upstream's value", not "delete the recipe".

#### Added inside `upstream/`

| # | divergence | why it exists | recommendation |
|---|---|---|---|
| O1 | `config/nodes-ring4.json` — our ring map, 2-PF subset per neighbour | upstream's map is `config/nodes-ring4.local.json` (its secret scan fails **tracked** `*.local.json`), and `config/nodes.json` is the 3-node triangle default that `cluster sync` rewrites | **KEEP.** No upstream equivalent can be committed. |
| O2 | `spark_ds41f/config.py` — `-- .` on `git status` and `git ls-files` | the tree is vendored **inside** `spark-recipes`; unscoped, upstream's dirty check and secret scan see every other recipe and every unrelated file | **KEEP while the tree stays vendored.** Disappears only if we stop vendoring (see R1). |
| O3 | `spark_ds41f/cluster.py` — `profile_committed()` resolves under the checkout's own path | git resolves `REV:path` from the **repo top level**; vendored one level down, the probe was always false and the first `cluster sync` aborted | **KEEP.** Same condition as O2. |
| O4 | `config/site.json` — `{"shape": "tp4-ring-4k"}` | upstream git-ignores it; without it the site's shape never reaches the nodes | **KEEP the file**, but see R2 — at 1126 upstream made it a first-class site layer, and we should use that instead of committing it. |
| S1 | sparknet `0004` WFET doorbell park (`SPARKNET_ROCE_WFE=1`) | measured **−19.6 W four-node (−5.1 %)** with no latency cost; parks the RoCE proxy on the doorbell instead of spinning | **KEEP.** Best-measured piece of work we own here. Worth offering upstream as a PR. |

#### Upstream files edited

| # | divergence | why it exists | recommendation |
|---|---|---|---|
| C1 | `config/cluster.json` — 21 leaves | see the leaf table below | mixed; per-row verdicts below |
| C2 | `upstreams.lock.json` + `manifests/sources/2026-11-26-…-source.json` — sparknet re-pin (`patch_count 1`, `patch_head fbcea699`, `expected_tree 402482c6`) | required for S1 to build; upstream records `patch_count 0` | **KEEP** while S1 stays. If S1 ever lands upstream, both files revert to the pin verbatim. |
| C3 | `experiments/…/candidate-55/sparknet/series` — lists only `0004` | v0.6.0 upstreamed our 0001–0003 identically, so re-listing them would fail `git am` | **KEEP.** Mechanical consequence of C2. |

#### `config/cluster.json` leaves

| # | leaf | ours → upstream | recommendation |
|---|---|---|---|
| 1 | `host.home` | `/home/sdrew` → `$HOME` | **REVERT.** 1126 resolves `$HOME` per node from the map's `ssh_user`; that is strictly better and removes a hardcoded name. Verify with `doctor` before booting. |
| 2 | `deployment.path` / `.repository` | this repo + `…/upstream` → upstream's repo + `~/projects/spark-ds41f` | **KEEP.** It is how the vendored tree deploys, and it is the same repo the nodes already pull. |
| 3 | `distributed.master_addr` / `.master_port` | `10.69.43.170:29520` → `10.0.1.71:9999` | **KEEP.** Upstream's is a example fabric address on a different subnet. Also settable via `site.json` `set` now. |
| 4 | `environment.{GLOO,TP}_SOCKET_IFNAME`, `shapes.tp4-ring.environment.NCCL_SOCKET_IFNAME` | `wlP9s9` → `enP7s7` | **KEEP.** The wired NIC is DOWN at this location; `wlP9s9` is the live management link. |
| 5 | `shapes.tp4-ring.environment.NCCL_IB_GID_INDEX` | absent → `3` | **KEEP absent.** This lane finds GIDs by address (`SPARKNET_ROCE_SUBNETS`); a pinned index is wrong whenever the kernel files them differently — that is exactly what `site/gate-gid-slot.sh` guards. |
| 6 | `shapes.tp4-ring.nodes_config` | `config/nodes-ring4.json` → `…local.json` | **KEEP.** Consequence of O1. |
| 7 | `shapes.tp4-ring.environment.PYTORCH_CUDA_ALLOC_CONF` | absent → `garbage_collection_threshold:0.6` | **KEEP absent** (i.e. do not add). Our value lives on `tp4-ring-4k`; putting anything on the base leaks into the 64 KiB shape. |
| 8 | `shapes.tp4-ring-4k` (whole shape) | present → absent | **KEEP, but re-examine** under R4. |
| 9 | `default_shape` | `tp4-ring-4k` → `tp4-ring` | **KEEP.** Site default equals the shape we actually run. |
| 10 | `serve_args[*].served-model-name` | `deepseek-v41-flash` → `deepseek-v4.1-flash` | **KEEP.** Matches the SGLang lane and the proxy's `BACKEND_MODEL`, so a lane switch needs no proxy edit. |
| 11 | `environment.SPARKNET_ROCE_WFE{,_SLICE_US,_DRAIN_US}` | present → absent | **KEEP.** S1's knobs; inert without S1. |
| 12 | `glp` block | absent → GLP-27 alpha 2.0 | **KEEP absent** unless you want the steered second name; 1126 now degrades a missing vector to a warning rather than refusing, so removing the block is safe and is upstream's own supported "not serving it" state. |
| 13 | `host.fan_control` | `false` → absent (defaults true) | **KEEP `false`.** No `dgx-spark-fan-control` module on these nodes (verified: 0 DKMS entries). Upstream warns rather than refusing. |
| 14 | `container.expected_labels.…sparknet.tree` | `402482c6…` → `17394077…` | **KEEP.** It must equal what S1's build produces, or `build check` fails. |

#### Repo-level coupling that only exists because other lanes exist

| # | divergence | why it exists | recommendation |
|---|---|---|---|
| R1 | **Vendoring itself** (the tree as a subdirectory instead of a checkout at the repo root) | the repo hosts four lanes behind one `deployment.repository`; a second checkout per node was judged worse | **RE-EXAMINE if archiving.** Archiving the other lanes removes the only reason for O2/O3 and most of C1. Upstream now deploys from a stock checkout of `main` with no commit; a standalone checkout (or a fork) would delete 3 of the 4 added files and 2 of the 6 edits. It would **not** delete S1 (that is engine work, not layout). |
| R2 | `config/site.json` committed with `git add -f` | upstream git-ignored it before 1126 | **SWITCH to `site.json` `set{}`** for `master_addr`, `home`, `deployment.*`, socket names — upstream added exactly this so a site needs no commit. That would shrink C1 from 21 leaves to a handful. |
| R3 | `bin/guard.sh` knows four lanes' container names | one lane at a time, repo-wide | **SIMPLIFY after archiving:** one served name and one container name left, so the guard collapses to "is `spark-ds41f` running" + port check. Keep the file; drop the table. |
| R4 | `model-name-proxy` (serves `spark-llm` → `BACKEND_MODEL`) | exists because multiple lanes serve different model names | **ARCHIVE if this is the only lane.** With one lane there is nothing to switch, and its `SPOOF_FROM`/`BACKEND_MODEL` bookkeeping is pure risk (a stale value 404s every chat completion). Clients can point at `:8000` and use the real name. |

### Host-level changes that are NOT in this repo

Both are owned by a separate `ansible-sparks` repo, **not tracked here**, and a reimaged node
loses them. They are the "thermal/scheduling" work referred to in the `dev` branch's `research.md`.

| # | change | what it does | measured | recommendation |
|---|---|---|---|---|
| H1 | `cpu-clocks.service` | Cortex-X925 P-cores (`cpu5-9,15-19`) → `auto_select=0`, governor `performance`, ceiling **3.0 GHz** (from 3.9), E-cores untouched. `ExecStop` restores 3.9 GHz. | **Strong.** With a 3.0 GHz cap: TEB 91/88 vs 91/90 (parity), **energy 38.5/53.2 vs 41.9/60.6 Wh**, **peak temp 67.5/65.1 & 71.9/63.7 °C vs 84.2/78.5 & 89.7/78.0**. Wall time equal or better at TP2. | **KEEP — and move the unit source into this repo.** It is the single best-evidenced thermal change we have (−16.7 °C peak, −11 % energy, no throughput cost). But its source of truth is outside version control; make `site/fabric/scripts/node/host/` own it so a reimage does not silently lose it. |
| H2 | `nvidia-gpu-clocks.service` | `nvidia-smi -pm 1` + `-lgc 250,2000`; GPU core clock locked at 2.0 GHz max | only that the cap is applied; no A/B of 2000 vs stock 3003 MHz in our records | **KEEP for now, but mark unproven.** It costs up to a third of GPU boost headroom with no measurement behind it. Either A/B it or drop to a narrower range. `ExecStop` already restores via `-rgc`. |
| H3 | `iommu.passthrough=1` (GRUB drop-in `zz-tp4-perf.cfg`, lexical `zz-` so it wins the last-occurrence rule) | SMMU **identity** mode for the ConnectX-7 DMA path | **verified applied**: the cmdline carries both `=0` (vendor) and `=1` (ours) and the kernel honours the last, so the CX7 PFs report `identity` in `iommu_group/type`. Throughput benefit remains an **unmeasured hypothesis** (no receipt in the `dev` branch's `research.md`). | **KEEP, but measure it.** It is provably active and it is the only reason the CX7 path skips SMMU translation; what is unproven is whether that is worth anything. One A/B (boot `=0`, bench, boot `=1`, bench) closes it. Keep `tp4-iommu.sh --status` in preflight so a reimage cannot silently drop it. |

**Boot-survival status:** `cpu-clocks` and `nvidia-gpu-clocks` are both `enabled` and were
applied live on 2026-11-27; uptime is **4 weeks 1 day**, so **neither has survived a reboot
in practice** and neither is in version control. That is the top standing risk in this list.

### Three corrections to earlier claims in this repo

- **Start order is not ours.** The `dev` branch's `research.md` and this README said "ranks 3→2→1→0". Upstream's
  `deployment_order()` returns workers sorted **ascending by rank** (1, 2, 3) then the head, and
  launches the last one alone — i.e. parallel workers then rank 0. We do not override it. The
  docs were wrong, not the code.
- **`iommu.passthrough=1` is active, not ambiguous.** An earlier draft of this table read the
  cmdline's two `iommu.passthrough=` entries as a conflict. The kernel honours the last
  occurrence and GRUB sources `zz-tp4-perf.cfg` after the vendor `iommu.cfg`, so the CX7 PFs
  report `identity`. What remains unproven is the *benefit*, not the state.
- **The 7.x kernel is a two-reason pin.** The earlier note cited only ring-NCCL breakage
  (forum 383023). The 7.0 line also costs **−7.2 GiB RAM at boot** (kernel reserved 8.01 →
  15.33 GiB, thread 383222). Both hold, and together they make the 4 KiB decision firmer, not
  weaker.

### If this becomes the only lane (proposed archiving)

Owner intent: keep `deepseek-v41-flash-christopherowen`, archive the other three lanes, keep
the thermal/scheduling host work. What that changes above:

| divergence | becomes |
|---|---|
| O2, O3 (git scoping, `profile_committed`) | **still needed while vendored**, but their reason narrows from "four lanes share one repo" to "this tree is a subdirectory". A standalone checkout at the repo root deletes both. |
| `config/site.json` committed (O4/R2) | **switch to `site.json` `set{}`** — upstream added it in 1126 exactly so a site needs no commit. Cuts `cluster.json` edits from 21 leaves to the few that are shape-local. |
| `bin/guard.sh` four-lane table (R3) | **collapse to one name** (`spark-ds41f`) + port check. Keep the fail-closed behaviour. |
| `model-name-proxy` (R4) | **archive.** With one lane there is nothing to switch, and its stale-`BACKEND_MODEL` failure mode (404s every chat completion) is pure downside. Clients use `:8000` and the real name. |
| `SPOOF_FROM` / `BACKEND_MODEL` bookkeeping | disappears with the proxy. |
| served name `deepseek-v41-flash` (leaf 10) | may **revert to upstream's `deepseek-v4.1-flash`** once the proxy is gone; the only reason for the hyphenated form was name-sharing with the SGLang lane. |
| four-PF netplan, `site/fabric/*` | **keep unchanged** — the fabric is physical and this lane's 2-PF subset rides on it. |
| H1/H2/H3 host units | **keep, and adopt the source of truth into `site/fabric/scripts/node/host/`.** They are the only thermal work, they are outside version control today, and nothing verifies them after a reboot. |

Two caveats before archiving:

1. **Nothing here reads a sibling recipe** (that is the repo's design rule), so archiving is
   safe mechanically — but `model-name-proxy` is a deliberate repo-root exception and is
   currently the only thing serving `spark-llm`. Archiving the lanes without archiving the
   proxy leaves a pointless hop; archiving the proxy is a client-visible change.
2. **The thermal units do not live in this repo.** `cpu-clocks.service` and
   `nvidia-gpu-clocks.service` were installed by a separate `ansible-sparks` session, are
   `enabled` but have **never survived a reboot** (uptime 4 weeks 1 day), and a reimaged node
   loses them silently. If this becomes the only lane, bring their source into this recipe —
   otherwise the best-evidenced thermal change we have is one reimage away from gone.

## Cluster map

| rank | node | mgmt IP | role |
|---|---|---|---|
| 0 | `spark-0f0b` | 10.69.43.170 | head — API `:8000`, `cluster start` runs here |
| 1 | `spark-6d14` | 10.69.43.171 | worker |
| 2 | `spark-6d90` | 10.69.43.172 | worker |
| 3 | `spark-6d24` | 10.69.43.173 | worker |

Ring fabric: the shared four-PF netplan (10.10.1.x–10.10.4.x + P2 views), MTU 9000. **This
lane advertises two of the four addressed PFs** (`rocep1s0f0`, `rocep1s0f1`) — one HCA per
neighbour, which is what sparknet's ring4 map allows. The host keeps all four (shared netplan;
`site/fabric/preflight.sh` still verifies the four-PF contract).

## Start / stop

Both run **on the head node**, from this recipe's directory in the nodes' checkout
(`~/code/spark-recipes/deepseek-v41-flash-christopherowen`).

```bash
./bin/start.sh --dry-run     # guard + site-drift assertion + the exact command
./bin/start.sh               # guard, then cluster start --apply --replace --unqualified-shape
./bin/stop.sh                # capture 4 logs -> cluster stop --remove --apply --parallel -> verify
```

`bin/start.sh` refuses while anything else serves (`bin/guard.sh`, fail-closed; it knows all
four lanes' container names). `bin/stop.sh` captures `docker logs spark-ds41f` from **every**
node into `logs/` *before* removing the containers — this lane keeps its only log there.

`cluster start` defragments memory, arms a startup memory guard (5 GiB / 0.25 s), launches
**workers 1, 2, 3 in parallel, then rank 0 alone** (upstream's `deployment_order()`: workers
ascending by rank, head last), waits for `/v1/models` (timeout 3600 s), then swaps in the steady guard
(3 GiB / 2 s). The guards are systemd units: `spark-ds41f-memguard.service` per node.

## Gates (before any measurement)

```bash
site/gate-gid-slot.sh          # every routed PF carries exactly ONE IPv4 RoCE v2 GID
site/fabric/preflight.sh       # host fabric contract (read-only; safe while serving)
```

Then, after `/v1/models` is 200: identity (`deepseek-v41-flash`, ctx 1,048,576), a chat
round-trip, a forced tool call with thinking on, an emoji/CJK corruption probe, 0 `NCCL WARN`
in all four logs, and one ~993K-token prefill. The `dev` branch's `research.md` holds the measured receipts.

## Things that bite

| symptom | cause / fix |
|---|---|
| `cluster start` refuses: "no release benchmark qualifies this shape" | expected — this lane is `--unqualified-shape` until our own run is promoted (`site/lane.env` `SHAPE_UNQUALIFIED=1`) |
| this lane starts beside a GLM lane | upstream's own interlock only knows `spark-ds41f`/`^dsv41-`. The refusal is **this recipe's** `bin/guard.sh`; never run `upstream/bin/spark` by hand |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` site patch was lost in a re-vendor — see `VENDORED-AT.md` |
| `doctor` says "tracked secret-like path" | the node map was renamed to `*.local.json`; it must stay `config/nodes-ring4.json` |
| `build prepare` reports a missing patch | a re-vendor dropped part of the closure — regenerate with the closure script, never hand-copy |
| NCCL "invalid usage" right after start | a routed PF lost or gained an IPv4 RoCE v2 GID — run `site/gate-gid-slot.sh` |
| image build refuses | needs ≥64 GiB MemAvailable and no `spark-ds41f`/`^dsv41-` container: stop the lane first |
| boot log says the engine found a *different* container | `cluster start` refuses to replace an engine from another profile; that is correct — use that profile's own stop |

## Docs in this recipe

| file | contents |
|---|---|
| `site/FROM-ZERO.md` | four wiped nodes → served lane, from this recipe alone |
| `upstream/VENDORED-AT.md` | the pin, the four site patches, and how to re-apply them |
| `upstream/docs/` | upstream's own docs (`setup.md`, `switchless-topology.md`, `memory-profiles.md`, …) |

Provenance, dated changelogs, gate receipts and decision records live on the `dev` branch.