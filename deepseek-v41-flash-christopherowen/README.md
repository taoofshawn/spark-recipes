# deepseek-v41-flash-christopherowen — operations README

This recipe serves **DeepSeek-V4.1-Flash, 1221 release**
([`deepseek-ai/DeepSeek-V4.1-Flash-1214`](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1214),
pinned at snapshot `8108c1f4`, MIT licence) on this cluster's **four-node switchless ring**, using
[`christopherowen/spark-ds41f`](https://github.com/christopherowen/spark-ds41f): vLLM across four
GPUs (tensor-parallel size 4), sparknet's one-shot ring collectives for inter-node traffic, and
the TileLang kernel family. The weights are stock — nothing is quantised, merged or otherwise
modified by us — and there is no separate draft model: the speculative-decoding machinery
(DSpark) and the Engram tables ship inside the checkpoint.

It is the only serving lane in this repository; the other four-node lanes are archived under
`.archived/2026-12-archive/` on `dev` and nothing here reads them. The `model-name-proxy`
container stays on purpose (owner decision, 2026-12-06): clients keep calling the stable name
`spark-llm`, and the backend keeps answering `deepseek-v41-flash` (see
[repository-level choices](#repository-level-choices)).

## Contents

- [Lane summary](#lane-summary)
- [Reading this document](#reading-this-document)
- [Host baseline and serving shape](#host-baseline-and-serving-shape)
- [How this recipe differs from upstream](#how-this-recipe-differs-from-upstream)
  - [Files this recipe adds or edits](#files-this-recipe-adds-or-edits)
  - [Serving settings that differ](#serving-settings-that-differ)
  - [Repository-level choices](#repository-level-choices)
  - [Control surface and host scripts](#control-surface-and-host-scripts)
- [Upstream status](#upstream-status)
- [Host settings and their owners](#host-settings-and-their-owners)
- [The cluster](#the-cluster)
- [Starting and stopping](#starting-and-stopping)
- [Checks before any measurement](#checks-before-any-measurement)
- [Troubleshooting](#troubleshooting)
- [Where to read more](#where-to-read-more)

## Lane summary

| | |
|---|---|
| upstream pin | **`spark-ds41f-1221`** → commit `4167330a5e` (details in `upstream/VENDORED-AT.md`) |
| vendored tree | `upstream/` — 1,237 tracked files: 1,229 from the pin (1,226 byte-identical, 3 site-edited), 8 site-added (the 3 O-files and the 5 files of the temporary SparkNet patch) |
| image | **`spark-ds41f:1221-sparknet-stability`** — the 1221 release plus the site-temporary SparkNet patches (below); built locally on a node with `upstream/bin/spark build image` (not pulled from a registry); five source-tree labels, only `sparknet` differs from the release (`4e83dcdd…`). The unpatched `spark-ds41f:1221` and `spark-ds41f:1214` stay on the nodes as rollback images |
| shape | `tp4-ring` — 1M-token context, 32 concurrent requests, 18,624-token batches, 16.5 GiB KV cache per rank (upstream's `2026-12-21-spark-ds41f-1221-tp4` suites qualify this shape; our own receipt re-measures on the first run) |
| host | `7.0.0-1019-nvidia-64k` (64 KiB pages), `kho=off`, driver `580.178.04`, memory saver `0.4.1`; `7.0.0-1019-nvidia` (4 KiB) is the retained rollback entry |
| control | `./bin/start.sh` → `upstream/bin/spark --cluster-config config/cluster.json cluster start` |
| endpoint, direct | `http://10.69.43.170:8000/v1`, model `deepseek-v41-flash` |
| endpoint, stable name | `http://10.69.43.170:4000/v1`, model `spark-llm` — the `model-name-proxy` forwards to `:8000` |
| container | one name on every node: `spark-ds41f` |

## Reading this document

| term | what it means here |
|---|---|
| **recipe** / **lane** | This directory. Everything needed to serve one model on this four-node cluster: a pinned copy of upstream's code, a launcher/stopper/guard, the network facts, the host checks and these docs. |
| **upstream** | `christopherowen/spark-ds41f`, the open-source project this recipe builds on. |
| **the pin** | The exact upstream release we deploy from: tag `spark-ds41f-1221`, commit `4167330a5e`. We never track upstream's `main`; moving the pin is a deliberate, tested change called a **re-vendor**. |
| **vendored tree** | Our copy of that release, checked into this repository under `upstream/`, with this site's layer of changes on top. |
| **shape** | A named serving profile: context length, how many requests may run at once, batch size, KV-cache size, kernel page size and the flags that follow from them. `tp4-ring` is the one this lane serves; `tp4-ring-4k` is a retained rollback profile. |
| **site layer** | Everything this site adds to upstream's release: the node map, `config/site.json`, the small edits to upstream's tooling and the re-vendor record, all listed under [files this recipe adds or edits](#files-this-recipe-adds-or-edits). |
| **host** vs **engine** | The *host* is the four machines' operating system, kernel, network configuration and clock settings. The *engine* is the model-server processes inside the container. A change to one is not a change to the other. |
| **rank**, **head**, **worker** | The four machines are ranks 0–3. Rank 0, the *head*, runs the API server and is where every command in this document runs; ranks 1–3 are *workers*. |
| **container** | One Docker container per machine, all named `spark-ds41f` (not one per rank). Stopping the lane removes them. |

## Host baseline and serving shape

The host runs upstream's pinned kernel pair (`upstream/config/kernel-trial.json`):
`7.0.0-1019-nvidia-64k` (64 KiB pages) with driver `580.178.04`, `kho=off` on the command line,
and the MOK-enrolled memory saver (`dgx-spark-memory-saver 0.4.1`, packing `Y`). The retained
`7.0.0-1019-nvidia` entry (4 KiB pages) boots only for a deliberate rollback.

**Why `kho=off`.** The 7.0 kernel is built with `CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y` and
`CONFIG_CMA_SIZE_MBYTES=0`. Its Kexec HandOver scratch pages stay migrate-CMA without being
counted, so long-term pins such as `ibv_reg_mr` fail with `ENOMEM` under memory pressure — which
breaks switchless-ring NCCL/RoCE — and ~7.2 GiB more RAM is reserved at boot. `kho=off` on the
kernel command line fixes both; DGX OS 26.09.2 supplies it through the `nvidia-spark-grub-kho`
package.

**The served shape** is `tp4-ring`, upstream's own qualified four-node profile: 32 concurrent
requests, 16.5 GiB KV per rank, measured at 16,126,901 tokens (15.38×) at 32 sequences.
`site/lane.env` carries `SHAPE="tp4-ring"` and `SHAPE_UNQUALIFIED=0` and the applier defaults to
it, so `cluster start` needs no `--unqualified-shape`. Do not raise `max_num_seqs` above ~42: the
greedy verification head's compact array is 256 rows, and 32 sequences use 192 of them
(upstream #1386).

**The retained rollback** is `tp4-ring-4k` (16 concurrent requests, 8,192-token batches,
10.5 GiB KV, the 4 KiB fallback kernel, no memory saver). Nothing selects it at start-up; a
rollback is an explicit operation — regenerate with
`RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30`, set `SHAPE="tp4-ring-4k"` and
`SHAPE_UNQUALIFIED=1` in `site/lane.env`, repoint GRUB and reboot. That shape is unqualified: no
upstream benchmark covers it. Open item F1 deletes it once the 64 KiB shape has been healthy for
a settled period.

## How this recipe differs from upstream

**Scope.** Our tree against upstream at the pin, file by file, and then the values inside
`config/cluster.json` one setting at a time.

**Result.** Of the 1,237 files tracked under `upstream/`, 1,229 come from the pin: **1,226 are
byte-identical, three are edited, and eight are ours** (`config/nodes-ring4.json`,
`config/site.json`, the re-vendor record `VENDORED-AT.md`, and the five files of the temporary
SparkNet patch under `experiments/2026-12-24-site-sparknet-stability/`). Everything the engine
runs — the vLLM seam patch series, `packages/spark_ds41`, TileLang, the scheduler, the CLI, the
safety guards — is upstream code at the pin; sparknet is the pin's series plus the three post-pin
SparkNet fixes described below (also upstream's, from `candidate-89`). Since 1214 the last
carried fix (O5) is upstream's own, so the site edits are the three tooling/path fixes below plus
that temporary patch. `config/cluster.json` differs from the release's own profile in **34 leaf
values**, each accounted for in the second table below.

**Re-verifying.** Flatten both files to leaf key/value pairs and diff them:
`upstream/releases/spark-ds41f-1221/cluster.json` (the release's profile, untouched) against
`upstream/config/cluster.json`. Same method, same totals: 10 changed, 14 added (`deployment.branch`,
`host.fan_control`, and the 12-leaf `tp4-ring-4k` rollback block) and 10 removed (the 9-leaf `glp`
block — upstream re-introduced one at 1221, naming the community
`msuiche/DeepSeek-V4.1-Flash-1214-msuiche-cyber-GLP-L40` vector this lane never serves — and
`upstreams_config`). For the tree itself, compare blob hashes against the pin rather than
file contents — `git --git-dir=<upstream.git> ls-tree -r <pin>` against
`git ls-files -s -- deepseek-v41-flash-christopherowen/upstream`. That is the comparison the
counts above come from; it is also how a re-vendor proves it dropped nothing.

**How to read the tables.** Every row is kept; the last sentence of each row names the condition
under which it retires.

### Files this recipe adds or edits

| # | file | what we change, and why it is ours |
|---|---|---|
| O1 | **Added:** `config/nodes-ring4.json` — the node map. Four nodes in a cable ring, each node with one cable to each neighbour, and the two ConnectX-7 ports this lane uses (one per neighbour). | Upstream has no map we can use. It refuses to commit any file ending `.local.json` (its secret scan treats that suffix as a possible credential file) and reserves `config/nodes.json` for the three-node triangle, rewriting that file during `cluster sync`. Ours also records the port selection upstream's example does not: each node has four addressed ConnectX-7 ports and this lane uses two of them, one per neighbour. |
| O2 | **Edited:** `spark_ds41f/config.py` — both `git` commands restricted to the current directory (`-- .`). | Before deploying, upstream runs `git status` and `git ls-files` across the whole repository to prove the checkout is clean. Our copy of upstream sits one level down inside `spark-recipes`, so an unrestricted check also sees `model-name-proxy/`, the root docs and any stray file, and the deployment then refuses permanently because the repository looks dirty. The scoped form answers the question the check is actually asking. |
| O3 | **Edited:** `spark_ds41f/cluster.py` — the "does the deployed commit carry `config/*.json`?" check resolves paths under `upstream/`. | `git show <commit>:config/cluster.json` resolves that path from the top of the repository, not from the current directory. Vendored one level down, upstream's check always answered "no" and the first `cluster sync` aborted with "the deployed commit does not carry it". Resolving the path under the checkout's own root fixes it. Same cause as O2. |
| O4 | **Added:** `config/site.json` — a two-line file naming the serving shape this site is cabled for (`tp4-ring`). | This is the file where a site declares its cabling. Upstream `.gitignore`s it and expects each operator to create it locally; our nodes deploy from a git checkout, so the file has to be committed (`git add -f`) or every node would fall back to `default_shape`. At 1214 it can also carry per-site `set{}` values (see R2); ours holds the shape only, on purpose. |

`upstream/VENDORED-AT.md` is the third added file: this recipe's own re-vendor record and re-apply
recipes, not a change to upstream's code. **O5 retired at 1214:** PR #1389 is merged upstream, so
`packages/spark_ds41` and `upstreams.lock.json` are the pin's own bytes and the sink-quarantine
fix needs no site file.

**Temporary SparkNet patch (2026-12-24).** `experiments/2026-12-24-site-sparknet-stability/`
adds three SparkNet patches from upstream's `candidate-89` pre-release (0006/0007/0010) on top of
1221's five — the fixes with which upstream closed
[issue #1490](https://github.com/christopherowen/spark-ds41f/issues/1490). They change the active
source manifest's sparknet record, the root `upstreams.lock.json` and the `sparknet` tree label
(`4e83dcdd…`), and they set the image to `spark-ds41f:1221-sparknet-stability`; the other four
tree labels stay the 1221 release's. Remove the folder, revert the sparknet manifest/lock record
and re-point `site/lane.env` when a promoted release carries the fixes.

### Serving settings that differ

| setting (ours vs upstream) | why ours differs |
|---|---|
| `deployment.path`, `.repository` and `.branch` — where the nodes keep this checkout, from which URL, and which branch a deployable commit must be on. Ours: this repository, the app one level down at `…/deepseek-v41-flash-christopherowen/upstream`, branch `main`. Upstream: its own repository at `~/projects/spark-ds41f`, branch `main`. | This is how the vendored tree is deployed and updated, and it is the repository the nodes already pull from. `cluster sync` accepts only a commit reachable from that branch and `bin/start.sh` refuses a checkout on another branch, so the branch is the deploy gate rather than a serve input — it appears in no rendered launch. A declared validation window may run from `dev`; a two-line flip-back commit returns both values to `main` before promotion. |
| `distributed.master_addr` and `.master_port` — the address and port the four engine processes use to find each other at start-up. Ours: `10.69.43.170:29520`, the head node's management address. Upstream: `10.0.1.71:9999`, a documentation address on a different subnet. | It has to be reachable on this network. It is also one of the values the `set{}` feature could hold later (R2). |
| `environment.GLOO_SOCKET_IFNAME`, `environment.TP_SOCKET_IFNAME` and `shapes.tp4-ring.environment.NCCL_SOCKET_IFNAME` — the interface the bootstrapping sockets bind to. Ours: `wlP9s9`, the wireless link this cluster is managed over. Upstream: `enP7s7`, a wired port. | The wired management port is physically down at this location. This affects only the control-plane sockets; the GPUDirect/RoCE traffic uses the ConnectX-7 ports named elsewhere. |
| `shapes.tp4-ring.nodes_config` — which node map the ring shape reads. Ours: `config/nodes-ring4.json`. Upstream: `config/nodes-ring4.local.json`. | A consequence of O1: upstream's filename cannot be committed. |
| `serve_args[*].served-model-name` — the model name clients put in API requests. Ours: `deepseek-v41-flash`. Upstream: `deepseek-v4.1-flash`. | The `model-name-proxy` presents one stable client-facing name (`spark-llm`) and forwards to this backend name; clients are configured against it. Adopting upstream's name would 404 every completion unless the proxy configuration and the clients changed in the same window. Kept by owner decision 2026-12-06. |
| `container.image` and the tree labels. Ours: `spark-ds41f:1221-sparknet-stability`; four labels are the 1221 release's and `sparknet.tree` is `4e83dcdd…` (1221 plus the temporary SparkNet series). Upstream: `spark-ds41f:1221` with sparknet `252987a9…`. | The image tag differs because we build it locally from this tree; the only source-label difference is the temporary sparknet patch. The previous `spark-ds41f:1221` and `spark-ds41f:1214` remain as rollback images. |
| `host.fan_control` — whether host tooling should expect a fan-control kernel module. Ours: `false`. Upstream: not set in `cluster.json` (defaults to true; 1214's docs put it in `site.json` `set{}`). | The fan-control module is **EC-refused** on this firmware (`0x03000d07`): the driver's probe/write path is not answered, and the documented floor writes fail even with the MOK key enrolled. The MOK key *is* enrolled (the memory saver loads), so this is not a pending enrollment. `doctor` respects the setting for sites that run without fan control instead of warning on every run. Re-test only if NVIDIA ships an EC firmware that restores the write path or the driver grows one. |
| The `glp` block — an optional "steered" variant of the model: a second served name with a small vector file that nudges the model's behaviour, applied at a set strength (`alpha`). Ours: absent. | Upstream ships one again at 1221 (the community `msuiche/DeepSeek-V4.1-Flash-1214-msuiche-cyber-GLP-L40` vector), so this is a divergence again; the block would have every node fetch a steering vector this lane never serves. Kept absent unless we decide to serve the second name. |
| `upstreams_config` — an optional override naming a separate source lock. Ours: absent. Upstream's release profile: `releases/spark-ds41f-1221/upstreams.lock.json`. | With no override the build reads the tree's own `upstreams.lock.json` — identical to the release lock at 1221, now that O5 retired. The release-lock copy is left untouched as the rollback reference. |
| `shapes.tp4-ring-4k` — a site-added shape extending `tp4-ring`: 16 concurrent requests, 8,192-token batches, 10.5 GiB KV, the retained 4 KiB fallback kernel, no memory-saver module, and `speculative.copy_drafts_max_drafts: 30`. Upstream has no equivalent in `cluster.json`. | It is the retained rollback and is selected only by an explicit regeneration plus a `site/lane.env` flip (see [host baseline and serving shape](#host-baseline-and-serving-shape)). The `30` caps the compressor-state ring at 32 rows and removes the KV-block padding of upstream #1391: the same 10.5 GiB pool held 10,394,503 tokens (9.91×) at `31` and 12,032,860 (11.48×) at `30`. At 1214 the base `tp4-ring` also ships `30`, so the override is now the shape's explicit record rather than a divergence. Open item F1 deletes the shape after a soak. |
| `shapes.tp4-ring.notes` — the free-text note on the base shape. Ours appends one sentence recording this site's port selection ("2-PF subset (`rocep1s0f0`/`f1`), sockets on `wlP9s9`"). | Documentation only: it puts the site's port choice where someone reading the base shape will see it. No runtime effect. |

### Repository-level choices

| # | what the difference is | why it exists and what we decided |
|---|---|---|
| R1 | The upstream project is vendored as a subdirectory of `spark-recipes` rather than checked out at the root of its own repository. | A second per-node checkout was judged worse than a subdirectory. **Deferred:** `main` is a filtered export of `dev` and the configuration names this repository and this subdirectory, so un-vendoring would change what every node checks out — a deployment change, not a file move. It would remove the need for O2 and O3, which is the only saving. Revisit only alongside a planned redeploy. |
| R2 | `config/site.json` is committed with `git add -f` because upstream does not track it. | The pin supports `set{}` in that file for the values that name a site without a commit (`distributed.master_addr`, `host.home`, `host.fan_control`, `deployment.{path,repository,branch}` and the three socket interfaces). **Available at this pin, deliberately deferred:** `bin/start.sh`'s drift check reads `cluster.json` directly, and moving four groups of values into a git-ignored file in the same change as an engine re-base would put two variables in flight at once. Adopt `set{}` in a change of its own, then shrink `cluster.json` to the shape and the switches. |
| R3 | `bin/guard.sh` keeps the container-name patterns of all four lanes that have ever served here, including the three archived ones. | Only one lane can have the GPUs and port 8000 at a time. The guard's second job is catching a container left behind by a lane we retired, and those names are how it recognises one. **Kept:** collapsing the list to "is `spark-ds41f` running" would be a separate change with its own verification, and it would let a forgotten container half-launch this lane. |
| R4 | `model-name-proxy` is a small nginx container that presents one stable client-facing model name (`spark-llm`) and forwards to whatever the lane serves (`deepseek-v41-flash`). | It exists so client configuration does not change when the engine or the served name does. **Kept** (owner decision 2026-12-06): the stable name is a client contract independent of lane count, and removing it is a coordinated client change, not a side effect of anything else. `BACKEND_MODEL` must match the served name — a stale value 404s every completion, so check `model-name-proxy/.env` after any served-name change. |

### Control surface and host scripts

| what | what it does and why it is ours |
|---|---|
| `bin/start.sh`, `bin/stop.sh`, `bin/guard.sh`, `site/lane.env` | This recipe's control surface. Upstream's launcher only refuses containers it recognises as its own; this host needs a check that nothing else is already serving — including a container left behind by a retired lane, which would otherwise share the GPUs and port 8000. Upstream's stop leaves a stopped container in place; ours saves each node's engine log first and then removes the container, because that log exists nowhere else. |
| `site/fabric/` | The physical side of the ring: per-node network facts, the committed netplan files (interface addresses, MTU 9000), a read-only preflight check, and an identity check for the NCCL build. Upstream leaves the network to the site; ours is recorded here so a rebuild does not depend on someone's memory. |

## Upstream status

The pin is `spark-ds41f-1221`. It is a **bench-qualified release**: unlike 1214 it ships its own
tp4-ring benchmark suites (`2026-12-21-spark-ds41f-1221-tp4`), so shapes name a current reference
again. It makes Engram cache fingerprinting the default (#1407) and leaves vLLM on `0.35` with
the site's whole seam-patch series (44 patches) carried through. The weights are unchanged —
the 1214 checkpoint (`8108c1f4`) is still what serves. The upstream record lives in
`upstream/VENDORED-AT.md`.
Three upstream faults shape how this lane is operated, and each has a check or a rule in
[Troubleshooting](#troubleshooting):

- **#1036 — XID 43 engine deaths.** The driver reports an illegal or unspecified GPU launch and
  the whole engine dies with it. Several external sites report it on both 4 KiB and 64 KiB
  kernels; a root cause is not established. The four engine logs are the only evidence, which is
  why `bin/stop.sh` captures them before removing containers.
- **#1356 and #1394 — `prompt_logprobs` beside a live decode.** A short request asking for prompt
  log-probabilities kills the engine with a packed-ABI shape mismatch on `prompt_ids`; #1394 is a
  second crash in the same path when that parameter is on. Keep `prompt_logprobs`, and `echo` +
  `logprobs`, off this endpoint, and run probes that send them only with the lane idle.
- **#1388 / #1389 / #1392 — the sink-quarantine crash.** Fixed upstream since 1214 (PR #1389
  merged); `spark-ds41f:1214` — the current rollback — carries the fix, `spark-ds41f:1209-o5`
  carries the same fix as the site's own O5 patch, and the older bare `spark-ds41f:1209` still
  has the crash.
- **#1490 — silent tp4-ring DirectMesh hang (1221).** Closed upstream on 2026-12-24, fixed in
  the `candidate-89` pre-release by SparkNet #15 (the DirectMesh wait ignored
  `SPARKNET_ROCE_TIMEOUT_MS` and timed out at 10 s) and #16 (the ring4 relay slept on an untimed
  futex under host wake, so a late rank's data was never forwarded and the allgather timed out),
  plus the failed-worker wait release. This lane carries those three SparkNet patches on 1221
  for as long as the release remains the pin (see `VENDORED-AT.md`).

## Host settings and their owners

Two of these settings (H1, H2) are applied by a separate `ansible-sparks` repository, which
versions their unit files; a re-image run of that play restores both, but nothing in *this* repo
applies them. H3 is this repo's own.

| # | setting | what it does | measured | recommendation |
|---|---|---|---|---|
| H1 | `cpu-clocks.service` | Caps the ten fast CPU cores (`cpu5-9,15-19`) at 3.0 GHz instead of 3.9 GHz (`auto_select=0`, governor `performance`, so they do not idle down either); the efficiency cores are untouched. Stopping the service restores 3.9 GHz. | Strong. At two-way tensor parallelism the cap kept throughput level (its TEB metric 91/88 vs 91/90) while peak temperatures fell from 84.2/78.5 and 89.7/78.0 °C to 67.5/65.1 and 71.9/63.7 °C, and energy per run fell from 41.9/60.6 Wh to 38.5/53.2 Wh. | **Keep.** It is the best-evidenced thermal change we have (−16.7 °C peak, −11 % energy, no throughput cost). The unit is versioned in `ansible-sparks` (`roles/cpu-clocks/templates/`). |
| H2 | `nvidia-gpu-clocks.service` | Enables GPU persistence mode and locks the GPU core clock to a 2.0 GHz maximum (`nvidia-smi -pm 1`, `-lgc 250,2000`; stock boost is about 3.0 GHz). | Only that the setting is applied. There is no A/B against stock, so the cost is unknown — it may be giving away up to a third of the GPU's boost headroom. | **Keep for now, but treat it as unproven.** Either A/B it against stock or narrow the range. Stopping the service restores the stock clock (`-rgc`). |
| H3 | `iommu.passthrough=1` | Tells the kernel to use identity mapping (no address translation) for the ConnectX-7 NICs' direct memory access. Installed as a GRUB drop-in named `zz-tp4-perf.cfg`: the `zz-` prefix makes it sort after the vendor's `iommu.cfg`, and the kernel honours the last `iommu.passthrough=` it sees on the command line. | Applied and verified: the command line carries both `=0` (the vendor's) and `=1` (ours), and the ConnectX-7 devices report `identity` in `iommu_group/type`. The throughput benefit has never been measured. | **Keep, and measure it.** It removes a translation layer from the fabric path; whether that is worth anything is the open question, and one A/B (boot `=0`, bench, boot `=1`, bench) closes it. `site/fabric/preflight.sh` warns when the cmdline token or the CX7 `identity` state is missing; `tp4-iommu.sh --status` is the authoritative check. |

**Boot survival — verified 2026-12-12.** The host-baseline migration rebooted every node about ten
times (kernel swaps, firmware capsules, full AC power cycles), and all three settings came back on
all four nodes: `cpu-clocks` active with the P-core cap at 3.0 GHz, `nvidia-gpu-clocks` applied its
`-lgc 250,2000` at boot, and `iommu.passthrough=1` on every command line with `identity` on all
four CX7 ports. `nvidia-smi --query-gpu=clocks.max.sm` reads the hardware 3003 MHz regardless of
the lock on driver `580.178.04`, so it is not a reliable lock readback: verify from the journal
plus a load probe. Nothing is re-applied automatically — the `ansible-sparks` play (H1/H2) and the
recipe's own `tp4-iommu.sh --apply` (H3) are explicit `FROM-ZERO.md` §1–§2 steps.

## The cluster

| rank | node | management IP | role |
|---|---|---|---|
| 0 | `spark-0f0b` | 10.69.43.170 | head — runs the API server and every command in this document |
| 1 | `spark-6d14` | 10.69.43.171 | worker |
| 2 | `spark-6d90` | 10.69.43.172 | worker |
| 3 | `spark-6d24` | 10.69.43.173 | worker |

The four nodes are cabled in a ring (0→1→2→3→0) with QSFP56 cables; there is no switch. Each
cable presents two PCIe "views" (physical functions) per host, so the committed netplan on every
node addresses four ConnectX-7 ports, with jumbo frames (MTU 9000). **This lane uses two of those
four ports** (`rocep1s0f0`, `rocep1s0f1`), one per neighbour, because sparknet's four-node ring
profile expects a single path per neighbour. The host keeps all four ports configured, and the
preflight still verifies that contract.

## Starting and stopping

All commands run **on the head node**, from this recipe's directory in the nodes' checkout
(`~/code/spark-recipes/deepseek-v41-flash-christopherowen`).

```bash
./bin/start.sh --dry-run     # checks only: prints the exact command it would run
./bin/start.sh               # guard, then launch and wait for readiness
./bin/stop.sh                # save logs, stop, remove the containers, verify they are gone
```

**Which branch the nodes are on is part of the contract.** `site/lane.env` `DEPLOY_BRANCH` and
`config/cluster.json` `deployment.branch` must name the same branch, and the checkout must be on
it: `cluster sync` refuses a commit that is not reachable from `origin/<that branch>`, and
`bin/start.sh` refuses to launch from another branch or from a checkout with tracked
modifications. It is **`main` for the promoted serving tree**. A declared validation window may
temporarily run both values on `dev`; the flip-back commit returns them to `main` before the
promotion, so the promoted tree — and therefore the nodes' `main` — carry the deployed recipe.

**`./bin/start.sh`** first runs `bin/guard.sh`, which asks each node whether anything else is
already serving. If any container is running — including one left behind by a retired lane — or
port 8000 is taken, it refuses. If a node cannot be reached it also refuses, the fail-closed
default, unless you pass `--allow-unreachable`. It then checks that `site/lane.env` and the
vendored `config/cluster.json` agree on pin, image, shape, container name and deployment branch,
and finally runs upstream's launcher with `--apply --replace`, plus `--unqualified-shape` when
`site/lane.env` sets `SHAPE_UNQUALIFIED=1` (only the `tp4-ring-4k` rollback does; `tp4-ring` needs
no flag) — the flag acknowledges that no upstream benchmark covers that shape.

**`./bin/stop.sh`** saves each node's engine log into `logs/` **before** stopping, then stops the
lane and **removes** the four containers — a stopped container would block the next start, and
leaving one behind would make "delete this recipe at any time" false in practice.
`--keep-containers` skips the removal when you need to inspect a stopped container.

Upstream's `cluster start` does the rest: it compacts host memory, arms a startup guard that
aborts the launch if free memory drops below **5 GiB** (sampled every 0.25 s), starts workers 1,
2 and 3 in parallel and then rank 0 alone, waits up to **3,600 s** for `/v1/models`, then swaps
in a steady guard that protects **3 GiB** sampled every 2 s. The guards are systemd units named
`spark-ds41f-memguard.service` on each node.

## Checks before any measurement

```bash
site/gate-gid-slot.sh          # each ring port must carry exactly one IPv4 RoCE v2 address (GID)
site/fabric/preflight.sh       # read-only host checks; safe to run while the lane is serving
```

The first script exists because NCCL finds its peers by RoCE address (GID) on each port. A port
with zero or two IPv4 GIDs makes NCCL choose wrongly or fail at start-up with "invalid usage";
the script names the port to fix. The second checks the committed network configuration, MTU,
kernel and driver, and the identity of the NCCL library in the image; it also warns — without
failing — on chrony/time-sync drift (the EC clock-latch trigger) and on a missing H3 IOMMU
passthrough.

Then, once `/v1/models` returns 200: confirm the model identity (`deepseek-v41-flash`, context
length 1,048,576), run a chat round-trip, a forced tool call with thinking enabled, an emoji/CJK
probe (decode corruption), check for zero `NCCL WARN` lines in all four logs, and run one
~993K-token prefill. The measured receipts for each live in `research.md` on `dev`.

## Troubleshooting

| symptom | cause and fix |
|---|---|
| `cluster start` refuses: "no release benchmark qualifies this shape" | Expected only for the `tp4-ring-4k` rollback (`site/lane.env` sets `SHAPE_UNQUALIFIED=1`). The served `tp4-ring` is upstream's own qualified shape and needs no flag; seeing this while serving `tp4-ring` means the shape flip did not take. |
| a node reports 4096-byte pages | It booted the retained 4 KiB fallback (`7.0.0-1019-nvidia`) instead of the 64 KiB default — correct only if you deliberately rolled back to `tp4-ring-4k`. Serving `tp4-ring` on it is refused; check `grep -A1 GRUB_DEFAULT /etc/default/grub.d/zz-spark-kernel-trial.cfg`, `sudo update-grub`, reboot. |
| 'kho=off' missing from /proc/cmdline | `nvidia-spark-grub-kho` is not installed or its parameter is not applied — RDMA registration fails under memory pressure and ~7.2 GiB stays reserved. Take the DGX OS 26.09.2 OTA (the package ships with it), `sudo update-grub`, reboot; upstream `docs/recovery.md#kernel`. |
| It refuses because something else is serving | Upstream's own check only knows its own container names. The refusal comes from this recipe's `bin/guard.sh`, which also knows the archived lanes' patterns; never launch with `upstream/bin/spark` by hand. |
| `cluster sync` says "the deployed commit does not carry it" | The site patch that scopes the deployed-commit check to the vendored tree (O3) was lost in a re-vendor — re-apply it per `upstream/VENDORED-AT.md`. |
| `doctor` says "tracked secret-like path" | The node map was renamed to something ending `.local.json`; upstream's secret scan treats that suffix as a credential file. It must stay `config/nodes-ring4.json`. |
| `build prepare` reports a missing patch | A re-vendor dropped part of the patch closure. Regenerate it with the closure tooling (`dev-tools/vendor/closure/` on `dev`), never hand-copy. |
| NCCL "invalid usage" right after start | A ring port gained or lost its IPv4 RoCE address. Run `site/gate-gid-slot.sh`. |
| Engine dies with `prompt_ids input mapping shape[0] violates packed ABI constraint` | Upstream #1356 (open): a short prompt-logprobs request beside live decoding. Keep `prompt_logprobs` and `echo`+`logprobs` off this endpoint, and run probes that send them only with the lane idle. |
| An engine dies with no request-level error, and the log carries an XID 43 line | Upstream #1036 (open): the driver reports an illegal GPU launch and the engine dies with it. No root cause is established. Preserve all four engine logs (`./bin/stop.sh` captures them before removing the containers), then restart. |
| Engine dies after repeating `No available shared memory broadcast block found in 60 seconds`, with `[sparknet-mesh …] … roce_mesh_allgather_ring timeout` in the rank logs and no Xid | Upstream #1490, fixed in `candidate-89`; carried here by the temporary SparkNet patches. `spark-ds41f:1221-sparknet-stability` is the fixed image — check the `local.spark-ds41f.sparknet.tree` label is `4e83dcdd…`, capture the four logs with `./bin/stop.sh`, then restart with `./bin/start.sh`. |
| Image build refuses | It needs at least 64 GiB of available memory and no `spark-ds41f` or `^dsv41-` container. Stop the lane first. The build also pulls the ARM64 base image (`docker.io/vllm/vllm-openai@sha256:3b2e7471…`, several GB) and compiles the `packages/spark_ds41` wheel, so give it network and time. |
| `cluster start` refuses: "the nodes run different kernels" | Every rank must report the same `uname -r` and page size. One node booted into the other kernel of the pinned pair is enough to refuse; boot them all into `7.0.0-1019-nvidia-64k` (the retained `7.0.0-1019-nvidia` is only for a deliberate `tp4-ring-4k` rollback). |
| Start prints "still starting after Nm" every minute | The launcher reports the head rank's latest log line while it waits. A first start compiles every kernel and can take ~45 minutes; leave it running rather than starting a second one. |
| Head log: `msgspec.ValidationError: Expected \`object \| null\`, got \`str\`` then `AsyncLLM output_handler failed` | [#1388](https://github.com/christopherowen/spark-ds41f/issues/1388) on a **pre-1214 image** (`spark-ds41f:1209`, two releases back now): a numerically corrupt request reached the quarantine path, which crashes the APIServer — the cluster is down until it restarts. Preserve the four logs, restart with `./bin/stop.sh` (removes) and `./bin/start.sh`. The fix is upstream since 1214 (PR #1389), so seeing this on `spark-ds41f:1214` or `:1221` means a stale/mismatched image — check `docker ps` against `site/lane.env` `IMAGE`. |
| A request comes back with `code: numerical_corruption`, `retryable: true`, and the engine stays up | **That is the #1389 behaviour working** (upstream since 1214): the corrupt request was isolated instead of killing rank 0. Retry it; if it repeats on the same prompt, record the request and report — the underlying numerical event is #1388's subject, not a new fault. |
| On the `tp4-ring-4k` rollback, KV capacity reads `10,394,503` / `9.91x` instead of `12,032,860` / `11.48x` | The rollback shape's `speculative.copy_drafts_max_drafts: 30` is missing — it is what removes #1391's KV padding. Check the tree (`grep -A2 speculative upstream/config/cluster.json`) and the engine argv (`"copy_drafts_max_drafts":30`). |
| On `tp4-ring`, KV capacity is far below the shape's receipt (`16,126,901` / `15.38×` was the 1209 receipt; re-measure on 1221 — the release ships its own qualifying suites) | The 64 KiB kernel or the memory saver is not active, or the tree is still on `tp4-ring-4k`. Check `site/lane.env` `SHAPE`, the boot line, `getconf PAGESIZE`, and `uvm_pack_sysmem_leaf_tables=Y`. |
| A client sends `thinking_token_budget` and thinking runs past it | [#1384](https://github.com/christopherowen/spark-ds41f/issues/1384): the parameter is accepted and ignored at 1209; the 1214 notes do not claim it fixed. Bound the budget client-side (`max_tokens`) until a patched image exists. |
| Structured (`json_schema`) requests feel much slower than plain chat | [#1387](https://github.com/christopherowen/spark-ds41f/issues/1387): grammar bitmask rows cross the control LAN, and this cluster's control plane is over `wlP9s9`. Prefer plain text or tool-call JSON where the client can. |
| The boot log says the engine found a *different* container | `cluster start` refuses to replace an engine started from another profile. That is correct; stop it with that profile's own `bin/stop.sh`. |

## Where to read more

| file | contents |
|---|---|
| `site/FROM-ZERO.md` | rebuild the lane on four wiped nodes, using only this recipe |
| `upstream/VENDORED-AT.md` | the pin, the three edited files and the site-added files, the byte-identity rules and how to re-apply them |
| `upstream/docs/` | upstream's own documentation at the pin (`setup.md`, `switchless-topology.md`, `memory-profiles.md`, …). It is the **tag's** copy: `main` carries post-tag corrections, of which the upgrade guide (`setup.md` §9) and two shape-table rows matter — read those on GitHub when upgrading |
| `dev-tools/` (on `dev` only) | the re-vendor tooling, the NCCL-proxy analysis and the handoffs behind the decisions — never deployed |

Provenance, dated changelogs, gate receipts and decision records live on the `dev` branch.
