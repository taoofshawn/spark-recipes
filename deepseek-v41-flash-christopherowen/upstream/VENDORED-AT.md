# VENDORED-AT — upstream `christopherowen/spark-ds41f`

- **upstream:** `github.com/christopherowen/spark-ds41f` (Apache-2.0)
- **pin:** tag **`spark-ds41f-1209`** (annotated, 2026-12-09) → commit
  `dd8841721b1d2f1eab130fed662d130ac3878d9c`
- **vendored:** 2026-12-09, closure-only, plus the `host/kernel-memory/` recovery on 2026-12-11
  (**1,090** files from the 1209 closure and the trees the build reads; the site layer edits 6 of
  them and adds 2, so 1,084 are byte-identical to the pin and **1,093 tracked files** carry this
  record).
  `.git` stripped; this tree is a subdirectory of `spark-recipes`, so `deployment.repository` is
  *this* repo and `deployment.path` is
  `{home}/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream`.
- **layout:** vendored in-repo (this subdirectory), not a fork and not a standalone checkout. A
  fork would have to be updated and reconciled for every upstream change; a standalone checkout
  at the repo root would change what every node pulls. In-repo costs only the site edits below.
  Tooling: `../dev-tools/vendor/` — the closure-only extraction and the site appliers.
- **supersedes:** the 1126 vendor (2026-12-02) and, before it, the 1120 adoption.

## What changed at this pin, in one paragraph

1209 is not an incremental tag: upstream rebased the deployment off its 742-patch
`local-inference-lab/vllm` integration tree onto **canonical `vllm-project/vllm`** (`de7cf7f8cb5d`)
with **19 thin seam patches**, and moved the Spark runtime into a standalone wheel,
**`packages/spark_ds41/`**. The base image is now the official ARM64 `cu135-nightly` one
(`sha256:9e55ab45…`: CUDA 13.5.37, Python 3.14.10, PyTorch 2.16, CuTe DSL 4.8). TileLang moved to
v0.1.16, NCCL to 2.32.3-1, sparknet to v0.6.0. The image therefore gains a **sixth** source-tree
label, `local.spark-ds41f.spark_ds41.tree`, and the vendored tree gains the `packages/` tree. The
model checkpoint is unchanged (`DeepSeek-V4.1-Flash-1017` @ `1bae0e10`), so no weight moves.

**Our S1 sparknet patch retires at this pin.** sparknet v0.6.0 + candidate-81's `0001`
(`RoCE proxy: event-driven futex parking and host wake-on-work`) is the release lock's own
implementation of the "park the proxy instead of spinning it" change we carried locally as
`0004` from 1126 (measured here at −19.6 W four-node), and its `0002` adds the large-prefill
poll-busy mode. We therefore ship the release lock's sparknet entry **verbatim**
(`patch_count 2`, `expected_tree c30a397d…`) and carry **no** sparknet series edit of our own.

## What is vendored, and what is not

| vendored | why |
|---|---|
| `spark_ds41f/` (the CLI), `bin/`, `scripts/`, `docker/`, `config/`, `releases/`, `requirements/`, `upstreams.lock.json`, `pyproject.toml`, `LICENSE`, root `*.md`, `.gitignore`, `.gitattributes`, `.dockerignore` | the tool, build inputs, the Dockerfile, the release lock |
| `packages/` (330 files) — the `spark_ds41` runtime wheel source | **new at this pin**: `build prepare` exports it as a build context and `build image` installs it; the image's `spark_ds41.tree` label is its digest |
| `patches/` + the four `candidate-81` closures (**45 files**: 40 patches + 5 series) — 19 vLLM seam patches, 14 TileLang, 4 NCCL, 2 sparknet, and `patches/tile_kernels/series` | `build prepare` applies them and refuses a missing patch. 742 patches became 19 because vLLM itself is now canonical: the seam patches only wire the recipe's hooks |
| `manifests/sources/`, `manifests/suites/2026-12-09-spark-ds41f-1209-tp4{,-c32,-sampled,-single-stream}` | `build prepare --lock`, the qualified-shape identity (`tp4-ring`'s `benchmark_reference`), and the release's own suites |
| `releases/spark-ds41f-1209/` | the release lock and cluster profile the build reads |
| `experiments/2026-09-29-determinism/` (319 files) | `sonar.py` hard-codes it for `sonar mixed`; keeps the `bench --suite` menu working |
| `docs/` (127 files) | `README.md` here cites `setup.md`, `memory-profiles.md`, `switchless-topology.md` |
| `host/recovery/` (11 files) | `scripts/host-recovery` (setup stage 1) sources it |

**Not vendored:** ~33,200 files — bench receipts under `experiments/**/{runs,receipts,results}`,
the other 87 `manifests/suites` histories, `manifests/baselines`/`benchmarks` (read only by
`render_docs.py` and `bench`'s reference lookup), `tests/`, `state/`, `site/`, `.github/`.
Nothing in build, doctor, cluster or start reads them; `manifests/sources` is complete, so
`doctor`'s source-manifest check and `build prepare --lock` are unaffected.

## The site edits (re-apply after every re-vendor)

Each one exists because this checkout is **not** the repository root, and upstream's tooling
assumed it was. Scripts: `../dev-tools/vendor/appliers/` (tracked); the closure-only extraction
they run against is `../dev-tools/vendor/closure/` — see `../dev-tools/vendor/README.md`.

| # | file | change | what breaks without it |
|---|---|---|---|
| O1 | `config/nodes-ring4.json` (**new**, committed) | our ring map, 2-PF subset | the map cannot be named `*.local.json` (upstream's secret scan fails a *tracked* one at 1209 exactly as at 1126) and cannot be `config/nodes.json` (the three-node default that `cluster sync` rewrites) |
| O2 | `spark_ds41f/config.py` | `git status --porcelain --untracked-files=all -- .` and `git ls-files -z -- .` | the repo-wide checks see every other recipe → "deployment requires a clean local repository" forever |
| O3 | `spark_ds41f/cluster.py` | `profile_committed()` resolves `config/*.json` under the checkout's own path (via `git rev-parse --show-toplevel`) | git resolves `REV:config/x.json` from the top level → always False → the first `cluster sync` aborts "the deployed commit does not carry it" |
| O4 | `config/site.json` (**new**, `git add -f`) | `{"shape": "tp4-ring"}` | ignored by upstream's `.gitignore`; without it every node falls back to the recipe's `default_shape` |
| O5 | `packages/spark_ds41/spark_ds41/scheduler/mixin.py` + `packages/spark_ds41/tests/v1/worker/test_blast_radius.py`, and `upstreams.lock.json` carrying the patched tree digest | carry upstream **PR #1389** verbatim: the quarantine stores a `RequestError(code="numerical_corruption", …, retryable=True)` instead of a bare `str`, plus the PR's msgpack round-trip test; `sources.spark_ds41.expected_tree` moves to the patched tree | a request flagged `SinkOutcome.CORRUPTED` is the one case that kills the APIServer: `grammar_compile_error_reqs` is typed as `RequestError`, so msgspec rejects the string, `AsyncLLM.output_handler` dies and rank 0 exits — every in-flight request fails and the cluster is down until restart (#1388). Re-apply = re-apply PR #1389 (unmerged) until a tag carries it |

`config/cluster.json` is also rewritten for this site. It is a **site file**, not a patch: the
release lock lives in `releases/spark-ds41f-1209/cluster.json` and is untouched. The per-setting
table with a verdict for each difference is in the recipe's `README.md`;
`dev-tools/vendor/appliers/site-values.py` is the executable version of it.

**2026-12-11 shape change (host-baseline run).** The applier's served shape is now env-driven
(`RECIPE_SHAPE`, default **`tp4-ring`** — upstream's qualified shape, owner decision D4/D7: the
`copy_drafts_max_drafts` mitigation is never applied to it). The site-specific block —
`tp4-ring-4k` — is built **only when `RECIPE_SHAPE` names it**, and is re-pointed at upstream's
retained 4 KiB fallback kernel `7.0.0-1019-nvidia` (the 6.17.0-1032-nvidia pin retired:
the "7.x breaks ring NCCL" reason was the KHO root cause, fixed by `kho=off`, which the
DGX OS 26.09.2 OTA supplies via `nvidia-spark-grub-kho`). The MOK enrollment completed on all
four nodes on 2026-12-11/12 and the lane serves the default `tp4-ring`; the rollback tree is
reproduced only with **`RECIPE_DEPLOY_BRANCH=dev RECIPE_SHAPE=tp4-ring-4k
RECIPE_COPY_DRAFTS=30`**. During the validation window the served tree is
**`RECIPE_DEPLOY_BRANCH=dev`** alone; the flip-back to `main` precedes promotion.
The vendored closure also gained `host/kernel-memory/` at this point — `scripts/configure-swap`
installs its unit at serve time and the extraction had missed it (blob-SHA-verified against the
pin). Site host tooling renamed the same day: `site/fabric/scripts/node/host/`
`kernel-align-fresh.sh` → **`kernel-align-64k.sh`** (thin wrapper over upstream's
`scripts/install-64k-kernel`) and `driver-align-173.sh` → **`driver-align-178.sh`** (pins the
580.178.04 component set; the archive no longer carries it — Launchpad builds 33482155/33482154).
Re-apply recipe for the shape block: run `site-values.py` per the env lines above; the aligners
carry their own runbooks in-file.

**Deployment branch — `dev` for the validation window, `main` at rest.** For the 1209 cut-over the
owner validates on the sparks before promoting, so `deployment.branch` here and `DEPLOY_BRANCH` in
`site/lane.env` both say **`dev`** until the gates pass. `cluster sync` accepts only a commit
reachable from `origin/<that branch>`, and `bin/start.sh` refuses a checkout on another branch, so
the two values must agree. The flip-back to `main` is a two-line commit on `dev` **before**
promotion — the promoted tree must say `main`, and the applier's default stays `main`
(`RECIPE_DEPLOY_BRANCH=dev` reproduces the validation tree). The branch value is not a serve
input: it appears in no rendered launch, so flipping it changes only which commits may deploy.

**The KV-padding override — `shapes.tp4-ring-4k.speculative.copy_drafts_max_drafts: 30`.** Upstream's
`tp4-ring` carries `31`, which sizes the compressor-state ring to 64 rows and pads every KV block
(issue #1391): the same 10.5 GiB pool held 10,394,503 tokens (9.91×) at `31` and 12,032,860
(11.48×) at `30`; the decode magnitude is not established (README divergence row 18). It is a
**rollback-shape** override: the base `tp4-ring` keeps upstream's value and reads 16,126,901
tokens (15.38×), so the qualified 64 KiB shape is untouched. The applier emits it only when
`RECIPE_COPY_DRAFTS` is set **and** `RECIPE_SHAPE` names a non-default shape; the served tree is
reproduced with `RECIPE_DEPLOY_BRANCH=dev` alone, the rollback with
`RECIPE_DEPLOY_BRANCH=dev RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30`.

**1209 also brings a first-class site layer** — `config/site.json` may now carry `set{}` with
`distributed.master_addr`, `host.home`, `host.fan_control`, `deployment.{path,repository,branch}`
and the three socket interfaces, so those values need no `cluster.json` edit and no commit
(upstream `docs/setup.md` §4, forum `t384438` p248). We keep ours in `cluster.json` for now:
`bin/start.sh`'s drift check reads that file directly, and stacking a site-layer mechanism change
on top of an engine re-base would move two variables at once. Adopt `set{}` in its own change.

## Verify a re-vendor

```bash
python3 ../dev-tools/vendor/closure/extract.py --repo <upstream.git> --rev spark-ds41f-1209 \
    --lock releases/spark-ds41f-1209/upstreams.lock.json --out <dir> --suites 2026-12-09-…-tp4 …
python3 ../dev-tools/vendor/appliers/site-values.py upstream/config/cluster.json   # from upstream/
python3 ../dev-tools/vendor/appliers/nodes-map.py    upstream/config/nodes-ring4.json
python3 ../dev-tools/vendor/appliers/scope-git-checks.py
python3 ../dev-tools/vendor/appliers/scope-profile-path.py
```

```bash
# 1. the patch closure is byte-exact (no CR rewriting, no missing patch)
python3 - <<'PY'
import pathlib
root = pathlib.Path("deepseek-v41-flash-christopherowen/upstream")
bad = [str(p) for p in root.rglob("*")
       if p.is_file() and b"\r" in p.read_bytes()
       and p.suffix in {".py",".sh",".json",".md",".env",".patch",".yaml",".yml",".txt"}]
print("CR-bearing text files:", len(bad)); bad and print("\n".join(bad))
PY

# 2. only the intended files differ from the pin (a bare clone at the tag as <upstream.git>)
#    expect exactly 6 modified (config/cluster.json, upstreams.lock.json,
#    spark_ds41f/{config,cluster}.py, and the two O5 files
#    packages/spark_ds41/spark_ds41/scheduler/mixin.py plus
#    packages/spark_ds41/tests/v1/worker/test_blast_radius.py),
#    3 added (config/nodes-ring4.json, config/site.json, this file);
#    1,084 of the 1,090 pin files byte-identical.

# 3. it still works — on a node, or in WSL from a stand-in repo (the CLI imports fcntl):
python3 bin/spark doctor                    # configuration OK
python3 bin/spark render spark-0f0b         # the launch, byte-for-byte

# 4. modes survive: the node-side tooling runs bin/spark and the executed scripts/* as paths
git ls-files -s -- deepseek-v41-flash-christopherowen/upstream | grep -v '^100644' | wc -l   # 130
```

**Step 4 is not optional, and at 1209 it is clean tree-wide.** `git add` on this Windows
workstation records `100644` for everything, so the re-vendor must restore every mode the pin
has with `git update-index --chmod=+x`; the 1126 tree shipped only the load-bearing `bin`/`scripts`
ones and left 99 helper scripts at `100644`, which the 1209 pass fixed (all **130** executable
files now match the pin).

## Byte identity and line endings

The build consumes the closure and **none of those files contain CR bytes upstream**, so `git am`
receives exact bytes. This recipe ships `.gitattributes` with `* -text`: measured on a workstation
with `core.autocrlf=input`, a CRLF blob hashes as `422c2b7a…` through the index without the
attribute and `c30dea8a…` (raw) with it. The cost of being wrong is a patch that silently no
longer applies, so the attribute stays.

`extract.py` streams files through `git archive`, which honours `.gitattributes` and applies no
`text`/`eol` conversion here (upstream declares none), and it preserves the pin's modes. When
re-vendoring, check both: the CR scan in step 1 above, and the `100755` count in step 4.

## Upstream drift

Rechecked **2026-12-12**: `main` is **22 commits past the pin** (tip `2ac5ddb7`), all of it
documentation, site and experiment records — **no `config/`, `upstreams.lock.json`, `releases/`,
`docker/`, `requirements/` or `packages/` change**, so nothing to re-pin and no shipping-tree fix to
adopt. Thirteen of those commits are one investigation:
`experiments/2026-12-10-ripal-{copy-drafts,cold-jit,c4-verification}`.

What those records establish, and why it matters to this lane:

- **No 1209 decode regression.** An external site reported 1209 RealMark RIPAL decode ~30–50 % below
  1126 at 77–105K context (gist, referenced by #1390); upstream reproduced the workload and measured
  **93.5–96.1 / 140.6–150.1 / 202.2–217.1 tok/s (C=1/2/4) at both copy-draft caps**, and a full cold
  recompile read the same. The report's numbers belong to that site's build or host.
- **The copy-draft cap neither changes decode nor causes corruption**: cap 31 and cap 16 read the
  same rates and flag at similar low rates. Our `copy_drafts_max_drafts: 30` therefore rests on the
  KV capacity alone — which is how this recipe documents it.
- The same lab **reproduced the sink-quarantine crash** (#1388) on the released image; see the issue
  table below.
- `docs/memory-profiles.md` was corrected on `main`: the shape table now matches `cluster.json`
  (`tp4-ring` 32 seqs / 16.5 GiB, `tp1`/`tp2-*` 3.0 GiB, `tp3-triangle` 16 seqs), the checkpoint is
  named `DeepSeek-V4.1-Flash-1017 @ 1bae0e10`, and **the external four-node 4 KiB receipt this
  recipe's shape comes from is now written down upstream** as the "earlier 10.5 GiB / 16-sequence
  sizing on the stock 4 KiB kernel". `docs/switchless-topology.md` carries the same corrections and
  NCCL `v2.32.3-1`; `docs/setup.md` §"9. Upgrading an existing site" still exists only on `main`.

**Filed against this release on 2026-12-09/10** (all open; none changes the build or the serve args):

| issue | one line |
|---|---|
| [#1391](https://github.com/christopherowen/spark-ds41f/issues/1391) | `copy_drafts_max_drafts: 31` pads every KV block 227,840 → 262,144 B: 13.8 % less KV in the same pool. Hits the 4 KiB shape by inheritance; the `tp4-ring-4k` rollback overrides to `30` and measures 12,032,860 tokens. The served `tp4-ring` keeps `31` and reads 16,126,901 tokens (15.38×). |
| [#1388](https://github.com/christopherowen/spark-ds41f/issues/1388), [#1389](https://github.com/christopherowen/spark-ds41f/issues/1389), [#1392](https://github.com/christopherowen/spark-ds41f/issues/1392), [#1394](https://github.com/christopherowen/spark-ds41f/issues/1394) | The `SinkOutcome.CORRUPTED` quarantine path kills the APIServer instead of isolating the request; confirmed on the released tag by several sites and by upstream's own RIPAL lab. Fixes proposed as PRs #1389/#1392 (**unmerged**); #1394 is a second crash in the same path when `prompt_logprobs` is on. |
| [#1395](https://github.com/christopherowen/spark-ds41f/issues/1395) | The TileLang **process-based** prepare path fails on native MoE kernels (`bits == 8 (32 vs. 8)`) and is caught into the threaded path — exactly the cold-boot warning this lane recorded as a designed fallback. Upstream bug, not ours. |
| [#1393](https://github.com/christopherowen/spark-ds41f/issues/1393) | Dropping `expandable_segments` on 1209's 4 KiB shape engages the contiguous pool; another site measures ~2.2 GiB/rank of allocator slack, no speed difference. Our engine reads `torch_allocator_slack=1.24 GiB` with 22.3 GiB free — a candidate A/B, not adopted. |
| [#1384](https://github.com/christopherowen/spark-ds41f/issues/1384) | `thinking_token_budget` silently ignored; `repetition_detection` server default dropped; `/v1/messages` `stop_reason` null on repetition stop. |
| [#1387](https://github.com/christopherowen/spark-ds41f/issues/1387) | Strict `json_schema` decodes at ~half speed on a ring: grammar bitmask rows cross the control LAN (Wi-Fi here). |
| [#1386](https://github.com/christopherowen/spark-ds41f/issues/1386) | At 60 sequences the greedy head's 256-row compact array overruns (Xid 13/43 in warmup). Out of scope at 16 sequences (96 rows). |
| [#1366](https://github.com/christopherowen/spark-ds41f/issues/1366) | A specific amortisation prompt loops to the 32K cap on the `candidate-79` line; 1107 answered it. Ready-made quality probe. |

Two upstream facts outlive this pin:

- **#1356 is open** (1120: a short `prompt_logprobs` request beside live decodes kills the engine,
  `prompt_ids` packed-ABI shape mismatch). Nothing in the 1209 notes claims it fixed. Keep
  `prompt_logprobs`, and `echo` + `logprobs`, off the endpoint — and with `prompt_logprobs` on, the
  quarantine path has a second crash (#1394).
- **#1036 is open** (XID 43 "unspecified launch failure" on all ranks, latency in the sparse
  attention indexer's BF16 projection). Plan for it: `bin/stop.sh` captures the four logs before
  removing containers, because the engine log exists nowhere else.

Beyond the pin (unmerged work and watch items): #1374/#1378 (tp4-ring expert-read and L2-prefetch
budgets), #1357/#1372 (`spark_ds41` recurrent-depth loop adapter), #1369 (a TP3 1M 4 KiB shape runs
out of KV before memory), #1396 (a DeadRows/OnlineAcceptanceEstimator starvation deadlock, open PR).
`docs/inspiration.md` on our side stays a watchlist; per upstream's AGENTS.md, their numbers are not
ours to publish before they ship.
