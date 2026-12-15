# VENDORED-AT — upstream `christopherowen/spark-ds41f`

- **upstream:** `github.com/christopherowen/spark-ds41f` (Apache-2.0)
- **pin:** tag **`spark-ds41f-1214`** (annotated, 2026-12-14) → commit
  `585cf27ce4ceaa7bc083a3b6899d7c99daf05406`
- **vendored:** 2026-12-15, closure-only (**1,109** files from the 1214 closure and the trees the
  build reads; the site layer edits 3 of them and adds 2, so 1,106 are byte-identical to the pin
  and **1,112 tracked files** carry this record).
  `.git` stripped; this tree is a subdirectory of `spark-recipes`, so `deployment.repository` is
  *this* repo and `deployment.path` is
  `{home}/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream`.
- **layout:** vendored in-repo (this subdirectory), not a fork and not a standalone checkout.
  Tooling: `../dev-tools/vendor/` — the closure-only extraction and the site appliers.
- **supersedes:** the 1209 vendor (2026-12-09), the 1126 vendor (2026-12-02), and the 1120
  adoption.

## What changed at this pin, in one paragraph

1214 is a **checkpoint release**, promoted three days after the 1214 weights appeared and built
as `candidate-83`. It switches the default model to `v41-flash-1214`
(`deepseek-ai/DeepSeek-V4.1-Flash-1214` @ `8108c1f477ea`; `v41-flash-1017` stays defined),
rebases onto canonical `vllm-project/vllm` `0.35` (`f07ca06331e1`, **24** thin seam patches),
and moves the base image to `cu135-nightly` `sha256:3b2e7471…` (CUDA `13.5.79`, Python `3.14.10`,
PyTorch `2.16`, FlashInfer `0.7.6.post1`, CuTe DSL `4.8.0`). TileLang stays `v0.1.16` (**14**
patches), NCCL `2.32.3-1` (**4**), sparknet `v0.6.0` (**2**). The separate `tile_kernels` source
retires — its kernels live in the vLLM series now — so the image carries **five** tree labels, not
six. Upstream also **omits `glp`** from the 1214 recipe until a 1214 GLP vector is qualified, and
ships the release **without a new benchmark suite**: every qualified shape still names its
`2026-12-09-spark-ds41f-1209-*` reference.

Two changes matter beyond the weights:

- **Checkpoint-fingerprinted Engram cache (#1407).** 1017 and 1214 have identical Engram tensor
  shapes and byte lengths, so the legacy `engram-layer{id}-tp{tp}-rank{rank}.packed` name+size
  check silently reused 1017's packed tables on 1214. The 1214 runtime hashes each layer's
  layout, sizes, shard basename and head/tail samples into the filename and prunes stale packs.
  On the host the directory is `upstream/cache/spark-ds41f/engram-264-v1/` (mounted `/cache`);
  clear it once when switching checkpoints, even though 1214 would repack on its own.
- **Prompt-encoding parity (`0009`).** The tokenizer path preserves the 8 visual/GUI grounding
  control tokens (`<｜polygon｜>`, `<｜point｜>`, `<｜box｜>`, `<｜ref｜>` and their closers, IDs
  `129271..129278`) inside assistant content, reasoning and tool-call arguments, and sets
  `padding=None` / `truncation=None` on `_plain_text_encoder` for token-ID parity with the
  checkpoint's shipped `encoding/encoding.py`.

**Our S1 sparknet patch stays retired** (it retired into sparknet v0.6.0 at 1209). **Site patch
O5 retires at this pin:** upstream PR #1389 is merged, so the sink-quarantine path already stores
`RequestError(code="numerical_corruption", …, retryable=True)` and `spark_ds41.tree` is upstream's
own digest again (`7ba33681…`). There is no site edit inside `packages/` any more.

**Weights fact for the upgrade:** the model block pins `8108c1f477ea`; HF `main` is
`1589ebaad349…` and the only difference is `README.md` (85 files, identical blobs otherwise).
Download the **pinned revision** (`hf download deepseek-ai/DeepSeek-V4.1-Flash-1214 --revision
8108c1f4…` or `bin/spark doctor --download`), or the snapshot path in `config/cluster.json` will
not exist. Size ≈ 510 GB per node.

## What is vendored, and what is not

| vendored | why |
|---|---|
| `spark_ds41f/` (the CLI), `bin/`, `scripts/`, `docker/`, `config/`, `releases/`, `requirements/`, `upstreams.lock.json`, `pyproject.toml`, `LICENSE`, root `*.md`, `.gitignore`, `.gitattributes`, `.dockerignore` | the tool, build inputs, the Dockerfile, the release lock |
| `packages/` — the `spark_ds41` runtime wheel source | `build prepare` exports it as a build context and `build image` installs it; the image's `spark_ds41.tree` label is its digest |
| `patches/` + the `candidate-83` closures (**24 vLLM + 14 TileLang + 4 NCCL + 2 sparknet** patches, 40 patches + 5 series) | `build prepare` applies them and refuses a missing patch |
| `manifests/sources/`, `manifests/suites/2026-12-09-spark-ds41f-1209-tp4{,-c32,-sampled,-single-stream}` | `build prepare --lock`, the qualified-shape identity (`tp4-ring`'s `benchmark_reference`), and the release's own suites |
| `releases/spark-ds41f-1214/` | the release lock and cluster profile the build reads |
| `experiments/2026-09-29-determinism/` | `sonar.py` hard-codes it for `sonar mixed`; keeps the `bench --suite` menu working |
| `docs/` (including the new `model-watch.md`), `host/kernel-memory/`, `host/recovery/` | cited by this recipe's docs; `scripts/configure-swap` and `scripts/host-recovery` install them at serve time |

**Not vendored:** bench receipts under `experiments/**/{runs,receipts,results}`, the other
`manifests/suites` histories, `manifests/baselines`/`benchmarks` (read only by `render_docs.py`
and `bench`'s optional reference lookup), `tests/`, `state/`, `site/`, `.github/`. Nothing in
build, doctor, cluster or start reads them.

## The site edits (re-apply after every re-vendor)

Each one exists because this checkout is **not** the repository root, and upstream's tooling
assumed it was. Scripts: `../dev-tools/vendor/appliers/` (tracked); the closure-only extraction
they run against is `../dev-tools/vendor/closure/` — see `../dev-tools/vendor/README.md`.

| # | file | change | what breaks without it |
|---|---|---|---|
| O1 | `config/nodes-ring4.json` (**new**, committed) | our ring map, 2-PF subset | the map cannot be named `*.local.json` (upstream's secret scan fails a *tracked* one) and cannot be `config/nodes.json` (the three-node default `cluster sync` rewrites) |
| O2 | `spark_ds41f/config.py` | `git status --porcelain --untracked-files=all -- .` and `git ls-files -z -- .` | the repo-wide checks see every other recipe → "deployment requires a clean local repository" forever |
| O3 | `spark_ds41f/cluster.py` | `profile_committed()` resolves `config/*.json` under the checkout's own path (via `git rev-parse --show-toplevel`) | git resolves `REV:config/x.json` from the top level → always False → the first `cluster sync` aborts "the deployed commit does not carry it" |
| O4 | `config/site.json` (**new**, `git add -f`) | `{"shape": "tp4-ring"}` | ignored by upstream's `.gitignore`; without it every node falls back to the recipe's `default_shape` |

**Retired:** O5 (PR #1389) — merged upstream at 1214; no site file under `packages/` moves any
label. The 1209-era O5 re-apply recipe is history, recorded in `research.md`.

`config/cluster.json` is also rewritten for this site. It is a **site file**, not a patch: the
release lock lives in `releases/spark-ds41f-1214/cluster.json` and is untouched. Against that
profile the served file differs in **13 leaf values** — 10 changed (deployment path/repository/
branch, `distributed.*`, the three socket interfaces, `serve_args`' served name, the shape note),
2 added (`host.fan_control: false`, `deployment.branch`), 1 removed (`upstreams_config`). The
per-setting verdict table is in the recipe's `README.md`; `../dev-tools/vendor/appliers/site-values.py`
is the executable version of it.

**Shape and branch (2026-12-15).** The served shape is `tp4-ring` (upstream's qualified shape;
the applier's `RECIPE_SHAPE` defaults to it), and the site-specific rollback block `tp4-ring-4k`
is built only when `RECIPE_SHAPE` names it. Note that 1214's base `tp4-ring` now carries
`speculative.copy_drafts_max_drafts: 30` — the value our rollback override already used — so #1391's
KV padding no longer applies to either shape; the override stays in the rollback block because it
documents the shape's own sizing. The validation window runs the nodes off **`dsv41-1214`**
(`deployment.branch` and `site/lane.env` `DEPLOY_BRANCH` agree), and the flip-back to `main`
precedes promotion. Reproduce the tree with:

```bash
RECIPE_DEPLOY_BRANCH=dsv41-1214 python3 site-values.py config/cluster.json
RECIPE_DEPLOY_BRANCH=dsv41-1214 RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30 \
    python3 site-values.py config/cluster.json      # adds the rollback block, then re-run the first
```

## Verify a re-vendor

```bash
python3 ../dev-tools/vendor/closure/extract.py --repo <upstream.git> --rev spark-ds41f-1214 \
    --lock releases/spark-ds41f-1214/upstreams.lock.json --out <dir> \
    --suites 2026-12-09-spark-ds41f-1209-tp4 2026-12-09-…-tp4-c32 …-sampled …-single-stream
python3 ../dev-tools/vendor/appliers/site-values.py config/cluster.json   # from upstream/
python3 ../dev-tools/vendor/appliers/nodes-map.py    config/nodes-ring4.json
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
#    expect exactly 3 modified (config/cluster.json, spark_ds41f/{config,cluster}.py),
#    3 added (config/nodes-ring4.json, config/site.json, this file);
#    1,106 of the 1,109 pin files byte-identical.

# 3. it still works — on a node, or in WSL from a stand-in repo (the CLI imports fcntl):
python3 bin/spark doctor                    # configuration OK
python3 bin/spark render spark-0f0b         # the launch, byte-for-byte

# 4. modes survive: the node-side tooling runs bin/spark and the executed scripts/* as paths
git ls-files -s -- deepseek-v41-flash-christopherowen/upstream | grep -v '^100644' | wc -l   # 130
```

**Step 4 is not optional.** `git add` on this Windows workstation records `100644` for everything,
so the re-vendor must restore every mode the pin has with `git update-index --chmod=+x`; all
**130** executable files match the pin's census at this pin. (The 1214 tree's paths happen to
overlap the old index, which preserves the mode on `git add` here with `core.filemode=false` —
verify the list, do not assume it.)

## Byte identity and line endings

The build consumes the closure and none of those files are CRLF-converted: this recipe ships
`.gitattributes` with `* -text`, and `extract.py` streams files through `git archive`. The only
CR bytes in the tree are the pin's own (two PNGs and four `.csv` audit files under
`docs/serving-audit-2026-10-01/`) — byte-identical to the pin, not checkout damage.

## Upstream status at 1214

The release itself says it: *"Released rapidly … without a new 16-shape release-suite benchmark
run; each qualified shape retains its recorded `spark-ds41f-1209` reference until a dedicated 1214
qualification round is measured."* Treat the bench as part of adoption, not an afterthought.

| item | status |
|---|---|
| Engram checkpoint switch (#1407) | **fixed at this pin** (fingerprinted packs, stale-prune) |
| Sink-quarantine crash (#1388 / PR #1389) | **merged upstream at this pin** — O5 retired |
| #1391 `copy_drafts_max_drafts: 31` KV padding | **moot at this pin**: base `tp4-ring` ships `30` |
| #1356 / #1394 `prompt_logprobs` beside live decode | not claimed fixed; keep the parameter off the endpoint |
| #1036 XID 43 engine deaths | not claimed fixed; `bin/stop.sh` still captures the four logs first |
| #1395 TileLang process-prepare fallback | not claimed fixed; it remains a designed fallback, not an error |
| #1396 parser starvation deadlock | not claimed fixed by the release notes; vLLM `0.35` does carry new grammar/sampling IPC, so re-test rather than assume |

Watch: a **bench-qualified** 1214 release (the release notes promise a dedicated qualification
round) and a 1214 GLP vector. Re-check the forum thread `t384438` and the tag list before any
further re-pin; 1209-era investigation records live in `research.md`.
