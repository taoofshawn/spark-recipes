# deepseek-v41-flash-christopherowen — operations README

DeepSeek-V4.1-Flash **1017 release**
([`deepseek-ai/DeepSeek-V4.1-Flash-1017`](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017)
@ `1bae0e10`, MIT) served on the **4-node switchless ConnectX-7 ring** by
[`christopherowen/spark-ds41f`](https://github.com/christopherowen/spark-ds41f) — vLLM
(TP4) + sparknet one-shot ring collectives + the TileLang kernel family. Stock weights, zero
weight modification, no separate drafter (DSpark/Engram live inside the checkpoint).

This is the **only active lane** in this repo. The 2026-12-06 reorg archived the other three 4x
lanes — including `deepseek-v41-flash-tp4-switchless` (SGLang/knapcio), which this recipe once
shared the served name with — under `.archived/2026-12-archive/` on `dev`. Nothing here reads
them. `model-name-proxy` stays on purpose (owner decision, 2026-12-06): clients keep calling
`spark-llm`, and the backend keeps answering `deepseek-v41-flash` (see R4 / leaf 10).

| | |
|---|---|
| upstream pin | **`spark-ds41f-1126`** → commit `890f8654` (`VENDORED-AT.md`) |
| vendored | in-repo under `upstream/` (closure-only tree; 1,486 tracked files after the site layer — 1,482 from the 1126 closure + 4 site files) |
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
   the host is the same one any future recipe here would run on. Upstream's *qualified* `tp4-ring` wants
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

Re-verified 2026-12-06, after the reorg, by comparing every vendored blob with the pin tree:
unchanged. `config/cluster.json` differed in **39 leaf paths** at the audit, counted by
flattening both JSON files to leaf paths (ours 506, pin 502, union 517); after the same-day
`host.home` adoption (row 1) it is **38**. The leaf table covers all 39, and `serve_args[2]`
(`--served-model-name`) is the only serve-arg element that differs. The 2026-12-02 audit's
"21 leaves" was an undercount and `shapes.tp4-ring.notes` (row 15) was missing from the table;
both are corrected here.

**Verdict at a glance:** of the leaf/serve-arg divergences, **one is a revert, already done on
`dev`** (`host.home` → `$HOME`; static verification only), **one is a switch that is blocked at
this pin** (`site.json` `set{}` is post-1126), and the rest are **keep** — each for a reason that
survives the reorg. Of the four repo-level items, the reorg settled three (proxy **keep**, guard
table **keep**, vendoring **defer**) and left one blocked (`set{}`). Nothing here is a difference
to maintain for its own sake.

### Ours, outside the vendored tree

| | what | why |
|---|---|---|
| `bin/{start,stop,guard}.sh` + `site/lane.env` | the recipe's control surface | upstream refuses only its *own* container names; the host must serve **one** lane at a time — including a stale container from a retired lane — and a stop that captures logs then **removes** containers |
| `site/fabric/` | host fabric facts, committed netplan, preflight, NCCL identity check | the switchless ring's netplan/MTU/GID contract is site infrastructure, not a serving concern |

### The complete divergence table

Verified at the 2026-12-02 audit (`diff -r` against the pin tree) and again on 2026-12-06 by
blob comparison after the reorg: **6 files edited, 4 added, 1,476 byte-identical.** "Revert"
means "adopt upstream's value", not "delete the recipe".

#### Added inside `upstream/`

| # | divergence | why it exists | recommendation |
|---|---|---|---|
| O1 | `config/nodes-ring4.json` — our ring map, 2-PF subset per neighbour | upstream's map is `config/nodes-ring4.local.json` (its secret scan fails **tracked** `*.local.json`), and `config/nodes.json` is the 3-node triangle default that `cluster sync` rewrites | **KEEP.** No upstream equivalent can be committed. |
| O2 | `spark_ds41f/config.py` — `-- .` on `git status` and `git ls-files` | the tree is vendored **inside** `spark-recipes`; unscoped, upstream's dirty check and secret scan see every other recipe and every unrelated file | **KEEP while the tree stays vendored.** Disappears only if we stop vendoring (see R1). |
| O3 | `spark_ds41f/cluster.py` — `profile_committed()` resolves under the checkout's own path | git resolves `REV:path` from the **repo top level**; vendored one level down, the probe was always false and the first `cluster sync` aborted | **KEEP.** Same condition as O2. |
| O4 | `config/site.json` — `{"shape": "tp4-ring-4k"}` | upstream `.gitignore`s it; without it the site's shape never reaches the nodes | **KEEP the file** (`git add -f`; upstream still ignores it). At 1126 it carries the shape only — `set{}` for settings is post-pin (`50aa26a`), see R2. |
| S1 | sparknet `0004` WFET doorbell park (`SPARKNET_ROCE_WFE=1`) | measured **−19.6 W four-node (−5.1 %)** with no latency cost; parks the RoCE proxy on the doorbell instead of spinning | **KEEP.** Best-measured piece of work we own here. Worth offering upstream as a PR. |

#### Upstream files edited

| # | divergence | why it exists | recommendation |
|---|---|---|---|
| C1 | `config/cluster.json` — 38 leaves in 15 groups (39 at the audit) | see the leaf table below | mixed; per-row verdicts below |
| C2 | `upstreams.lock.json` + `manifests/sources/2026-11-26-…-source.json` — sparknet re-pin (`patch_count 1`, `patch_head fbcea699`, `expected_tree 402482c6`) | required for S1 to build; upstream records `patch_count 0` | **KEEP** while S1 stays. If S1 ever lands upstream, both files revert to the pin verbatim. |
| C3 | `experiments/…/candidate-55/sparknet/series` — lists only `0004` | v0.6.0 upstreamed our 0001–0003 identically, so re-listing them would fail `git am` | **KEEP.** Mechanical consequence of C2. |

#### `config/cluster.json` leaves

| # | leaf | ours → upstream | recommendation |
|---|---|---|---|
| 1 | `host.home` | `/home/sdrew` → `$HOME` | **REVERTED 2026-12-06 on `dev`.** The pin's `$HOME` is ours now; `node_home()` resolves it per node from the map's `ssh_user`, so it is `/home/sdrew` on the nodes and from a controller. Verified statically — `doctor` OK, `render spark-0f0b` byte-identical before and after — so the launched config does not change. |
| 2 | `deployment.path` / `.repository` | this repo + `…/upstream` → upstream's repo + `~/projects/spark-ds41f` | **KEEP.** It is how the vendored tree deploys, and it is the same repo the nodes already pull. |
| 3 | `distributed.master_addr` / `.master_port` | `10.69.43.170:29520` → `10.0.1.71:9999` | **KEEP.** Upstream's is an example fabric address on a different subnet. It is also one of the values `site.json` `set{}` will own once the pin carries it (R2). |
| 4 | `environment.{GLOO,TP}_SOCKET_IFNAME`, `shapes.tp4-ring.environment.NCCL_SOCKET_IFNAME` | `wlP9s9` → `enP7s7` | **KEEP.** The wired NIC is DOWN at this location; `wlP9s9` is the live management link. |
| 5 | `shapes.tp4-ring.environment.NCCL_IB_GID_INDEX` | absent → `3` | **KEEP absent.** This lane finds GIDs by address (`SPARKNET_ROCE_SUBNETS`); a pinned index is wrong whenever the kernel files them differently — that is exactly what `site/gate-gid-slot.sh` guards. |
| 6 | `shapes.tp4-ring.nodes_config` | `config/nodes-ring4.json` → `…local.json` | **KEEP.** Consequence of O1. |
| 7 | `shapes.tp4-ring.environment.PYTORCH_CUDA_ALLOC_CONF` | absent → `garbage_collection_threshold:0.6` | **KEEP absent** (i.e. do not add). Our value lives on `tp4-ring-4k`; putting anything on the base leaks into the 64 KiB shape. |
| 8 | `shapes.tp4-ring-4k` (whole shape) | present → absent | **KEEP, but re-examine only if this host moves to the 64 KiB kernel + memory saver** — then `tp4-ring` itself qualifies here and this site shape retires (D5). |
| 9 | `default_shape` | `tp4-ring-4k` → `tp4-ring` | **KEEP.** Site default equals the shape we actually run. |
| 10 | `serve_args[*].served-model-name` | `deepseek-v41-flash` → `deepseek-v4.1-flash` | **KEEP.** The SGLang lane is archived, but `model-name-proxy` still presents `spark-llm` and forwards to `BACKEND_MODEL=deepseek-v41-flash`; upstream's name would 404 every completion unless the proxy `.env` and the clients change in the same window (owner decision 2026-12-06: they do not, yet). |
| 11 | `environment.SPARKNET_ROCE_WFE{,_SLICE_US,_DRAIN_US}` | present → absent | **KEEP.** S1's knobs; inert without S1. |
| 12 | `glp` block | absent → GLP-27 alpha 2.0 | **KEEP absent** unless you want the steered second name; 1126 now degrades a missing vector to a warning rather than refusing, so removing the block is safe and is upstream's own supported "not serving it" state. |
| 13 | `host.fan_control` | `false` → absent (defaults true) | **KEEP `false`.** No `dgx-spark-fan-control` module on these nodes (verified: 0 DKMS entries). 1126 warns rather than refusing; upstream's `main` also follows the site's setting now (#1355/#1358, post-1126). `false` is right here either way. |
| 14 | `container.expected_labels.…sparknet.tree` | `402482c6…` → `17394077…` | **KEEP.** It must equal what S1's build produces, or `build check` fails. |
| 15 | `shapes.tp4-ring.notes` (base shape, prose) | ours appends "Site: 2-PF subset (`rocep1s0f0`/`f1`), sockets on `wlP9s9`." | **KEEP (prose only).** No runtime effect; it documents the subset where a reader of the qualified shape looks first. Revert it only if the site note moves off the base shape. |

#### Repo-level coupling (layout, guard, proxy)

| # | divergence | why it exists | recommendation |
|---|---|---|---|
| R1 | **Vendoring itself** (the tree as a subdirectory instead of a checkout at the repo root) | at adoption the repo hosted four lanes behind one `deployment.repository`, and a second checkout per node was judged worse | **DEFER — the reorg settled this the other way.** The reorg did not remove the reason: `main` is now a *filtered export* of `dev`, and `deployment.repository` / `.path` name this repo and this subtree, so a standalone checkout would change what every node checks out — a serving change, not a file move. A standalone checkout or fork would delete 3 of the 4 added files and 2 of the 6 edits (not S1 — that is engine work, not layout), but the gain is cosmetic. Revisit only with a planned re-deploy. |
| R2 | `config/site.json` committed with `git add -f` | upstream `.gitignore`s it (`config/site.json` line) | **BLOCKED AT THIS PIN — not a boot-window edit.** `set{}` is post-1126: commit `50aa26a` is not an ancestor of `890f8654`, and 1126's `docs/setup.md` documents `site.json` for the *shape* only. Adopt it when a re-vendor reaches a release that carries `set{}`, then move `master_addr`, `home`, `deployment.*` and socket names in that one change. |
| R3 | `bin/guard.sh` knows four lanes' container names | one lane at a time, repo-wide | **DECLINED at the reorg — keep the table.** One lane is left, but the guard's job is also to catch a *stale container from a retired lane*, which is exactly what a forgotten `glm53-*` or `dsv41-*` container is; `GUARD_KNOWN` keeps those patterns on purpose (`bin/guard.sh` header) and the repo guide says so. Collapsing to "is `spark-ds41f` running" is a separate edit with its own verification. |
| R4 | `model-name-proxy` (serves `spark-llm` → `BACKEND_MODEL`) | exists because multiple lanes serve different model names | **KEEP (owner decision, 2026-12-06); the audit's "archive it" was declined.** `spark-llm` is a client contract independent of lane count, so "nothing to switch" was never the whole story — the cutover is a coordinated client change, not a reorg side effect. The risk stands: `BACKEND_MODEL=deepseek-v41-flash` must match leaf 10, and a stale value 404s every chat completion, so check `model-name-proxy/.env` after any served-name change. |

### Upstream recheck — 2026-12-06

The pin is still the right one. What changed upstream since the 2026-12-02 audit:

| | |
|---|---|
| latest promoted release | **still `spark-ds41f-1126`** (2026-11-26). No newer `spark-ds41f-*` tag or release; `candidate-54` / `candidate-73` are older pre-releases. |
| `main` drift | tip `4cc0b8c8`, **49 commits past the pin**, 10 of them since the audit's `18fd762c`. Of those, the only build/serve input touched is `config/release-tests.json` (+1 line) — no `cluster.json`, lock, release lock, `docker/` or `requirements/` change, so **same image and same serve args**. |
| composition | host tooling and docs only: fan-control installer + driver-refusal handling (now follows `host.fan_control`, #1355/#1358), `configure-time-sync` and a hardware-clock warning in `doctor` (#1364), `sync_node_map --hostname` (#1344), onboarding/GLP warning lines, and new `TODO.md` levers. |
| next release | **imminent** — upstream said benching started 2026-12-01 and a release follows (forum [p235](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/235)); `candidate-78` qualification is in flight ([#1360](https://github.com/christopherowen/spark-ds41f/pull/1360), forum [p251](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/251)). **Do not re-vendor to `main` now** — re-pin when the tag ships. |
| 4 KiB pool PR | [#1348](https://github.com/christopherowen/spark-ds41f/pull/1348) is **closed, not merged**. Nothing upstream replaces `expandable_segments` on 4 KiB pages, so leaf 7 stays exactly as it is. |
| site-layer knobs | `config/site.json` `set{}` is how upstream ships per-site settings on `main` (`50aa26a`, **post-1126**; e.g. the next release's `VLLM_DS41_CED_REPLAY_WINDOW=2560` CED fix, forum [p248](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/248)). It is **not in 1126**, so R2 waits for the re-vendor. |
| model checkpoint | `deepseek-ai/DeepSeek-V4.1-Flash-1017` gained one commit after our pinned `1bae0e10` snapshot: `08c8657f` "Add chat template" (2026-11-10). Upstream's 1126 is also on `1bae0e10`, and this lane serves through vLLM's own `deepseek_v41` renderer, so there is nothing to do — but re-pin the revision if a future re-vendor switches to the hub chat template. |
| **engine deaths (XID 43)** | [#1036](https://github.com/christopherowen/spark-ds41f/issues/1036) is **still open** and now has six external sites. The 2026-12-01 / 12-05 reports are on **1126** — both on 4 KiB pages and on the qualified 64 KiB shape — under light cached text plus one tool-heavy agent request (~117 k prompt tokens). The newest data rules out the Engram row wait (a 21 s hole with the reader healthy); the suspects are a sparknet proxy stall or a real GPU fault, and upstream cannot tell them apart yet. This lane has not seen it in ~2 weeks of serving 1120, so it is a risk to plan for at the 1126 cut-over (keep `bin/stop.sh`'s log capture — the engine log dies with the container), not a reason to stay put. |
| **new engine risk** | [#1356](https://github.com/christopherowen/spark-ds41f/issues/1356) **open**: a short prompt-logprobs request beside live decodes kills the engine (`kernel prompt_ids input mapping shape[0] violates packed ABI constraint`). Reported on 1120; 1126 is probably affected (`prompt_logprob.py` is unchanged). Until upstream fixes it, keep `prompt_logprobs`, and `echo` + `logprobs`, off this endpoint, and run the [#1337](https://github.com/christopherowen/spark-ds41f/pull/1337) parity probe only on a drained ring. This matters here because an endpoint probe or a bench harness is exactly the kind of client that sends those fields. |

### Host-level changes that are NOT in this repo

Both the thermal and the IOMMU work is owned by a separate `ansible-sparks` repo, **not tracked
here**, and a reimaged node loses it. It is the "thermal/scheduling" work referred to in the
`dev` branch's `research.md`.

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

### This is the only lane now (reorg done 2026-12-06)

The other three lanes are archived under `.archived/2026-12-archive/` on `dev`, and `main` is a
filtered export of `dev` (recipe + vendored tree + `site/fabric` + the proxy). What that decided:

| divergence | outcome after the reorg |
|---|---|
| O2, O3 (git scoping, `profile_committed`) | **kept** — still required while the tree is vendored. Their reason narrows from "four lanes share one repo" to "this tree is a subdirectory", which is still true: the top level of `spark-recipes` is not this tree. |
| `config/site.json` committed (O4/R2) | **kept as is**; the `set{}` switch is blocked at this pin (post-1126) and rides the next re-vendor. |
| `bin/guard.sh` four-lane table (R3) | **kept deliberately** — it detects a stale container from a retired lane. |
| `model-name-proxy` (R4) | **kept** (owner decision 2026-12-06): clients stay on `spark-llm`. |
| served name `deepseek-v41-flash` (leaf 10) | **kept** — it follows the proxy's `BACKEND_MODEL`. |
| `host.home` `/home/sdrew` (leaf 1) | **reverted 2026-12-06** — `$HOME` now, `doctor` OK and `render` byte-identical. |
| four-PF netplan, `site/fabric/*` | **unchanged** — the fabric is physical and this lane's 2-PF subset rides on it. |
| H1/H2/H3 host units | **still outside this repo** (see the host table above). Bringing them into `site/fabric/scripts/node/host/` remains the top standing risk — it is P7 of the reorg plan. |

Two caveats, updated:

1. **The proxy question is settled, not resolved.** Keeping it means the "pointless hop"
   argument is off the table until clients are reconfigured in one coordinated change — but the
   proxy's `.env` is now the single point where the two served names can drift, so it is the
   first thing to check after any name change.
2. **The thermal units still do not live in this repo.** `cpu-clocks.service` and
   `nvidia-gpu-clocks.service` were installed by a separate `ansible-sparks` session, are
   `enabled`, and were applied live on 2026-11-27; uptime was 4 weeks 1 day at the reorg time,
   so **neither has been exercised across a reboot**, and a reimaged node loses them silently.
   `cpu-clocks` is the only one of the three with a measured win, so losing it is the expensive
   case.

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
four lanes' container patterns, the three archived ones included — that is how it catches a
stale container from a retired lane). `bin/stop.sh` captures `docker logs spark-ds41f` from **every**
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
| this lane starts beside another lane, or a retired one | upstream's own interlock only knows `spark-ds41f`/`^dsv41-`. The refusal is **this recipe's** `bin/guard.sh` (it still knows the archived lanes' container patterns); never run `upstream/bin/spark` by hand |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` site patch was lost in a re-vendor — see `VENDORED-AT.md` |
| `doctor` says "tracked secret-like path" | the node map was renamed to `*.local.json`; it must stay `config/nodes-ring4.json` |
| `build prepare` reports a missing patch | a re-vendor dropped part of the closure — regenerate with the closure script, never hand-copy |
| NCCL "invalid usage" right after start | a routed PF lost or gained an IPv4 RoCE v2 GID — run `site/gate-gid-slot.sh` |
| engine dies: `kernel prompt_ids input mapping shape[0] violates packed ABI constraint` | upstream #1356 (open): a short prompt-logprobs request beside live decodes. Keep `prompt_logprobs`, and `echo`+`logprobs`, off this endpoint until upstream fixes it; run the #1337 parity probe only on a drained ring |
| image build refuses | needs ≥64 GiB MemAvailable and no `spark-ds41f`/`^dsv41-` container: stop the lane first |
| boot log says the engine found a *different* container | `cluster start` refuses to replace an engine from another profile; that is correct — use that profile's own stop |

## Docs in this recipe

| file | contents |
|---|---|
| `site/FROM-ZERO.md` | four wiped nodes → served lane, from this recipe alone |
| `upstream/VENDORED-AT.md` | the pin, the four site patches, and how to re-apply them |
| `upstream/docs/` | upstream's own docs (`setup.md`, `switchless-topology.md`, `memory-profiles.md`, …) |

Provenance, dated changelogs, gate receipts and decision records live on the `dev` branch.