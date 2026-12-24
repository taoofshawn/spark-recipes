# VENDORED-AT — upstream `christopherowen/spark-ds41f`

- **upstream:** `github.com/christopherowen/spark-ds41f` (Apache-2.0)
- **pin:** tag **`spark-ds41f-1221`** (annotated `2c3ad0c7`, 2026-12-21; the tag message is empty —
  the release notes are the pin commit's message) → commit
  `4167330a5ed427130c5c40873842bafc83b9b189`
- **vendored:** 2026-12-23, closure-only (**1,229** files from the 1221 closure and the trees the
  build reads; the site layer edits 3 of them and adds the rest, so 1,226 are byte-identical to
  the pin and **1,237 tracked files** carry this record — that includes the five files of the
  temporary SparkNet experiment added 2026-12-24).
  `.git` stripped; this tree is a subdirectory of `spark-recipes`, so `deployment.repository` is
  *this* repo and `deployment.path` is
  `{home}/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream`.
- **layout:** vendored in-repo (this subdirectory), not a fork and not a standalone checkout.
  Tooling: `../dev-tools/vendor/` — the closure-only extraction and the site appliers.
- **supersedes:** the 1214 vendor (2026-12-15), the 1209 vendor (2026-12-09), the 1126 vendor
  (2026-12-02), and the 1120 adoption.

## What changed at this pin, in one paragraph

1221 is the first **bench-qualified release since 1209**, promoted as `candidate-87` with its own
two-boot tp4-ring Sonar suites (`manifests/suites/2026-12-21-spark-ds41f-1221-tp4*`) plus a 16-shape
matrix benchmark, so `tp4-ring`'s `benchmark_reference` is first-party again (the other shapes
intentionally keep their recorded 1209 references). The model pin is unchanged —
`deepseek-ai/DeepSeek-V4.1-Flash-1214` @ `8108c1f477ea` — and so is the base image
`sha256:3b2e7471…` (CUDA `13.5.37`, Python `3.14`, PyTorch `2.16`, FlashInfer `0.7.6.post1`,
CuTe DSL `4.8`); the release image is `spark-ds41f:1221` (`sha256:14dee1a1…`). The vLLM `0.35`
rebase is retained and its seam series grows **24 → 44** patches; TileLang stays `v0.1.16`
(`640fdcae3cd9`) and now carries **21** patches (the 13 candidate-era patches retained in place,
plus new `0014`–`0021`); NCCL `2.32.3-1` (**4**) is unchanged; sparknet moves to `v0.9.4` (**5**
patches, series relocated). The image still carries **five** tree labels. Upstream re-introduces a
GLP vector in the release profile (msuiche's cyber-GLP build); our site layer pops the block —
stock checkpoint only. New at this pin: packed-FP4 SMEM TMA prefill, unpacked-FP4 SMEM M=2..15
1-bit decode, Zero-SM DirectMesh collectives, lossless Coupled Gumbel-Max stock sampling, 8-segment
SP prefill interleaving, 1M context on the tp1/tp2-* shapes via SparkNVMeKVConnector offload, and
four co-served 0.0-ULP batch-isolated endpoints (flash, weightless, lite, ultra).

Two changes matter beyond the weights:

- **Bench-qualified tp4-ring suites return.** 1209 shipped suites; 1214 shipped none. 1221 records
  its own two-boot tp4-ring Sonar runs and a matrix benchmark, so the qualified-shape identity
  (`tp4-ring`'s `benchmark_reference` → `manifests/suites/2026-12-21-spark-ds41f-1221-tp4`) no
  longer leans on a 1209 receipt. The other shapes keep their recorded 1209 references — upstream's
  promotion commit says so verbatim.
- **The FP4/TileLang kernel expansion and the four 0.0-ULP endpoints.** The packed/unpacked-FP4
  SMEM paths, Zero-SM DirectMesh collectives and the co-served flash/weightless/lite/ultra
  endpoints (batch-isolated at 0.0 ULP) are what the doubled vLLM series and the TileLang
  `0014`–`0021` patches carry. Engram checkpoint fingerprinting is now upstream default; the
  weights are unchanged at this pin, so bring-up should report the existing packs `reused=True`.

**Our S1 sparknet patch stays retired** (its fix lives in sparknet itself; this pin's sparknet is
`v0.9.4`). **Site patch O5 stays retired:** PR #1389 merged upstream at 1214, `spark_ds41.tree` is
upstream's own digest again (`52cdb543…`), and there is still no site edit inside `packages/`.

**Weights fact for the upgrade:** the model block pins `8108c1f477ea`. Download the **pinned
revision** (`hf download deepseek-ai/DeepSeek-V4.1-Flash-1214 --revision 8108c1f4…` or
`bin/spark doctor --download`), or the snapshot path in `config/cluster.json` will not exist.
Size ≈ 510 GB per node.

## What is vendored, and what is not

| vendored | why |
|---|---|
| `spark_ds41f/` (the CLI), `bin/`, `scripts/`, `docker/`, `config/`, `releases/`, `requirements/`, `upstreams.lock.json`, `pyproject.toml`, `LICENSE`, root `*.md`, `.gitignore`, `.gitattributes`, `.dockerignore` | the tool, build inputs, the Dockerfile, the release lock |
| `packages/` — the `spark_ds41` runtime wheel source | `build prepare` exports it as a build context and `build image` installs it; the image's `spark_ds41.tree` label is its digest |
| `patches/` + the experiment series (**44 vLLM + 21 TileLang + 4 NCCL + 8 sparknet** patches, 77 patches + 5 series files) | `build prepare` applies them and refuses a missing patch. The vLLM series lives in `experiments/2026-12-18-tilelang-prefill/vllm/`; sparknet is that directory's 5-patch series plus the site's temporary 3-patch series under `experiments/2026-12-24-site-sparknet-stability/`; the TileLang series references 13 of its patches under `experiments/2026-10-26-spark-ds41f-candidate/{1107,candidate-77,candidate-83}/tilelang/` — relative paths, load-bearing |
| `manifests/sources/` (**42** manifests, newest `2026-12-21-spark-ds41f-1221-source.json`), `manifests/suites/2026-12-21-spark-ds41f-1221-tp4{,-c32,-sampled,-single-stream}` | `build prepare --lock`, the qualified-shape identity (`tp4-ring`'s `benchmark_reference`), and the release's own suites |
| `releases/` (all eight profiles retained, `spark-ds41f-1221/` newest) | the release lock and cluster profile the build reads |
| `experiments/2026-09-29-determinism/` | `sonar.py` hard-codes it for `sonar mixed`; keeps the `bench --suite` menu working |
| `experiments/2026-10-26-spark-ds41f-candidate/{1107,candidate-77,candidate-83}/` | the TileLang series resolves 13 patches from here (see the patches row) |
| `experiments/2026-12-18-tilelang-prefill/{vllm,tilelang,sparknet}/` | the vLLM (44), TileLang local (`0014`–`0021`) and sparknet (5) patch series |
| `experiments/2026-12-24-site-sparknet-stability/` | the site's temporary series: 1221 sparknet plus candidate-89's 0006/0007/0010 (3 patches, 1 series, README) |
| `docs/` (including `model-watch.md` and the new `love/` page), `host/kernel-memory/`, `host/recovery/` | cited by this recipe's docs; `scripts/configure-swap` and `scripts/host-recovery` install them at serve time |

**Not vendored:** bench receipts under `experiments/**/{runs,receipts,results}` and the matrix
benchmark behind the 1221 suites, the other `manifests/suites` histories, `manifests/baselines`/
`benchmarks` (read only by `render_docs.py` and `bench`'s optional reference lookup), `tests/`,
`state/`, `site/`, `.github/`. Nothing in build, doctor, cluster or start reads them.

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

**Retired:** O5 (PR #1389) — merged upstream at 1214 and still merged; no site file under
`packages/` moves any label. The 1209-era O5 re-apply recipe is history, recorded in
`research.md`.

### Temporary site patch — SparkNet stability (2026-12-24)

The lane pins `spark-ds41f-1221` but runs with three SparkNet patches from upstream
`candidate-89` (`experiments/2026-12-24-site-sparknet-stability/README.md`) — the fixes upstream
closed issue [#1490](https://github.com/christopherowen/spark-ds41f/issues/1490) with:

- `0006` (`a82b5c9e`, dgx-spark-networking#15) — `DirectMesh` honors `SPARKNET_ROCE_TIMEOUT_MS`;
  it had been fixed at 10 s while the config said 60 s.
- `0007` (`5d3e0bfe`, #16) — the ring4 relay uses a bounded idle wait under host wake; it had
  slept on an untimed futex, so a late rank's data was never forwarded and the allgather timed out.
- `0010` (`719f2734`) — a failed DirectMesh worker releases every queued GPU wait, so the step
  raises instead of hanging. The C hunk is kept; the two test hunks are omitted because they
  depend on the skipped 0008/0009 tests.

The site series is `experiments/2026-12-24-site-sparknet-stability/sparknet/series`
(`include ../../2026-12-18-tilelang-prefill/sparknet/series` + the three patches). The active
source-manifest and root-lock sparknet records point at it: `patch_count` 8,
`patchset_sha256` `62858431e4728575f4052690e09098fd7c15cb91341b8e588db5cfd961fbc5b8`,
`patch_head` `6bde8c24685b9faff90ac072bd548c76bca4bf27`, `expected_tree`
`4e83dcdd5ba23938f4c57791447257a20ed16a16`. `container.image` and `site/lane.env` `IMAGE` are
`spark-ds41f:1221-sparknet-stability`; `container.expected_labels` and `site/lane.env`
`EXPECTED_LABELS` carry that sparknet tree and the other four 1221 labels unchanged. Not taken:
candidate-89's 0008/0009/0011/0012 and the candidate-88 vLLM/TileLang/spark_ds41 moves — a full
re-vendor is the path when an official release carries them.

`config/cluster.json` is also rewritten for this site. It is a **site file**, not a patch: the
release lock lives in `releases/spark-ds41f-1221/cluster.json` and is untouched. Against that
profile the served file differs in **34 leaf values** — 10 changed (deployment path/repository,
`distributed.*` master address and port, the three socket interfaces, tp4-ring's `nodes_config`
and note, `serve_args`' served name), 14 added (`deployment.branch`, `host.fan_control: false`,
and the 12 leaves of the `tp4-ring-4k` rollback block), 10 removed (the nine `glp` leaves —
upstream re-introduced an msuiche GLP vector in the 1221 profile
(`msuiche/DeepSeek-V4.1-Flash-1214-msuiche-cyber-GLP-L40` @ `551591433fca…`, served as
`deepseek-v4.1-flash-weightless`); the site layer pops the whole block, stock checkpoint only —
and `upstreams_config`). The per-setting verdict table is in the recipe's `README.md`;
`../dev-tools/vendor/appliers/site-values.py` is the executable version of it.

**Shape and branch (2026-12-23).** The served shape is `tp4-ring` (upstream's qualified shape;
the applier's `RECIPE_SHAPE` defaults to it), and the site-specific rollback block `tp4-ring-4k`
is built only when `RECIPE_SHAPE` names it — **upstream's 1221 release profile dropped the
block**, so our re-add is what keeps the rollback available
(`RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30`). The base `tp4-ring` keeps
`speculative.copy_drafts_max_drafts: 30` — the value our rollback override already used — so
#1391's KV padding no longer applies to either shape; the override stays in the rollback block
because it documents the shape's own sizing. The sparks run off **`dev`**
(`deployment.branch` and `site/lane.env` `DEPLOY_BRANCH` agree), and the flip-back to `main`
precedes promotion. Reproduce the tree with:

```bash
RECIPE_DEPLOY_BRANCH=dev python3 site-values.py config/cluster.json
RECIPE_DEPLOY_BRANCH=dev RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30 \
    python3 site-values.py config/cluster.json      # adds the rollback block, then re-run the first
```

## Verify a re-vendor

```bash
python3 ../dev-tools/vendor/closure/extract.py --repo <upstream.git> --rev spark-ds41f-1221 \
    --lock releases/spark-ds41f-1221/upstreams.lock.json --out <dir> \
    --suites 2026-12-21-spark-ds41f-1221-tp4 2026-12-21-spark-ds41f-1221-tp4-c32 \
             2026-12-21-spark-ds41f-1221-tp4-sampled 2026-12-21-spark-ds41f-1221-tp4-single-stream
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
#    1,226 of the 1,229 pin files byte-identical.

# 3. it still works — on a node, or in WSL from a stand-in repo (the CLI imports fcntl):
python3 bin/spark doctor                    # configuration OK
python3 bin/spark render spark-0f0b         # the launch, byte-for-byte

# 4. modes survive: the node-side tooling runs bin/spark and the executed scripts/* as paths
git ls-files -s -- deepseek-v41-flash-christopherowen/upstream | grep -v '^100644' | wc -l   # 130
```

**Step 4 is not optional.** `git add` on this Windows workstation records `100644` for everything,
so the re-vendor must restore every mode the pin has with `git update-index --chmod=+x`; all
**130** executable files match the pin's census at this pin. (The 1221 tree's paths mostly overlap
the 1214 vendor's index, which preserves the mode on `git add` here with `core.filemode=false` —
verify the list, do not assume it.)

## Byte identity and line endings

The build consumes the closure and none of those files are CRLF-converted: this recipe ships
`.gitattributes` with `* -text`, and `extract.py` streams files through `git archive`. The only
CR bytes in the tree are the pin's own — four PNGs (the serving-audit pair and the new
`docs/love/` art) and four `.csv` files re-rendered upstream at this pin — byte-identical to the
pin, not checkout damage.

## Upstream status at 1221

1221 ships its own bench-qualified tp4-ring suites — the first release since 1209 to do so — so
there is no adoption-debt caveat this time. Two release-blocking issues were addressed upstream at
this pin:

| item | status |
|---|---|
| #1419 3-part Engram timeout pause | **addressed upstream at this pin** |
| #1417 ZMTP heartbeats | **addressed upstream at this pin** |
| Engram checkpoint switch (#1407) | **fixed since 1214** (fingerprinted packs — now upstream default) |
| Sink-quarantine crash (#1388 / PR #1389) | **merged upstream since 1214** — O5 stays retired |
| #1356 / #1394 `prompt_logprobs` beside live decode | not claimed fixed; keep the parameter off the endpoint |
| #1036 XID 43 engine deaths | not claimed fixed; `bin/stop.sh` still captures the four logs first |
| #1395 TileLang process-prepare fallback | not claimed fixed; it remains a designed fallback, not an error |
| #1396 parser starvation deadlock | not claimed fixed by the release notes; vLLM `0.35` does carry new grammar/sampling IPC, so re-test rather than assume |

Watch: a newer release, the msuiche GLP vector upstream re-introduced in the 1221 release profile
(our lane omits it by design), the forum thread `t384438`, and the tag list before any further
re-pin; 1209-era investigation records live in `research.md`.
