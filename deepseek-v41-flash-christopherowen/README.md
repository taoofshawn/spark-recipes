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
| **the pin** | The exact upstream release we deploy from: tag `spark-ds41f-1209`, commit `dd884172`. We never track upstream's `main`; moving the pin is a deliberate, tested change called a **re-vendor**. |
| **vendored tree** | Our copy of that release, checked into this repository under `upstream/`, with this site's small layer of changes on top. |
| **shape** | A named serving profile: context length, how many requests may run at once, batch size, KV-cache size, kernel page size and the flags that follow from them. `tp4-ring` (upstream's qualified profile) and `tp4-ring-4k` (ours) are shapes. |
| **site layer** | Everything this site adds to upstream's release: the node map, `config/site.json`, two small patches to upstream's tooling, and one carried upstream fix (O5: PR #1389, so a corrupt request no longer takes the engine down). Our own sparknet patch (S1) retired at the 1209 pin — upstream shipped the same idea. |
| **host** vs **engine** | The *host* is the four machines' operating system, kernel, network configuration and clock settings. The *engine* is the model-server processes inside the container. A change to one is not a change to the other. |
| **rank**, **head**, **worker** | The four machines are ranks 0–3. Rank 0, the *head*, runs the API server and is where every command in this document runs; ranks 1–3 are *workers*. |
| **container** | One Docker container per machine, all named `spark-ds41f` (not one per rank). Stopping the lane removes them. |

## The lane at a glance

| | |
|---|---|
| upstream pin | **`spark-ds41f-1209`** → commit `dd884172` (details in `upstream/VENDORED-AT.md`) |
| vendored tree | `upstream/` — 1,090 tracked files: 1,089 from the pin (1,084 byte-identical, 3 site-edited, 2 site-added) plus this recipe's re-vendor record |
| image | **`spark-ds41f:1209-o5`**, built locally on a node with `upstream/bin/spark build image` (not pulled from a registry); six source-tree labels, and `spark_ds41.tree` is the O5-patched tree. The release's own `spark-ds41f:1209` stays on every node as the rollback |
| shape | `tp4-ring-4k` — 1M-token context, 16 concurrent requests, 8,192-token batches, 10.5 GiB KV cache per rank, on the retained 4 KiB fallback kernel `7.0.0-1019-nvidia` (parked while the MOK enrollment is pending; `tp4-ring` on the 64 KiB kernel is the target) |
| control | `./bin/start.sh` → `upstream/bin/spark --cluster-config config/cluster.json cluster start` |
| endpoint, direct | `http://10.69.43.170:8000/v1`, model `deepseek-v41-flash` |
| endpoint, stable name | `http://10.69.43.170:4000/v1`, model `spark-llm` — the `model-name-proxy` forwards to `:8000` |
| container | one name on every node: `spark-ds41f` |

## The host is on upstream's kernel pair; the lane is parked on the 4 KiB fallback

The 2026-12-11 host-baseline run moved all four nodes onto the kernel pair upstream qualifies
`tp4-ring` on (`upstream/config/kernel-trial.json`): `7.0.0-1019-nvidia-64k` (64 KiB pages) with
driver `580.178.04`, and the retained `7.0.0-1019-nvidia` 4 KiB fallback. It also retired the
old 6.17.0-1032-nvidia pin, whose "7.x breaks ring NCCL" reason was really the KHO root cause:

- **Root cause.** The 7.0 kernel is built with `CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y` and
  `CONFIG_CMA_SIZE_MBYTES=0`. Its Kexec HandOver scratch pages stay migrate-CMA without being
  counted, so long-term pins such as `ibv_reg_mr` fail with `ENOMEM` under memory pressure
  (switchless-ring NCCL/RoCE break), and ~7.2 GiB more RAM is reserved at boot.
- **Fix.** `kho=off` on the kernel command line — DGX OS 26.09.2 ships it through the
  `nvidia-spark-grub-kho` package, which the 2026-12-11 OTA put on every node. Measured here:
  the boot log's reserved figure dropped from 6.03 GiB (6.17-4k) to 3.94 GiB (7.0-64k,
  `kho=off`).
- **Why the lane is parked anyway.** Upstream's qualified `tp4-ring` additionally requires the
  **memory saver**, a signed DKMS module. With Secure Boot on, that module (and fan control)
  cannot load until the owner enrols the staged MOK signing key at each node's console — the one
  human step the 2026-12-11 run could not complete (no keyboard/monitor attached). So the lane
  serves the **rollback shape `tp4-ring-4k` on the retained `7.0.0-1019-nvidia` 4 KiB fallback
  kernel** until that enrollment lands. The old 6.17.0-1032-nvidia kernel is retired either way;
  a rollback needs no package change, only a GRUB entry.

`tp4-ring` (32 concurrent requests, 16.5 GiB KV, 64 KiB pages + memory saver) is what the
cluster serves once the MOK is enrolled, the saver installed and `kho=off` verified:
unset `RECIPE_SHAPE` (the applier defaults to it), regenerate, set
`SHAPE="tp4-ring"` + `SHAPE_UNQUALIFIED=0` in `site/lane.env`, repoint GRUB, reboot.
`tp4-ring-4k` (16 concurrent requests, 8,192-token batches, 10.5 GiB KV) is upstream's own
documented fallback sizing, now carried on the 7.0-line fallback kernel; it stays
`--unqualified-shape` until this site promotes a bench run into upstream's suite list.

## How this recipe differs from upstream

**Scope.** This section compares our tree with upstream at the pin (both defined above), file by
file, and then compares the values inside `config/cluster.json` one setting at a time.

**Result.** Of 1,090 files, **6 differ — three upstream files edited and three files added — and
the other 1,084 are byte-identical.** Everything the engine actually runs (the vLLM seam patch
series, `packages/spark_ds41`, sparknet, TileLang, the scheduler, the CLI, the safety guards) is
upstream code, unmodified. `config/cluster.json` differs in **32 leaf values**, one verdict per
row below; the rows marked *Retired* are history — those values no longer differ.

**How to read the tables.** Each row is one difference, set out as what it is, what upstream
does, why ours exists, and what we recommend. Three verdicts appear:

- **Keep** — the difference is deliberate; adopting upstream's version would lose something we
  rely on.
- **Revert** — upstream's version is better, so we adopt it. "Revert" never means "delete the
  recipe"; it means "use upstream's value".
- **Blocked** — we want upstream's behaviour, but the pinned release does not contain it yet, so
  it waits for a future re-vendor.

**Short version.** Two differences are reverts and are already done (`host.home` on 2026-12-06;
the container cpuset, the allocator override and the sparknet knobs at the 1209 re-vendor — see
rows 7, 11 and 16). One is a switch we can make but chose not to make in this change
(`config/site.json`'s `set{}` arrived at 1209; see R2). One advantage retired on its own: our
measured sparknet parking patch (S1) is now the release lock's own behaviour. Everything else is
kept for a concrete reason: this site's network addresses and interfaces, the 4 KiB-page serving
shape this host can run, and the site layer that makes a vendored copy work at all. Of the four
repo-level items, the December 2026 branch reorg settled three (keep the proxy, keep the guard's
list of retired container names, defer un-vendoring) and left one waiting.

### Files we own outside the vendored tree

| what | what it does and why it is ours |
|---|---|
| `bin/start.sh`, `bin/stop.sh`, `bin/guard.sh`, `site/lane.env` | This recipe's control surface. Upstream's launcher only refuses containers it recognises as its own; this host needs a check that nothing else is already serving — including a container left behind by a retired lane, which would otherwise share the GPUs and port 8000. Upstream's stop leaves a stopped container in place; ours saves each node's engine log first and then removes the container, because that log exists nowhere else. |
| `site/fabric/` | The physical side of the ring: per-node network facts, the committed netplan files (interface addresses, MTU 9000), a read-only preflight check, and an identity check for the NCCL build. Upstream leaves the network to the site; ours is recorded here so a rebuild does not depend on someone's memory. |

### The complete divergence table

Verified three times: at the 2026-12-02 audit (`diff -r` against the pin tree), on 2026-12-06 by
comparing every stored file against the pin after the branch reorg, and on 2026-12-09 against the
`spark-ds41f-1209` pin.

#### The site layer — five changes inside upstream's tree

Two rows add a file (O1, O4) and three edit upstream's own files (O2, O3, and the two files O5
carries). A third added file, `upstream/VENDORED-AT.md`, is this recipe's own re-vendor record and
is not a change to upstream's code.

| # | what it is | why it exists | verdict |
|---|---|---|---|
| O1 | **Added:** `config/nodes-ring4.json` — the node map. Four nodes in a cable ring, each node with one cable to each neighbour, and the two ConnectX-7 ports this lane uses (one per neighbour). | Upstream has no map we can use. It refuses to commit any file ending `.local.json` (its secret scan treats that suffix as a possible credential file), and it reserves `config/nodes.json` for the three-node triangle, rewriting that file during `cluster sync`. Ours also records the port selection upstream's example does not: each node has four addressed ConnectX-7 ports and this lane uses two of them, one per neighbour. | **Keep.** No upstream file can hold this. |
| O2 | **Edited:** `spark_ds41f/config.py` — two `git` commands restricted to the current directory (`-- .`). | Before deploying, upstream runs `git status` and `git ls-files` across the whole repository to prove the checkout is clean. Our copy of upstream sits one level down inside `spark-recipes`, so an unrestricted check also sees `model-name-proxy/`, the root docs and any stray file — and the deployment then refuses forever because the repository looks dirty. Restricting the commands to the vendored directory makes the check mean "this checkout is clean". | **Keep while the tree is vendored.** If we ever deploy from a standalone checkout (R1), the edit becomes unnecessary. |
| O3 | **Edited:** `spark_ds41f/cluster.py` — the "does the deployed commit carry `config/*.json`?" check now looks inside `upstream/`. | `git show <commit>:config/cluster.json` resolves that path from the top of the repository, not from the current directory. Vendored one level down, upstream's check always answered "no", and the first `cluster sync` aborted with "the deployed commit does not carry it". Resolving the path under the checkout's own root fixes it. | **Keep.** Same cause as O2. |
| O4 | **Added:** `config/site.json` — a two-line file naming the serving shape this site is cabled for (`tp4-ring-4k`). | This is the file where a site declares its cabling. Upstream `.gitignore`s it, expecting each operator to create it locally; our nodes deploy from a git checkout, so the file has to be committed (`git add -f`) or every node would fall back to `default_shape`. | **Keep the file.** At 1209 it can also carry per-site `set{}` values (R2); ours holds the shape only, on purpose. |
| O5 | **Edited:** `packages/spark_ds41/spark_ds41/scheduler/mixin.py` + `packages/spark_ds41/tests/v1/worker/test_blast_radius.py` — carries upstream **[PR #1389](https://github.com/christopherowen/spark-ds41f/pull/1389)** byte-for-byte. | At this pin the sink-quarantine path stores a bare `str` where vLLM types the field `RequestError`, so a request flagged `SinkOutcome.CORRUPTED` makes the APIServer's msgspec decode fail and **rank 0 exits** — one corrupt request becomes a cluster outage (#1388). The fix wraps the message in `RequestError(code="numerical_corruption", …, retryable=True)`, so only that request fails and the engine stays up. Proved on this lane by a CPU-only before/after test: the release image fails the PR's assertion, the patched image passes it. | **Keep until a tag carries the fix.** Upstream's PRs #1389/#1392 are unmerged; the patch retires at the next re-pin that includes either. The image tag records the divergence (`spark-ds41f:1209-o5`), and `#1394` (the same path with `prompt_logprobs`) is *not* covered — that parameter stays off. |
| S1 | **Retired at the 1209 pin.** From 1126 to 2026-12-09 this recipe carried one extra patch in the sparknet build series (`0004`): park the network proxy thread on a GPU-written doorbell instead of spinning, measured at **−19.6 W at the wall for four nodes (−5.1 %)** with no latency cost. | sparknet v0.6.0 + the 1209 release lock's own `0001` (`RoCE proxy: event-driven futex parking and host wake-on-work`, 0.0 idle wakeups/s) is upstream's implementation of the same idea, and `0002` adds the large-prefill poll-busy mode. The image's `sparknet.tree` label is the lock's own `c30a397d` — nothing local to re-derive. | **Retired.** The lock's sparknet entries are shipped verbatim (`patch_count 2`); no local series edit, no re-pin of `upstreams.lock.json` or the source manifest, and `SPARKNET_ROCE_WFE*` are gone in favour of `SPARKNET_ROCE_HOST_WAKE`, `…_IDLE_SPIN_MS` and `…_PREFILL_POLL_BUSY`. |

#### The remaining edited file (C1)

| # | file and change | why it exists | verdict |
|---|---|---|---|
| C1 | `config/cluster.json` — 32 leaf values differ. | The values fall into four groups: where the deployment lives, network addresses and interfaces, the 4 KiB serving shape, and the switches that say what this site does not run (the steered GLP variant, fan control). Each has its own verdict in the next table. | Mixed — see the next table. |

#### `config/cluster.json` settings, one by one

| # | setting (ours vs upstream) | why ours differs | verdict |
|---|---|---|---|
| 1 | `host.home` — each node's home directory. Ours: `$HOME` (adopted 2026-12-06; previously `/home/sdrew`). Upstream: `$HOME`. | A hardcoded path works only while every node runs as the same user. `$HOME` is resolved per node from the username in the node map, so it follows the node instead of a name written down once. | **Reverted on `dev`, 2026-12-06.** Static verification only: `bin/spark doctor` passes and `render spark-0f0b` is byte-identical before and after, so the launch does not change. |
| 2 | `deployment.path`, `.repository` and `.branch` — where the nodes keep this checkout, from which URL, and which branch a deployable commit must be on. Ours: this repository, the app one level down at `…/deepseek-v41-flash-christopherowen/upstream`, branch **`main`** at rest (**`dev`** during the 1209 validation window, until the gates pass and a two-line flip-back commit precedes the promotion). Upstream: its own repository at `~/projects/spark-ds41f`, branch `main`. | This is how the vendored tree is deployed and updated, and it is the repository the nodes already pull from. `cluster sync` accepts only a commit reachable from that branch, and `bin/start.sh` refuses a checkout on another branch, so the branch is the deploy gate rather than a serve input — it appears in no rendered launch. | **Keep.** |
| 3 | `distributed.master_addr` and `.master_port` — the address and port the four engine processes use to find each other at start-up. Ours: `10.69.43.170:29520`, the head node's management address. Upstream: `10.0.1.71:9999`, a documentation address on a different subnet. | It has to be reachable on this network. | **Keep.** It is also one of the values the `set{}` feature could hold later (R2). |
| 4 | Socket interface names — `environment.GLOO_SOCKET_IFNAME`, `environment.TP_SOCKET_IFNAME` and `shapes.tp4-ring.environment.NCCL_SOCKET_IFNAME`. They choose the interface the bootstrapping sockets bind to. Ours: `wlP9s9`, the Wi-Fi link this cluster is managed over. Upstream: `enP7s7`, a wired port. | The wired management port is physically down at this location. This affects only the control-plane sockets; the GPUDirect/RoCE traffic uses the ConnectX-7 ports named elsewhere. | **Keep.** |
| 5 | `shapes.tp4-ring.environment.NCCL_IB_GID_INDEX` — a numeric index selecting which IPv4 RoCE address NCCL uses on each port. Ours: not set. Upstream: `3` at 1126, **not set at 1209** — the release discovers each HCA's IPv4 RoCE v2 GID from the node map's `roce_subnets`. | An index depends on the order the kernel happens to list IPv4 addresses, which this recipe does not control; if it changes, the ring breaks at start-up with "invalid usage". We let sparknet find the address by subnet instead (`SPARKNET_ROCE_SUBNETS`), and `site/gate-gid-slot.sh` checks the real state instead of trusting a number. | **Retired by upstream at 1209** — both sides are now unset, for the same reason. |
| 6 | `shapes.tp4-ring.nodes_config` — which node map the ring shape reads. Ours: `config/nodes-ring4.json`. Upstream: `config/nodes-ring4.local.json`. | A consequence of O1: upstream's filename cannot be committed. | **Keep.** |
| 7 | `PYTORCH_CUDA_ALLOC_CONF` — the CUDA allocator's behaviour. Ours: not set at either level, so both shapes inherit upstream's `garbage_collection_threshold:0.6`. Upstream: `garbage_collection_threshold:0.6` on the base shape. | At 1126 our 4 KiB shape had to override it (`expandable_segments:True,garbage_collection_threshold:0.6`) because that engine's contiguous-pool path skipped on non-64 KiB pages and the replacement was only an open PR (#1348). The 1209 runtime pre-sizes its contiguous (Order-13) pools for every shape, and upstream's own 4 KiB shape (`tp3-triangle-4k`) carries no override, so the site override is gone. | **Reverted at 1209.** Keep it absent; re-add only with a measured reason. |
| 8 | The `shapes.tp4-ring-4k` shape as a whole — the rollback (and, while the MOK enrollment is pending, the profile we actually serve): 16 concurrent requests, 8,192-token batches, 10.5 GiB of KV cache, on the retained 4 KiB fallback kernel `7.0.0-1019-nvidia` with no memory-saver module. Upstream has no equivalent in `cluster.json`. | Upstream's qualified four-node shape needs the 64 KiB-page kernel plus the memory-saver module, which cannot load until the signing key is enrolled in MOK. The 4 KiB sizing is upstream's own documented fallback, re-pointed (2026-12-11) from the retired 6.17.0-1032-nvidia kernel at the retained `7.0.0-1019-nvidia` fallback — so a rollback needs no package change, only a GRUB entry. | **Keep for now.** Open item F1 deletes it once 64 KiB has been validated and healthy for a settled period. |
| 9 | `default_shape` — the shape used when none is named. Ours (generated tree, MOK pending): `tp4-ring-4k`; the applier's default (`RECIPE_SHAPE` unset) is `tp4-ring`. Upstream: `tp4-ring`. | While parked, the default must be the shape the hosts can actually boot (the 4 KiB fallback kernel). The moment the saver is installed, `RECIPE_SHAPE` unset regenerates the tree onto upstream's qualified default. | **Keep the mechanism; flip the value at the MOK enrollment.** |
| 10 | `serve_args[*].served-model-name` — the model name clients put in API requests. Ours: `deepseek-v41-flash`. Upstream: `deepseek-v4.1-flash`. | The `model-name-proxy` container presents one stable client-facing name (`spark-llm`) and forwards to this backend name; clients are configured against it. Adopting upstream's name would 404 every completion unless the proxy configuration and the clients changed in the same window. | **Keep** (owner decision 2026-12-06: not yet). |
| 11 | `environment.SPARKNET_ROCE_HOST_WAKE`, `…_IDLE_SPIN_MS`, `…_PREFILL_POLL_BUSY` — the idle-parking knobs. Ours: upstream's values (`1`, `25`, `1`). Upstream: the same, from the release lock. | These are sparknet v0.6.0's own settings: the proxy parks on a futex after a short spin (host-wake enabled), and switches to poll-busy on large prefill chunks. They replace our S1 knobs (`SPARKNET_ROCE_WFE`, `…_SLICE_US`, `…_DRAIN_US`), which do not exist in v0.6.0. | **Inherited; do not re-add the old knobs.** |
| 12 | The `glp` block — an optional "steered" variant of the model (GLP-27): a second served name with a small vector file that nudges the model's behaviour, applied at a set strength (`alpha`). Ours: absent. Upstream: present, at `alpha 2.0`. | This lane serves one name, and the block would have every node fetch a steering vector it never serves. Removing it is the supported way to say "this site does not serve the steered variant". | **Keep absent**, unless we decide to serve the second name. |
| 13 | `host.fan_control` — whether host tooling should expect a fan-control kernel module. Ours: `false`. Upstream: not set (defaults to true). | The fan-control module cannot load until the MOK signing key is enrolled (Secure Boot); the 2026-12-11 run installed its prerequisites and staged the key, but the enrollment needs a console. 1209's `doctor` respects the setting for sites that run without fans instead of warning on every run. | **Keep `false` until the enrollment lands**; re-running `scripts/install-fan-control` completes it, then this flips to `true`. |
| 14 | `container.expected_labels` — the six source-tree hashes stamped on the image, used to verify that a running container matches the pinned sources. Ours: five are the release lock's values; the sixth (`spark_ds41.tree`) is O5's tree, `326e9d8c…`. Upstream: the lock's `f35e4da7…` on that one. | At 1126 we re-pinned `sparknet.tree` (`402482c6…`) because S1 changed the sparknet tree; S1 retired at 1209. O5 now edits `packages/spark_ds41`, so its label moves with the patch — `vllm 84401625`, `nccl bae6b6ad`, `tilelang 272ad5ca`, `tile_kernels cb2fa41c`, `sparknet c30a397d` are the lock's; `spark_ds41` is ours. | **One label is ours again (O5).** It returns to the lock's value when a tag carries the fix. |
| 15 | `shapes.tp4-ring.notes` — the free-text note on the base shape. Ours appends one sentence recording this site's port selection ("2-PF subset (`rocep1s0f0`/`f1`), sockets on `wlP9s9`"). | Documentation only: it puts the site's port choice where someone reading the base shape will see it. | **Keep** (prose only, no runtime effect). |
| 16 | `container.docker_run_args` — the container's CPU set. Ours: upstream's `0-9,15-19`. Upstream: the same. | At 1126 we narrowed it to the ten fast cores (`5-9,15-19`). 1209 pins its NCCL proxy threads to cores `0-4` (`NCCL_PROXY_CPUSET`), which our narrower set would have denied, and the recipe's own doc explains the efficiency-core parking it needs them for. The 3.0 GHz cap on `cpu5-9,15-19` (H1, below) is unaffected because it never touched the efficiency cores. | **Reverted at 1209.** |
| 17 | `NCCL_LL128_BUFFSIZE` — buffer size for the LL128 protocol. Ours: not set. Upstream: `262144` at 1126, **removed at 1209**. | The shape disables LL128 (`NCCL_PROTO=^LL128`), so the buffer size was dead configuration; upstream dropped it. We never set it ourselves. | **Follows upstream.** |
| 18 | `shapes.tp4-ring.speculative.copy_drafts_max_drafts` — the copy-draft depth, which also sizes the compressor-state ring and therefore the KV block stride. Ours: **`30` on `tp4-ring-4k`** (a site-shape override; `tp4-ring` keeps upstream's `31`, with `adaptive_verification_c1_concave: true`). Upstream: `31` on `tp4-ring` and every shape that extends it. | **The measured #1391 fix.** At `31` the ring is 64 rows and every KV block is padded: the boot line read **10,394,503 tokens (9.91×)** where 1120/1126 read **12,033,690 (11.48×)** from the same 10.5 GiB pool — a −13.6 % loss, upstream's [#1391](https://github.com/christopherowen/spark-ds41f/issues/1391). At `30` the ring is 32 rows, the blocks lose the padding, and the boot measured **12,032,860 tokens (11.48×)** — **+15.8 %**, within 830 tokens of the 1120/1126 reference. On decode, one boot per arm first suggested a gain (c8 per-request 50.51–51.82 → 63.02–63.09 tok/s), but boot-age repeats of the `30` arm read 44–65 tok/s per request at 34 min / 1.6 h / 9 h of serving, so **the decode magnitude is not established** (the `31` sample sits inside that band). | **Adopted 2026-12-10** (`31dc04e`) **on the KV capacity alone** — deterministic, +15.8 %, no quality change; the decode claim is not part of the basis. The applier carries it as `RECIPE_COPY_DRAFTS=30`. A decode A/B worth quoting needs both arms at one boot age with one client (Sonar), as its own experiment. Revisit the override if a future pin fixes the padding upstream. |

#### Repo-level choices (layout, guard, proxy)

| # | what the difference is | why it exists | verdict |
|---|---|---|---|
| R1 | The upstream project is vendored as a subdirectory of `spark-recipes` rather than checked out at the root of its own repository. | At adoption the repo hosted four serving recipes behind one deployment repository, and a second per-node checkout was judged worse than a subdirectory. | **Deferred.** The branch reorg did not remove the reason: `main` is now a filtered export of `dev`, and the configuration names this repository and this subdirectory, so un-vendoring would change what every node checks out — a deployment change, not a file move. It would remove the need for O2 and O3, but that saving is cosmetic. Revisit only alongside a planned redeploy. |
| R2 | `config/site.json` is committed with `git add -f` because upstream does not track it. | 1209 supports `set{}` in that file for the values that name a site without a commit (`distributed.master_addr`, `host.home`, `host.fan_control`, `deployment.{path,repository,branch}` and the three socket interfaces). We still keep those in `cluster.json`. | **Available at this pin, deliberately deferred.** Two reasons: `bin/start.sh`'s drift check reads `cluster.json` directly, and moving four groups of values into a git-ignored file in the same change as an engine re-base would put two variables in flight at once. Adopt `set{}` in a change of its own, then shrink `cluster.json` to the shape and the switches. |
| R3 | `bin/guard.sh` contains the container-name patterns of all four lanes that have ever served here, including the three archived ones. | Only one lane can have the GPUs and port 8000 at a time. The guard's second job is catching a container left behind by a lane we retired; those names are how it recognises one. | **Declined at the reorg — keep the list.** Collapsing it to "is `spark-ds41f` running" would be a separate change with its own verification, and it would let a forgotten container half-launch this lane. |
| R4 | `model-name-proxy` is a small nginx container that presents one stable client-facing model name (`spark-llm`) and forwards to whatever the lane serves (`deepseek-v41-flash`). | It exists so client configuration does not change when the engine or the served name does. | **Keep** (owner decision 2026-12-06). The audit's "archive it — there is only one lane left" was declined: the stable name is a client contract independent of lane count, and removing it is a coordinated client change, not a reorg side effect. The risk stands: `BACKEND_MODEL` must match setting 10, and a stale value 404s every completion — check `model-name-proxy/.env` after any served-name change. |

## The 1209 release: what changed upstream (2026-12-09)

Upstream shipped `spark-ds41f-1209` on 2026-12-09, and this recipe re-pinned to it. It is not an
incremental tag — the deployment was rebased onto canonical vLLM — so the answers below are the
reason this re-vendor is a bring-up of its own rather than a routine pin move.

| question | answer |
|---|---|
| Is there a newer release? | `spark-ds41f-1209` (2026-12-09) is the newest tagged release and the one this recipe now vendors. `candidate-54` and `candidate-73` are older pre-releases; `candidate-81` is what 1209 was promoted from. |
| What is the engine now? | Canonical `vllm-project/vllm` at `de7cf7f8cb5d` with **19 thin seam patches** (was: a 742-patch `local-inference-lab/vllm` integration tree), plus a standalone runtime wheel `packages/spark_ds41/`. TileLang v0.1.16, NCCL 2.32.3-1, sparknet v0.6.0, on the official ARM64 `cu135-nightly` base (CUDA 13.5.37, Python 3.14.10, PyTorch 2.16). |
| How far has upstream's `main` moved since the tag? | **18 commits** (tip `bbabdbbe`, checked 2026-12-10 evening), **all documentation and experiment records** — no `config/`, `upstreams.lock.json`, `releases/`, `docker/` or `packages/` change, so nothing to re-pin. Eleven are one investigation, `experiments/2026-12-10-ripal-*`: it reproduces an external site's claim of a 1209 decode regression and **refutes it** (93.5–96.1 / 140.6–150.1 / 202.2–217.1 tok/s at C=1/2/4, unchanged on a full cold recompile), shows the copy-draft cap changes neither decode nor corruption, and reproduces the #1388 quarantine crash. `main`'s docs also now record **the external four-node 4 KiB receipt this lane's shape comes from** (10.5 GiB / 16 sequences on the stock 4 KiB kernel) and correct the shape table to match `cluster.json`. The **tag's** `docs/setup.md` still lacks §"9. Upgrading an existing site" and carries the old rows; for upgrade steps read [main's setup.md](https://github.com/christopherowen/spark-ds41f/blob/main/docs/setup.md#9-upgrading-an-existing-site). |
| Did the model checkpoint change? | No. Still `DeepSeek-V4.1-Flash-1017` @ `1bae0e10`, and the rendered launch mounts exactly that snapshot — no weight download. |
| Did our S1 sparknet patch land upstream? | Effectively yes: sparknet v0.6.0 + the lock's `0001` (`RoCE proxy: event-driven futex parking and host wake-on-work`, 0.0 idle wakeups/s) is upstream's version of the same parking change, and its `0002` adds a large-prefill poll-busy mode. The lock's sparknet entry is shipped verbatim; nothing local is left to derive on a node. |
| What does the image need that 1126 did not? | The new base image (a fresh `docker.io/vllm/vllm-openai@sha256:9e55ab45…` pull on the build host), the `packages/spark_ds41` wheel built in-image, and a **sixth** expected label (`spark_ds41.tree`). `build prepare` still needs ≥64 GiB free memory and a stopped lane. |
| Did the 4 KiB story get better? | Yes, in two ways. The 4 KiB allocator work (#1348, closed unmerged at 1126) now exists as pre-sized contiguous pools in `spark_ds41`, so our `expandable_segments` override is gone; and upstream still documents the four-node 4 KiB receipt this lane's shape comes from. It still has **no qualified `tp4-ring-4k`**, so `--unqualified-shape` stays. |
| Are there new engine risks? | Yes, and they arrived with the release rather than before it. `main` is quiet, but six 1209-specific issues were filed on 2026-12-09 (table below); two touch this shape directly (KV capacity, and the blast radius of a numerically corrupt request), two are client-visible semantics (`thinking_token_budget`, structured output), and two are out of scope at 16 sequences. 1209 also adds a per-rank kernel-agreement check at start (mixed kernels now refuse) and a container cache-path validation. |

**XID 43 engine deaths ([#1036](https://github.com/christopherowen/spark-ds41f/issues/1036)).**
XID 43 is the NVIDIA driver reporting an illegal or unspecified GPU launch; the whole engine dies
with it. Six external sites now report it, including 1126 on both 4 KiB pages and the qualified
64 KiB shape. The newest data shows a 21-second gap in which the engine produced no steps, and it
rules out the Engram row wait — what remains is either a sparknet proxy stall or a real GPU
fault, which upstream cannot yet tell apart. This lane has not seen it in about two weeks of
serving 1120; 1209 answers it with per-request quarantine (`SinkOutcome.CORRUPTED`) rather than a
root-cause fix. Plan for it across the 1209 cut-over: `bin/stop.sh` captures the four logs before
removing containers, because the engine log exists nowhere else.

**Prompt-logprobs crash ([#1356](https://github.com/christopherowen/spark-ds41f/issues/1356)).**
A short request that asks for prompt log-probabilities (`echo` plus `logprobs`) arriving beside
live decoding kills the engine with a packed-ABI shape mismatch. It is filed, still open, and 1209
keeps the same `prompt_ids` path. Until it is fixed, keep `prompt_logprobs`, and `echo` +
`logprobs`, off this endpoint, and run the
[#1337](https://github.com/christopherowen/spark-ds41f/pull/1337)
parity probe — whose control request sends `prompt_logprobs: 0` — only with the lane idle.

#### The issues `1209` arrived with (all filed 2026-12-09, all open)

| issue | what it is | does it touch this shape? |
|---|---|---|
| [#1391](https://github.com/christopherowen/spark-ds41f/issues/1391) | `copy_drafts_max_drafts: 31` sizes the compressor-state ring to 64 rows and pads every KV block from 227,840 B to 262,144 B: **13.8 % fewer KV tokens** than the baseline manifest claims. Reproduced across `tp4`…`tp8`. | **Yes — capacity, measured and fixed here.** At `31` the 1209 boot read **10,394,503 tokens (9.91×)** against 1120/1126's **12,033,690 (11.48×)**; the site shape now sets `30`, and the boot reads **12,032,860 (11.48×)** — +15.8 % (divergence row 18, adoption `31dc04e`). The decode side is not part of the basis: repeats showed 44–65 tok/s per request for the same arm depending on boot age. |
| [#1388](https://github.com/christopherowen/spark-ds41f/issues/1388) / [#1389](https://github.com/christopherowen/spark-ds41f/issues/1389) / [#1392](https://github.com/christopherowen/spark-ds41f/issues/1392) / [#1394](https://github.com/christopherowen/spark-ds41f/issues/1394) | `SinkOutcome.CORRUPTED` (the per-request quarantine 1209 added *for* XID-43-class corruption) assigns a bare `str` where vLLM expects `RequestError`; the APIServer's `msgspec` decode raises and **rank 0 dies, taking the cluster down** instead of isolating the request. Confirmed on the released tag by several sites and by upstream's own RIPAL lab; upstream's fixes are PRs **#1389/#1392, unmerged**, and #1394 is a second crash in the same path when `prompt_logprobs` is on. | **Fixed on this lane by O5** — the image now carries PR #1389 (`spark-ds41f:1209-o5`), so a corrupt request fails retryably and the engine stays up; the release image remains as the rollback. O5 retires at the next re-pin that carries either PR. `prompt_logprobs` still stays off (#1394 is not in #1389). |
| [#1384](https://github.com/christopherowen/spark-ds41f/issues/1384) | Three client-visible regressions: `thinking_token_budget` (and `/v1/messages` `budget_tokens`) is **accepted and silently ignored**; the server-side `repetition_detection` default was dropped; `/v1/messages` `stop_reason` is null on a repetition stop. One-line local fixes exist but live in `packages/spark_ds41`, i.e. inside the image. | **Yes — semantics.** This lane's clients are agent-shaped and may send thinking budgets. Patching `packages/spark_ds41` would change the `spark_ds41.tree` label and need a re-derived lock, so it is a post-cut-over decision, not part of the re-vendor. Gate measures the behaviour. |
| [#1387](https://github.com/christopherowen/spark-ds41f/issues/1387) | Strict `json_schema` decoding is about half speed on a four-node ring because the grammar output ships ~33 mostly-full bitmask rows per request over the control LAN. | **Yes — and worse here.** This cluster's control plane is Wi-Fi (`wlP9s9`), the slowest case upstream describes. Gate measures one structured-output request; no fix in 1209. |
| [#1386](https://github.com/christopherowen/spark-ds41f/issues/1386) | At 60 sequences `tp4-ring` overruns the greedy verification head's 256-row compact array and dies in warmup with Xid 13/43. Qualified 32 sequences never reach 256 rows (`32 × (1+5) = 192`). | **No.** We run 16 sequences: `16 × 6 = 96` rows. Do not raise `max_num_seqs` above ~42 without the upstream `max_rows=2048` kernel change. |
| [#1395](https://github.com/christopherowen/spark-ds41f/issues/1395) | The TileLang **process-based** kernel preparation fails on native MoE kernels (`bits == 8 (32 vs. 8)`) and the engine catches it into the threaded path — the cold-boot warning this lane already records as a designed fallback (`prepare.py`). Filed 2026-12-10 with a weight-free reproducer. | **No — informational.** It explains the one cold-compile warning; the engine serves normally and warm boots print none. Not a lane fault. |
| [#1393](https://github.com/christopherowen/spark-ds41f/issues/1393) | Dropping `expandable_segments` on 1209's 4 KiB shape engages the contiguous pool; another site measures ~2.2 GiB/rank of allocator slack and **no** speed difference. Our engine logs `torch_allocator_slack=1.24 GiB` with 22.3 GiB free — the same mechanism at about half the cost. | **Not now.** A candidate A/B (restoring `expandable_segments` for ~1 GiB more headroom) only if long-context margin ever becomes tight; today's 1M prefill shows no pressure. |
| [#1366](https://github.com/christopherowen/spark-ds41f/issues/1366) | A specific amortisation prompt sends the `candidate-79`-era engine into a reasoning loop to the 32K cap, while the 1107 image answers it correctly. | **Maybe — quality.** Not reproduced on 1209, but it is a ready-made probe: the request is in the issue and the expected answer is arithmetic. It is one of the cut-over quality gates. |
| [#1390](https://github.com/christopherowen/spark-ds41f/issues/1390) | An external site's same-day A/B of 1209 against 1126 on `tp3-switched` (receipt, not a defect). | Evidence only — not our shape. |

Two more that predate the release and are unchanged: **#1036** (XID 43) and **#1356**
(prompt-logprobs), both described above. The 2026-12-08 forum thread adds one open quality
question — a GPQA subset lifts when *adaptive verification* is disabled on a `candidate-78`-era
build (post #257; the owner says that is not an intended trade and is investigating, and a
reporter is running the four arms as of #262). Our shape inherits
`adaptive_verification_c1_concave`, so the quality probe is a gate.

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
- **The "7.x kernel pin has two reasons" claim is now retired — both symptoms had one root.**
  The ring-NCCL breakage (forum 383023) and the extra ~7.2 GiB reserved at boot (8.01 →
  15.33 GiB, forum 383222) are both explained by the 7.0 kernel's Kexec HandOver default
  (`CONFIG_KEXEC_HANDOVER_ENABLE_DEFAULT=y`, no CMA): the scratch pages break `ibv_reg_mr` under
  pressure and the reserve they imply is reclaimed by `kho=off` — measured on this cluster,
  reserved 6.03 GiB (6.17-4k) → 3.94 GiB (7.0-64k with `kho=off`). The 2026-12-11 host-baseline
  run retired the 6.17 pin for exactly this reason.

## The branch reorg (2026-12-06) and what it settled

The other three lanes are archived under `.archived/2026-12-archive/` on `dev`, and `main` is now
a filtered export of `dev`: a promotion copies only the prod whitelist — the recipe, its vendored
tree, `bin/`, `site/fabric/`, three single site files, the proxy, the two root docs and
`.gitignore`. What that decided:

| item from the divergence table | outcome |
|---|---|
| O2, O3 (git scoping and the deployed-commit check) | **kept** — still needed while the tree is vendored. Their reason narrows from "four lanes share one repository" to "this tree is a subdirectory", which is still true. |
| `config/site.json` committed (O4/R2) | **kept as is**; `set{}` is available at 1209 and stays deferred — it gets its own change after the 1209 cut-over (R2). |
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

**Which branch the nodes are on is part of the contract.** `site/lane.env` `DEPLOY_BRANCH` and
`config/cluster.json` `deployment.branch` must name the same branch, and the checkout must be on
it: `cluster sync` refuses a commit that is not reachable from `origin/<that branch>`, and
`bin/start.sh` refuses to launch from another branch or from a checkout with tracked
modifications. It is `main` at rest; for the 1209 cut-over it is **`dev`** until the gates pass on
the sparks, and a two-line flip-back commit returns both values to `main` before the promotion —
so the promoted tree, and therefore the nodes' `main`, carry the deployed recipe.

**`./bin/start.sh`** first runs `bin/guard.sh`, which asks each node whether anything else is
already serving. If any container is running — including one left behind by a retired lane — or
port 8000 is taken, it refuses. If a node cannot be reached it also refuses, the fail-closed
default, unless you pass `--allow-unreachable`. It then checks that `site/lane.env` and the
vendored `config/cluster.json` agree on pin, image, shape, container name and deployment branch,
and finally runs upstream's launcher with `--apply --replace`, plus `--unqualified-shape` when
`site/lane.env` sets `SHAPE_UNQUALIFIED=1` (it does for the parked `tp4-ring-4k`; `tp4-ring`
needs no flag) — the flag acknowledges that no upstream benchmark covers that shape.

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
| `cluster start` refuses: "no release benchmark qualifies this shape" | Expected while `tp4-ring-4k` is the served shape (`site/lane.env` sets `SHAPE_UNQUALIFIED=1`) — it stays unqualified until a bench run of ours is promoted. `tp4-ring` is upstream's own qualified shape and needs no flag. |
| a node reports 4096-byte pages | It booted the retained 4 KiB fallback (`7.0.0-1019-nvidia`) instead of the 64 KiB default — or deliberately, while parked on `tp4-ring-4k` (correct there). Serving `tp4-ring` on it is refused; check `grep -A1 GRUB_DEFAULT /etc/default/grub.d/zz-spark-kernel-trial.cfg`, `sudo update-grub`, reboot. |
| 'kho=off' missing from /proc/cmdline | `nvidia-spark-grub-kho` is not installed or its parameter is not applied — RDMA registration fails under memory pressure and ~7.2 GiB stays reserved. Take the DGX OS 26.09.2 OTA (the package ships with it), `sudo update-grub`, reboot; upstream `docs/recovery.md#kernel`. |
| It refuses because something else is serving | Upstream's own check only knows its own container names. The refusal comes from this recipe's `bin/guard.sh`, which also knows the archived lanes' patterns; never launch with `upstream/bin/spark` by hand. |
| `cluster sync` says "the deployed commit does not carry it" | The site patch that scopes the deployed-commit check to the vendored tree (O3) was lost in a re-vendor — re-apply it per `upstream/VENDORED-AT.md`. |
| `doctor` says "tracked secret-like path" | The node map was renamed to something ending `.local.json`; upstream's secret scan treats that suffix as a credential file. It must stay `config/nodes-ring4.json`. |
| `build prepare` reports a missing patch | A re-vendor dropped part of the patch closure. Regenerate it with the closure tooling (`dev-tools/vendor/closure/` on `dev`), never hand-copy. |
| NCCL "invalid usage" right after start | A ring port gained or lost its IPv4 RoCE address. Run `site/gate-gid-slot.sh`. |
| Engine dies with `prompt_ids input mapping shape[0] violates packed ABI constraint` | Upstream #1356 (open): a short prompt-logprobs request beside live decoding. Keep `prompt_logprobs` and `echo`+`logprobs` off this endpoint, and run probes that send them only with the lane idle. |
| Image build refuses | It needs at least 64 GiB of available memory and no `spark-ds41f` or `^dsv41-` container. Stop the lane first. On the 1209 build it also pulls a new base image (`docker.io/vllm/vllm-openai@sha256:9e55ab45…`, several GB) and compiles the `packages/spark_ds41` wheel, so give it network and time. |
| `cluster start` refuses: "the nodes run different kernels" | New check at 1209: every rank must report the same `uname -r` and page size. One node booted into the other kernel of the pinned pair is enough to refuse; boot them all into the same entry (`7.0.0-1019-nvidia-64k` for `tp4-ring`, the retained `7.0.0-1019-nvidia` while parked on `tp4-ring-4k`). |
| Start prints "still starting after Nm" every minute | New at 1209: the launcher reports the head rank's latest log line while it waits. A first start compiles every kernel and can take ~45 minutes; leave it running rather than starting a second one. |
| Head log: `msgspec.ValidationError: Expected \`object \| null\`, got \`str\`` then `AsyncLLM output_handler failed` | [#1388](https://github.com/christopherowen/spark-ds41f/issues/1388) **on the unpatched image** (`spark-ds41f:1209`, now only the rollback): a numerically corrupt request hit the quarantine path, which crashes the APIServer — the cluster is down until it restarts. Preserve the four logs, restart with `./bin/stop.sh` (removes) and `./bin/start.sh`. If you see this on `spark-ds41f:1209-o5`, the O5 patch is missing from the running image — check `docker ps` against `site/lane.env IMAGE`. |
| A request comes back with `code: numerical_corruption`, `retryable: true`, and the engine stays up | **That is O5 working** (see the site-layer table): the corrupt request was isolated instead of killing rank 0. Retry it; if it repeats on the same prompt, record the request and report — the underlying numerical event is #1388's subject, not a new fault. |
| KV capacity reads `10,394,503` / `9.91x` instead of `12,032,860` / `11.48x` | The site shape's `speculative.copy_drafts_max_drafts: 30` is missing — it is what removes #1391's KV padding (divergence row 18). Check the tree (`grep -A2 speculative upstream/config/cluster.json`) and the engine argv (`"copy_drafts_max_drafts":30`). |
| A client sends `thinking_token_budget` and thinking runs past it | [#1384](https://github.com/christopherowen/spark-ds41f/issues/1384): the parameter is accepted and ignored at 1209. Bound the budget client-side (`max_tokens`) until a patched image exists. |
| Structured (`json_schema`) requests feel much slower than plain chat | [#1387](https://github.com/christopherowen/spark-ds41f/issues/1387): grammar bitmask rows cross the control LAN, and this cluster's control plane is Wi-Fi. Prefer plain text or tool-call JSON where the client can. |
| The boot log says the engine found a *different* container | `cluster start` refuses to replace an engine started from another profile. That is correct; stop it with that profile's own `bin/stop.sh`. |

## Where to read more

| file | contents |
|---|---|
| `site/FROM-ZERO.md` | rebuild the lane on four wiped nodes, using only this recipe |
| `upstream/VENDORED-AT.md` | the pin, the four site patches, the retired S1, the byte-identity rules and how to re-apply them |
| `upstream/docs/` | upstream's own documentation at the pin (`setup.md`, `switchless-topology.md`, `memory-profiles.md`, …). It is the **tag's** copy: `main` carries post-tag corrections, of which the upgrade guide (`setup.md` §9) and two shape-table rows matter — read those on GitHub when upgrading |
| `dev-tools/` (on `dev` only) | the re-vendor tooling, the S1/WFE harness, the NCCL-proxy note and the handoffs behind the decisions — never deployed |

Provenance, dated changelogs, gate receipts and decision records live on the `dev` branch.
