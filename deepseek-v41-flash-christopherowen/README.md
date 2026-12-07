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
`spark-llm`, and the backend keeps answering `deepseek-v41-flash` (see R4 / setting 10).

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

**What is being compared.** "Upstream" here means `christopherowen/spark-ds41f` at the release
tag we deploy from — `spark-ds41f-1126`, commit `890f8654` — not the project's current `main`.
Our copy of that release lives in `upstream/` (the "vendored tree"), with this site's additions
on top. This section compares our tree with the pinned tree, file by file, and then compares the
values inside `config/cluster.json` one setting at a time.

**Terms used throughout.** The *pin* is the release we deploy from — `spark-ds41f-1126` at commit
`890f8654`; changing it is a "re-vendor". A *shape* is a named serving profile: context length,
concurrent requests, batch size, KV-cache size, kernel page size and the flags that go with them,
bundled under a name such as `tp4-ring` or `tp4-ring-4k`. The *site layer* is everything this site
adds on top of upstream's release: a node map, a `site.json`, four small patches to upstream's own
tooling, and the S1 sparknet patch.

**Result.** Of 1,486 files, **10 differ — six upstream files edited and four files added — and
the other 1,476 are byte-identical.** Everything the engine actually runs (the vLLM patch series,
sparknet, TileLang, the scheduler, the CLI, the safety guards) is upstream code, unmodified.
`config/cluster.json` differs in **38 settings** (39 before the `host.home` change described
below); the 15 rows further down cover all of them, one verdict per row.

**How to read the tables.** Each row is one difference, set out as what it is, what upstream
does, why ours exists, and what we recommend. Three verdicts appear:

- **Keep** — the difference is deliberate; adopting upstream's version would lose something we
  rely on.
- **Revert** — upstream's version is better, so we adopt it. "Revert" never means "delete the
  recipe"; it means "use upstream's value".
- **Blocked** — we want upstream's behaviour, but the pinned release does not contain it yet, so
  it waits for a future re-vendor.

**Short version.** One difference was a revert and is already done on `dev` (`host.home`). One is
a switch we cannot make at this pin (`config/site.json`'s `set{}` feature arrived upstream after
1126). Everything else is kept for a concrete reason: this site's network addresses and
interfaces, the 4 KiB-page serving shape this host can run, the measured power optimisation (S1),
and the site layer that makes a vendored copy work at all. Of the four repo-level items, the
December 2026 branch reorg settled three (keep the proxy, keep the guard's list of retired
container names, defer un-vendoring) and left one blocked.

### Files we own outside the vendored tree

| what | what it does and why it is ours |
|---|---|
| `bin/start.sh`, `bin/stop.sh`, `bin/guard.sh`, `site/lane.env` | This recipe's control surface. Upstream's launcher only refuses containers it recognises as its own; this host needs a check that nothing else is already serving — including a container left behind by a retired lane, which would otherwise share the GPUs and port 8000. Upstream's stop leaves a stopped container in place; ours saves each node's engine log first and then removes the container, because that log exists nowhere else. |
| `site/fabric/` | The physical side of the ring: per-node network facts, the committed netplan files (interface addresses, MTU 9000), a read-only preflight check, and an identity check for the NCCL build. Upstream leaves the network to the site; ours is recorded here so a rebuild does not depend on someone's memory. |

### The complete divergence table

Verified twice: at the 2026-12-02 audit (`diff -r` against the pin tree) and again on 2026-12-06,
by comparing every stored file against the pin after the branch reorg.

#### The site layer — five changes inside upstream's tree

Three rows add a file (O1, O4, S1) and two edit one of upstream's own files (O2, O3). A fourth
added file, `upstream/VENDORED-AT.md`, is this recipe's own re-vendor record and is not a change
to upstream's code.

| # | what it is | why it exists | verdict |
|---|---|---|---|
| O1 | **Added:** `config/nodes-ring4.json` — the node map. Four nodes in a cable ring, each node with one cable to each neighbour, and the two ConnectX-7 ports this lane uses (one per neighbour). | Upstream has no map we can use. It refuses to commit any file ending `.local.json` (its secret scan treats that suffix as a possible credential file), and it reserves `config/nodes.json` for the three-node triangle, rewriting that file during `cluster sync`. Ours also records the port selection upstream's example does not: each node has four addressed ConnectX-7 ports and this lane uses two of them, one per neighbour. | **Keep.** No upstream file can hold this. |
| O2 | **Edited:** `spark_ds41f/config.py` — two `git` commands restricted to the current directory (`-- .`). | Before deploying, upstream runs `git status` and `git ls-files` across the whole repository to prove the checkout is clean. Our copy of upstream sits one level down inside `spark-recipes`, so an unrestricted check also sees `model-name-proxy/`, the root docs, the archived lanes and any stray file — and the deployment then refuses forever because the repository looks dirty. Restricting the commands to the vendored directory makes the check mean "this checkout is clean". | **Keep while the tree is vendored.** If we ever deploy from a standalone checkout (R1), the edit becomes unnecessary. |
| O3 | **Edited:** `spark_ds41f/cluster.py` — the "does the deployed commit carry `config/*.json`?" check now looks inside `upstream/`. | `git show <commit>:config/cluster.json` resolves that path from the top of the repository, not from the current directory. Vendored one level down, upstream's check always answered "no", and the first `cluster sync` aborted with "the deployed commit does not carry it". Resolving the path under the checkout's own root fixes it. | **Keep.** Same cause as O2. |
| O4 | **Added:** `config/site.json` — a two-line file naming the serving shape this site is cabled for (`tp4-ring-4k`). | This is the file where a site declares its cabling. Upstream `.gitignore`s it, expecting each operator to create it locally; our nodes deploy from a git checkout, so the file has to be committed (`git add -f`) or every node would fall back to upstream's default shape. | **Keep the file.** Upstream later added a way to put per-site *settings* in it as well (`set{}`), but that arrived after 1126 — see R2. |
| S1 | **Added:** one extra patch in the sparknet build series (`0004`). When the network proxy thread has no work, it sleeps instead of polling. | sparknet's proxy thread normally spins in a tight loop waiting for the next collective, which burns CPU time and therefore power. The patch makes it wait on a GPU-written flag — a "doorbell" the engine rings when there is work — using two Arm instructions (`LDXR` reads the flag, `WFET` suspends the core until it changes). Measured: **19.6 W less at the wall for all four nodes together (−5.1 %) with no latency cost.** | **Keep.** The best-measured change we own. Worth offering upstream as a pull request; if they take it, this patch retires. |

#### The remaining edited files (C1–C3)

| # | file and change | why it exists | verdict |
|---|---|---|---|
| C1 | `config/cluster.json` — 38 settings differ (39 at the audit). | The settings fall into five groups: where the deployment lives, network addresses and interfaces, the 4 KiB serving shape, the served model name, and the power and memory knobs we add. Each has its own verdict in the next table. | Mixed — see the next table. |
| C2 | `upstreams.lock.json` and `manifests/sources/2026-11-26-…-source.json` — the sparknet entry re-pinned to our patched set (`patch_count 1`, `patch_head fbcea699`, `expected_tree 402482c6`). | These two files tell the image build which external sources to use and how many local patches sit on top of each, with hashes. S1 has to be part of the build, so both records must describe the patched tree; upstream records `patch_count 0`. | **Keep while S1 stays.** If S1 lands upstream, both files return to the pin's values unchanged. |
| C3 | `experiments/…/candidate-55/sparknet/series` — the sparknet patch list now contains only `0004`. | Upstream's sparknet v0.6.0 already contains our earlier patches 0001–0003, identically. Listing them again would make the build fail when it applies the series, because `git am` refuses a patch that is already applied. | **Keep** — a mechanical consequence of C2. |

#### `config/cluster.json` settings, one by one

| # | setting (ours vs upstream) | why ours differs | verdict |
|---|---|---|---|
| 1 | `host.home` — each node's home directory. Ours: `$HOME` (adopted 2026-12-06; previously `/home/sdrew`). Upstream: `$HOME`. | A hardcoded path works only while every node runs as the same user. `$HOME` is resolved per node from the username in the node map, so it follows the node instead of a name written down once. | **Reverted on `dev`, 2026-12-06.** Static verification only: `bin/spark doctor` passes and `render spark-0f0b` is byte-identical before and after, so the launch does not change. |
| 2 | `deployment.path` and `deployment.repository` — where the nodes keep this checkout, and from which URL. Ours: this repository, with the app one level down at `…/deepseek-v41-flash-christopherowen/upstream`. Upstream: its own repository at `~/projects/spark-ds41f`. | This is how the vendored tree is deployed and updated, and it is the repository the nodes already pull from. | **Keep.** |
| 3 | `distributed.master_addr` and `.master_port` — the address and port the four engine processes use to find each other at start-up. Ours: `10.69.43.170:29520`, the head node's management address. Upstream: `10.0.1.71:9999`, a documentation address on a different subnet. | It has to be reachable on this network. | **Keep.** It is also one of the values the `set{}` feature could hold later (R2). |
| 4 | Socket interface names — `environment.GLOO_SOCKET_IFNAME`, `environment.TP_SOCKET_IFNAME` and `shapes.tp4-ring.environment.NCCL_SOCKET_IFNAME`. They choose the interface the bootstrapping sockets bind to. Ours: `wlP9s9`, the Wi-Fi link this cluster is managed over. Upstream: `enP7s7`, a wired port. | The wired management port is physically down at this location. This affects only the control-plane sockets; the GPUDirect/RoCE traffic uses the ConnectX-7 ports named elsewhere. | **Keep.** |
| 5 | `shapes.tp4-ring.environment.NCCL_IB_GID_INDEX` — a numeric index selecting which IPv4 RoCE address NCCL uses on each port. Ours: not set. Upstream: `3`. | We let sparknet find the address by subnet instead (`SPARKNET_ROCE_SUBNETS`). An index depends on the order the kernel happens to list IPv4 addresses, which this recipe does not control; if it changes, the ring breaks at start-up with "invalid usage". `site/gate-gid-slot.sh` checks the real state instead of trusting a number. | **Keep absent.** |
| 6 | `shapes.tp4-ring.nodes_config` — which node map the ring shape reads. Ours: `config/nodes-ring4.json`. Upstream: `config/nodes-ring4.local.json`. | A consequence of O1: upstream's filename cannot be committed. | **Keep.** |
| 7 | `shapes.tp4-ring.environment.PYTORCH_CUDA_ALLOC_CONF` on the base shape. Ours: not set. Upstream: `garbage_collection_threshold:0.6`. | Our 4 KiB shape inherits anything set on the base shape, and it needs its own allocator setting (`expandable_segments:True,garbage_collection_threshold:0.6`, set on the child shape only). Leaving the base clean also keeps upstream's qualified 64 KiB shape exactly as they ship it. | **Keep absent** — do not add it to the base. |
| 8 | The `shapes.tp4-ring-4k` shape as a whole — the profile we actually serve: 16 concurrent requests, 8,192-token batches, 10.5 GiB of KV cache, on the stock 4 KiB-page kernel with no memory-saver module. Upstream has no equivalent in `cluster.json`. | Upstream's qualified four-node shape needs the 64 KiB-page kernel plus an out-of-tree memory-saver module — a different kernel line than this host runs. The 4 KiB variant is upstream's own documented fallback for exactly this kernel. | **Keep.** Re-examine only if this host moves to the 64 KiB kernel and memory saver; then upstream's shape covers us and this one retires. |
| 9 | `default_shape` — the shape used when none is named. Ours: `tp4-ring-4k`. Upstream: `tp4-ring`. | Our default should be the shape this host can actually boot. | **Keep.** |
| 10 | `serve_args[*].served-model-name` — the model name clients put in API requests. Ours: `deepseek-v41-flash`. Upstream: `deepseek-v4.1-flash`. | The `model-name-proxy` container presents one stable client-facing name (`spark-llm`) and forwards to this backend name; clients are configured against it. Adopting upstream's name would 404 every completion unless the proxy configuration and the clients changed in the same window. | **Keep** (owner decision 2026-12-06: not yet). |
| 11 | `environment.SPARKNET_ROCE_WFE`, `…_SLICE_US` and `…_DRAIN_US` — three settings for S1: park instead of poll, sleep in 1 ms slices between checks, and keep draining for 2 ms before parking again. Ours: set (`1`, `1000`, `2000`). Upstream: absent. | Upstream does not carry the patch, so it has no such settings; without the patch they do nothing. | **Keep.** |
| 12 | The `glp` block — an optional "steered" variant of the model (GLP-27): a second served name with a small vector file that nudges the model's behaviour, applied at a set strength (`alpha`). Ours: absent. Upstream: present, at `alpha 2.0`. | This lane serves one name. At 1126 a missing steering file is only a warning, so removing the block is the supported way to say "this site does not serve the steered variant". | **Keep absent**, unless we decide to serve the second name. |
| 13 | `host.fan_control` — whether host tooling should expect a fan-control kernel module. Ours: `false`. Upstream: not set (defaults to true). | These nodes have no fan-control module installed (zero DKMS entries). 1126 warns rather than refusing when the module is missing, and later upstream commits make the doctor respect this setting for sites that run without fans. | **Keep `false`.** |
| 14 | `container.expected_labels.local.spark-ds41f.sparknet.tree` — the sparknet source hash stamped on the image, used to verify that a running container matches the pinned sources. Ours: `402482c6…` (what our S1 build produces). Upstream: `17394077…` (no local patches). | The label must match the tree the build produced, or `build check` fails. | **Keep.** |
| 15 | `shapes.tp4-ring.notes` — the free-text note on the base shape. Ours appends one sentence recording this site's port selection ("2-PF subset (`rocep1s0f0`/`f1`), sockets on `wlP9s9`"). | Documentation only: it puts the site's port choice where someone reading the base shape will see it. | **Keep** (prose only, no runtime effect). |

#### Repo-level choices (layout, guard, proxy)

| # | what the difference is | why it exists | verdict |
|---|---|---|---|
| R1 | The upstream project is vendored as a subdirectory of `spark-recipes` rather than checked out at the root of its own repository. | At adoption the repo hosted four serving recipes behind one deployment repository, and a second per-node checkout was judged worse than a subdirectory. | **Deferred.** The branch reorg did not remove the reason: `main` is now a filtered export of `dev`, and the configuration names this repository and this subdirectory, so un-vendoring would change what every node checks out — a deployment change, not a file move. It would remove the need for O2 and O3, but that saving is cosmetic. Revisit only alongside a planned redeploy. |
| R2 | `config/site.json` is committed with `git add -f` because upstream does not track it. | At 1126 the only supported content is the shape, so the file must be committed for every node to resolve the same shape. | **Blocked at this pin.** Upstream later added `set{}`, a section for per-site settings without editing `cluster.json`; commit `50aa26a` is not in `890f8654`, and 1126's `docs/setup.md` documents `site.json` for the shape only. Adopt it in the same change as the next re-vendor, then move `master_addr`, `home`, `deployment.*` and the socket names out of `cluster.json` in one go. |
| R3 | `bin/guard.sh` contains the container-name patterns of all four lanes that have ever served here, including the three archived ones. | Only one lane can have the GPUs and port 8000 at a time. The guard's second job is catching a container left behind by a lane we retired; those names are how it recognises one. | **Declined at the reorg — keep the list.** Collapsing it to "is `spark-ds41f` running" would be a separate change with its own verification, and it would let a forgotten container half-launch this lane. |
| R4 | `model-name-proxy` is a small nginx container that presents one stable client-facing model name (`spark-llm`) and forwards to whatever the lane serves (`deepseek-v41-flash`). | It exists so client configuration does not change when the engine or the served name does. | **Keep** (owner decision 2026-12-06). The audit's "archive it — there is only one lane left" was declined: the stable name is a client contract independent of lane count, and removing it is a coordinated client change, not a reorg side effect. The risk stands: `BACKEND_MODEL` must match setting 10, and a stale value 404s every completion — check `model-name-proxy/.env` after any served-name change. |

### Upstream recheck — 2026-12-06

The pin is still the right one. What changed upstream since the 2026-12-02 audit:

| | |
|---|---|
| latest promoted release | **still `spark-ds41f-1126`** (2026-11-26). No newer `spark-ds41f-*` tag or release; `candidate-54` / `candidate-73` are older pre-releases. |
| `main` drift | tip `4cc0b8c8`, **49 commits past the pin**, 10 of them since the audit's `18fd762c`. Of those, the only build/serve input touched is `config/release-tests.json` (+1 line) — no `cluster.json`, lock, release lock, `docker/` or `requirements/` change, so **same image and same serve args**. |
| composition | host tooling and docs only: fan-control installer + driver-refusal handling (now follows `host.fan_control`, #1355/#1358), `configure-time-sync` and a hardware-clock warning in `doctor` (#1364), `sync_node_map --hostname` (#1344), onboarding/GLP warning lines, and new `TODO.md` levers. |
| next release | **imminent** — upstream said benching started 2026-12-01 and a release follows (forum [p235](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/235)); `candidate-78` qualification is in flight ([#1360](https://github.com/christopherowen/spark-ds41f/pull/1360), forum [p251](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/251)). **Do not re-vendor to `main` now** — re-pin when the tag ships. |
| 4 KiB pool PR | [#1348](https://github.com/christopherowen/spark-ds41f/pull/1348) is **closed, not merged**. Nothing upstream replaces `expandable_segments` on 4 KiB pages, so setting 7 stays exactly as it is. |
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
| served name `deepseek-v41-flash` (setting 10) | **kept** — it follows the proxy's `BACKEND_MODEL`. |
| `host.home` `/home/sdrew` (setting 1) | **reverted 2026-12-06** — `$HOME` now, `doctor` OK and `render` byte-identical. |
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