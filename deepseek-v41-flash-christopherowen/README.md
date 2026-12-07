# deepseek-v41-flash-christopherowen — operations README

This recipe serves **DeepSeek-V4.1-Flash, 1017 release**
([`deepseek-ai/DeepSeek-V4.1-Flash-1017`](https://huggingface.co/deepseek-ai/DeepSeek-V4.1-Flash-1017),
pinned at snapshot `1bae0e10`, MIT licence) on this cluster's **four-node switchless ring**, using
[`christopherowen/spark-ds41f`](https://github.com/christopherowen/spark-ds41f): vLLM across four
GPUs (tensor-parallel size 4), sparknet's one-shot ring collectives for inter-node traffic, and
the TileLang kernel family. The weights are stock — nothing is quantised, merged or otherwise
modified by us — and there is no separate draft model: the speculative-decoding machinery
(DSpark) and the Engram tables ship inside the checkpoint.

This is the **only active lane** in this repo. The December 2026 reorg archived the other three
four-node lanes — including the SGLang/knapcio DeepSeek-V4.1-Flash lane this recipe once shared
a served name with — under `.archived/2026-12-archive/` on the `dev` branch. Nothing in this
recipe reads them. The `model-name-proxy` container stays on purpose (owner decision,
2026-12-06): clients keep calling the stable name `spark-llm`, and the backend keeps answering
`deepseek-v41-flash` (see R4 and setting 10 in the divergence table).

## Reading this document

| term | what it means here |
|---|---|
| **recipe** / **lane** | This directory. Everything needed to serve one model on this four-node cluster: a pinned copy of upstream's code, a launcher/stopper/guard, the network facts, the host checks and these docs. |
| **upstream** | `christopherowen/spark-ds41f`, the open-source project this recipe builds on. |
| **the pin** | The exact upstream release we deploy from: tag `spark-ds41f-1126`, commit `890f8654`. We never track upstream's `main`; moving the pin is a deliberate, tested change called a **re-vendor**. |
| **vendored tree** | Our copy of that release, checked into this repository under `upstream/`, with this site's small layer of changes on top. |
| **shape** | A named serving profile: context length, how many requests may run at once, batch size, KV-cache size, kernel page size and the flags that follow from them. `tp4-ring` (upstream's qualified profile) and `tp4-ring-4k` (ours) are shapes. |
| **site layer** | Everything this site adds to upstream's release: the node map, `config/site.json`, four small patches to upstream's tooling, and the S1 sparknet patch. |
| **host** vs **engine** | The *host* is the four machines' operating system, kernel, network configuration and clock settings. The *engine* is the model-server processes inside the container. A change to one is not a change to the other. |
| **rank**, **head**, **worker** | The four machines are ranks 0–3. Rank 0, the *head*, runs the API server and is where every command in this document runs; ranks 1–3 are *workers*. |
| **container** | One Docker container per machine, all named `spark-ds41f` (not one per rank). Stopping the lane removes them. |

## The lane at a glance

| | |
|---|---|
| upstream pin | **`spark-ds41f-1126`** → commit `890f8654` (details in `upstream/VENDORED-AT.md`) |
| vendored tree | `upstream/` — the upstream release's build closure, 1,486 tracked files after the site layer (1,482 from the release + 4 site files) |
| image | `spark-ds41f:1126`, built locally on a node with `upstream/bin/spark build image` (not pulled from a registry) |
| shape | `tp4-ring-4k` — 1M-token context, 16 concurrent requests, 8,192-token batches, 10.5 GiB KV cache per rank, stock 4 KiB-page kernel |
| control | `./bin/start.sh` → `upstream/bin/spark --cluster-config config/cluster.json cluster start` |
| endpoint, direct | `http://10.69.43.170:8000/v1`, model `deepseek-v41-flash` |
| endpoint, stable name | `http://10.69.43.170:4000/v1`, model `spark-llm` — the `model-name-proxy` forwards to `:8000` |
| container | one name on every node: `spark-ds41f` |

## This lane serves a 4 KiB-page shape, not upstream's qualified one

Upstream benchmarks and qualifies a four-node shape called `tp4-ring`: 32 concurrent requests, a
16.5 GiB KV cache, and a kernel built with **64 KiB memory pages** plus a small out-of-tree kernel
module (the "memory saver") that frees about **1.8 GiB per node**.

This lane serves `tp4-ring-4k` instead: 16 concurrent requests, 8,192-token batches, a 10.5 GiB
KV cache, and the **stock kernel with 4 KiB pages** and no extra module. That is not an
invention — it is the variant upstream's own `docs/setup.md` documents for hosts exactly like
this one (kernel `6.17.0-1032-nvidia`, Secure Boot on, no memory saver).

Because upstream has not benchmarked this shape, `cluster start` refuses to launch it unless it
is told the shape is unqualified. This recipe passes `--unqualified-shape` (baked into
`bin/start.sh` through `site/lane.env`); the flag disappears once this site promotes its own
benchmark run into upstream's suite list.

### Why 4 KiB pages and not 64 KiB

Two independent reasons, neither of which is about other recipes:

1. **Our hosts are pinned to the 6.17 kernel line.** `6.17.0-1032-nvidia` is the kernel that
   works on this ring: the 7.x line breaks switchless-ring NCCL/RoCE (a memory-registration
   failure that escalates into an out-of-memory deadlock; see upstream forum threads 383023 and
   381911), and the 7.0 line also reserves about **7.2 GiB more RAM at boot**. The kernel
   packages are held with `apt-mark hold` on all four nodes so an unattended upgrade cannot move
   them. Upstream's qualified shape wants `7.0.0-1019-nvidia-64k` **plus** the
   `dgx-spark-memory-saver` kernel module, which is pinned to that same 7.0 line — a different
   kernel line from the one this cluster runs.
2. **The 4 KiB shape is upstream's documented fallback.** `docs/setup.md` calls it the shortest
   path to a running service, because it needs no kernel change and no out-of-tree module, and
   records an external site on exactly our kernel (Secure Boot, no memory saver) holding 18–21
   GiB free per node through a ~993K-token prefill. Upstream also ships a first-class 4 KiB
   shape of its own (`tp3-triangle-4k`). The price is stated: 64 KiB pages plus the memory saver
   are what pay for 32 concurrent requests and the 16.5 GiB KV cache.

A 64 KiB kernel **is** available for our line (`linux-image-6.17.0-1032-nvidia-64k`, version
`6.17.0-1032.32` in `noble-updates`), so this is a choice rather than a constraint. But adopting
upstream's qualified shape would mean changing the kernel line *and* adding an out-of-tree
module on four hosts that are currently serving, then re-benchmarking — a separate,
reboot-heavy project, not a side effect of a re-vendor.

## How this recipe differs from upstream

**Scope.** This section compares our tree with upstream at the pin (both defined above), file by
file, and then compares the values inside `config/cluster.json` one setting at a time.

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
| S1 | **Added:** one extra patch in the sparknet build series (`0004`). When the network proxy thread has no work, it sleeps instead of polling. | sparknet's proxy thread normally spins in a tight loop waiting for the next collective, which burns CPU time and therefore power. The patch makes it wait on a GPU-written flag — a "doorbell" the engine rings when there is work — using two Arm instructions (`LDXR` reads the flag, `WFET` suspends the core until it changes). Measured: **−19.6 W at the wall for all four nodes together (−5.1 %) with no latency cost.** | **Keep.** The best-measured change we own. Worth offering upstream as a pull request; if they take it, this patch retires. |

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

## What has changed upstream since the audit (2026-12-06)

The pin is still the right one. Nothing upstream has merged since the 2026-12-02 audit changes
what this lane builds or serves:

| question | answer |
|---|---|
| Is there a newer release? | No. `spark-ds41f-1126` (2026-11-26) is still the newest tagged release; `candidate-54` and `candidate-73` are older pre-releases. |
| How far has upstream's `main` moved? | 49 commits past the pin (tip `4cc0b8c8`), 10 of them since the audit (`18fd762c`). They are host tooling, docs, tests and TODO notes; the only build input touched is the release-test list (+1 line). The engine configuration, the image and the serve arguments are unchanged, so there is nothing to rebuild. |
| What is in those commits? | Fan-control installer fixes (it now respects a site that runs without fans, #1355/#1358), `configure-time-sync` and a hardware-clock warning in `doctor --live` (#1364), `sync_node_map --hostname` (#1344), onboarding and GLP warning lines, and new levers in `TODO.md`. |
| Is another release coming? | Yes, soon: upstream said on 2026-12-02 that benching for the next release had started and a release would follow ([forum p235](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/235)), and `candidate-78` qualification is in flight ([#1360](https://github.com/christopherowen/spark-ds41f/pull/1360), [forum p251](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/251)). Do not re-vendor to `main`; wait for the tag and re-pin against it. |
| Did the 4 KiB memory work land? | No. PR [#1348](https://github.com/christopherowen/spark-ds41f/pull/1348) — a contiguous GPU memory pool for 4 KiB-page kernels — is **closed, unmerged**. Nothing upstream replaces our allocator setting, so setting 7 of the divergence table stays exactly as it is. |
| Is there anything new for the site layer? | Upstream now has `config/site.json` `set{}`, a section for per-site settings that needs no commit — the next release's CED replay fix is set that way ([forum p248](https://forums.developer.nvidia.com/t/new-deepseek-4-1-flash-recipe/384438/248)). It arrived after 1126 (commit `50aa26a`) and is not in the pin, so the switch (R2 in the divergence table) waits for the next re-vendor. |
| Did the model checkpoint change? | One commit after our pinned snapshot: `08c8657f` "Add chat template" (2026-11-10). Upstream's 1126 is also on our snapshot `1bae0e10`, and this lane uses vLLM's own `deepseek_v41` renderer, so nothing changes. Re-pin the revision only if a future re-vendor starts using the hub's chat template. |
| Are there new engine risks? | Yes, two open upstream issues, described below. |

**XID 43 engine deaths ([#1036](https://github.com/christopherowen/spark-ds41f/issues/1036)).**
XID 43 is the NVIDIA driver reporting an illegal or unspecified GPU launch; the whole engine dies
with it. Six external sites now report it, including 1126 on both 4 KiB pages and the qualified
64 KiB shape. The newest data shows a 21-second gap in which the engine produced no steps, and it
rules out the Engram row wait — what remains is either a sparknet proxy stall or a real GPU
fault, which upstream cannot yet tell apart. This lane has not seen it in about two weeks of
serving 1120. It is a risk to plan for at the 1126 cut-over, not a reason to stay on 1120:
`bin/stop.sh` captures the four logs before removing containers, because the engine log exists
nowhere else.

**Prompt-logprobs crash ([#1356](https://github.com/christopherowen/spark-ds41f/issues/1356)).**
A short request that asks for prompt log-probabilities (`echo` plus `logprobs`) arriving beside
live decoding kills the engine with a packed-ABI shape mismatch. It is filed, not fixed, and 1126
shares the code path. Until it is fixed, keep `prompt_logprobs`, and `echo` + `logprobs`, off
this endpoint, and run the [#1337](https://github.com/christopherowen/spark-ds41f/pull/1337)
parity probe — whose control request sends `prompt_logprobs: 0` — only with the lane idle.

## Host settings that live outside this repo

Three settings are applied to the machines themselves by a separate `ansible-sparks` repository.
They are not in this repo, so a reimaged node loses them. They are the "thermal/scheduling" work
referred to in `research.md` on `dev`.

| # | setting | what it does | measured | recommendation |
|---|---|---|---|---|
| H1 | `cpu-clocks.service` | Caps the ten fast CPU cores (`cpu5-9,15-19`) at 3.0 GHz instead of 3.9 GHz (`auto_select=0`, governor `performance`, so they do not idle down either); the efficiency cores are untouched. Stopping the service restores 3.9 GHz. | Strong. At two-way tensor parallelism the cap kept throughput level (its TEB metric 91/88 vs 91/90) while peak temperatures fell from 84.2/78.5 and 89.7/78.0 °C to 67.5/65.1 and 71.9/63.7 °C, and energy per run fell from 41.9/60.6 Wh to 38.5/53.2 Wh. | **Keep, and move the unit file into this repo.** It is the best-evidenced thermal change we have (−16.7 °C peak, −11 % energy, no throughput cost), but its source lives outside version control. `site/fabric/scripts/node/host/` should own it so a reimage cannot silently lose it. |
| H2 | `nvidia-gpu-clocks.service` | Enables GPU persistence mode and locks the GPU core clock to a 2.0 GHz maximum (`nvidia-smi -pm 1`, `-lgc 250,2000`; stock boost is about 3.0 GHz). | Only that the setting is applied. There is no A/B against stock, so the cost is unknown — it may be giving away up to a third of the GPU's boost headroom. | **Keep for now, but treat it as unproven.** Either A/B it against stock or narrow the range. Stopping the service restores the stock clock (`-rgc`). |
| H3 | `iommu.passthrough=1` | Tells the kernel to use identity mapping (no address translation) for the ConnectX-7 NICs' direct memory access. Installed as a GRUB drop-in named `zz-tp4-perf.cfg`: the `zz-` prefix makes it sort after the vendor's `iommu.cfg`, and the kernel honours the last `iommu.passthrough=` it sees on the command line. | Applied and verified: the command line carries both `=0` (the vendor's) and `=1` (ours), and the ConnectX-7 devices report `identity` in `iommu_group/type`. The throughput benefit has never been measured. | **Keep, and measure it.** It is provably active and it removes a translation layer from the fabric path; whether that is worth anything is the open question. One A/B (boot `=0`, bench, boot `=1`, bench) closes it. Keep `tp4-iommu.sh --status` in the preflight so a reimage cannot drop it silently. |

**Boot survival:** `cpu-clocks` and `nvidia-gpu-clocks` are both `enabled` and were applied live
on 2026-11-27. Uptime is 4 weeks 1 day, so **neither has actually survived a reboot**, and
neither is in version control. That is the top standing risk in this list.

## Three earlier claims that were wrong

- **Start order is not ours.** This README and `research.md` used to say "ranks 3 → 2 → 1 → 0".
  Upstream's `deployment_order()` sorts workers by ascending rank (1, 2, 3) and puts the head
  last, so `cluster start` launches workers 1–3 in parallel and then rank 0 alone. We never
  overrode it; the documentation was wrong, not the code.
- **`iommu.passthrough=1` is active, not ambiguous.** An earlier draft read the two
  `iommu.passthrough=` entries on the kernel command line as a conflict. The kernel honours the
  last one, and GRUB loads `zz-tp4-perf.cfg` after the vendor's `iommu.cfg`, so the ConnectX-7
  devices really do report `identity`. What is unproven is the *benefit*, not the state.
- **The 7.x kernel pin has two reasons.** The earlier note cited only ring-NCCL breakage (forum
  383023). The 7.0 line also reserves about **7.2 GiB more RAM at boot** (kernel reserved
  8.01 → 15.33 GiB, forum thread 383222). Both hold, and together they make the 4 KiB decision
  firmer rather than weaker.

## The branch reorg (2026-12-06) and what it settled

The other three lanes are archived under `.archived/2026-12-archive/` on `dev`, and `main` is now
a filtered export of `dev`: a promotion copies only the prod whitelist — the recipe, its vendored
tree, `bin/`, `site/fabric/`, three single site files, the proxy, the two root docs and
`.gitignore`. What that decided:

| item from the divergence table | outcome |
|---|---|
| O2, O3 (git scoping and the deployed-commit check) | **kept** — still needed while the tree is vendored. Their reason narrows from "four lanes share one repository" to "this tree is a subdirectory", which is still true. |
| `config/site.json` committed (O4/R2) | **kept as is**; the `set{}` switch is blocked at this pin and rides the next re-vendor. |
| `bin/guard.sh`'s list of four container patterns (R3) | **kept deliberately** — it is how the guard spots a stale container from a retired lane. |
| `model-name-proxy` (R4) | **kept** (owner decision): clients stay on `spark-llm`. |
| served name `deepseek-v41-flash` (setting 10) | **kept** — it follows the proxy's backend name. |
| `host.home` (setting 1) | **reverted 2026-12-06** — now `$HOME`; `doctor` passes and the rendered launch is byte-identical. |
| the four-port netplan and `site/fabric/*` | **unchanged** — the fabric is physical; this lane's two-port subset rides on it. |
| H1/H2/H3 host settings | **still outside this repo.** Bringing them into `site/fabric/scripts/node/host/` remains the top standing risk (P7 of the reorg plan). |

Two things still to remember:

1. **The proxy question is settled, not resolved.** Keeping the proxy means the "pointless hop"
   argument is parked until clients are reconfigured in one coordinated change — but the proxy's
   `.env` is now the single place the two served names can drift, so check it first after any
   name change.
2. **The thermal settings still do not live in this repo.** They were installed by a separate
   `ansible-sparks` session, are `enabled`, and were applied live on 2026-11-27; neither has been
   exercised across a reboot, and a reimaged node loses them silently. `cpu-clocks` is the only
   one with a measured win, so losing it is the expensive case.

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

**`./bin/start.sh`** first runs `bin/guard.sh`, which asks each node whether anything else is
already serving. If any container is running — including one left behind by a retired lane — or
port 8000 is taken, it refuses. If a node cannot be reached it also refuses, the fail-closed
default, unless you pass `--allow-unreachable`. It then checks that `site/lane.env` and the
vendored `config/cluster.json` agree on pin, image, shape, container name and deployment branch,
and finally runs upstream's launcher with `--apply --replace --unqualified-shape`: `--apply`
means "do it", `--replace` replaces an existing container, and `--unqualified-shape`
acknowledges that no upstream benchmark covers this shape.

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
kernel and driver, and the identity of the NCCL library in the image.

Then, once `/v1/models` returns 200: confirm the model identity (`deepseek-v41-flash`, context
length 1,048,576), run a chat round-trip, a forced tool call with thinking enabled, an emoji/CJK
probe (decode corruption), check for zero `NCCL WARN` lines in all four logs, and run one
~993K-token prefill. The measured receipts for each live in `research.md` on `dev`.

## Things that bite

| symptom | cause and fix |
|---|---|
| `cluster start` refuses: "no release benchmark qualifies this shape" | Expected. This lane is `--unqualified-shape` until its own benchmark run is promoted (`site/lane.env` sets `SHAPE_UNQUALIFIED=1`). |
| It refuses because something else is serving | Upstream's own check only knows its own container names. The refusal comes from this recipe's `bin/guard.sh`, which also knows the archived lanes' patterns; never launch with `upstream/bin/spark` by hand. |
| `cluster sync` says "the deployed commit does not carry it" | The site patch that scopes the deployed-commit check to the vendored tree (O3) was lost in a re-vendor — re-apply it per `upstream/VENDORED-AT.md`. |
| `doctor` says "tracked secret-like path" | The node map was renamed to something ending `.local.json`; upstream's secret scan treats that suffix as a credential file. It must stay `config/nodes-ring4.json`. |
| `build prepare` reports a missing patch | A re-vendor dropped part of the patch closure. Regenerate it with the closure tooling (`dev-tools/vendor/closure/` on `dev`), never hand-copy. |
| NCCL "invalid usage" right after start | A ring port gained or lost its IPv4 RoCE address. Run `site/gate-gid-slot.sh`. |
| Engine dies with `prompt_ids input mapping shape[0] violates packed ABI constraint` | Upstream #1356 (open): a short prompt-logprobs request beside live decoding. Keep `prompt_logprobs` and `echo`+`logprobs` off this endpoint, and run probes that send them only with the lane idle. |
| Image build refuses | It needs at least 64 GiB of available memory and no `spark-ds41f` or `^dsv41-` container. Stop the lane first. |
| The boot log says the engine found a *different* container | `cluster start` refuses to replace an engine started from another profile. That is correct; stop it with that profile's own `bin/stop.sh`. |

## Where to read more

| file | contents |
|---|---|
| `site/FROM-ZERO.md` | rebuild the lane on four wiped nodes, using only this recipe |
| `upstream/VENDORED-AT.md` | the pin, the four site patches, S1, the byte-identity rules and how to re-apply them |
| `upstream/docs/` | upstream's own documentation (`setup.md`, `switchless-topology.md`, `memory-profiles.md`, …) |
| `dev-tools/` (on `dev` only) | the re-vendor tooling, the S1 harness, the NCCL-proxy note and the handoffs behind the decisions — never deployed |

Provenance, dated changelogs, gate receipts and decision records live on the `dev` branch.
