# VENDORED-AT — upstream `christopherowen/spark-ds41f`

- **upstream:** `github.com/christopherowen/spark-ds41f` (Apache-2.0)
- **pin:** tag **`spark-ds41f-1126`** (annotated, 2026-11-26) → commit
  `890f8654bb484cb4b5006f7e9c26d50cb60c3610`
- **vendored:** 2026-12-02, closure-only (**1,482** files from the 1126 closure + 4 site files =
  **1,486 tracked files** after the site layer). `.git` stripped; this tree is a
  subdirectory of `spark-recipes`, so `deployment.repository` is *this* repo and
  `deployment.path` is `{home}/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream`.
- **layout:** vendored in-repo (this subdirectory), not a fork and not a standalone checkout. A
  fork would have to be updated and reconciled for every upstream change; a standalone checkout
  at the repo root would change what every node pulls. In-repo costs only the four site patches
  below. Tooling: `../dev-tools/vendor/` — the closure-only extraction and the site appliers.
- **superseded:** the original 1107 adoption plan and the `taoofshawn/spark-ds41f` fork branch
  (`site-shawndo`); neither is in use.

## What is vendored, and what is not

| vendored | why |
|---|---|
| `spark_ds41f/` (the CLI), `bin/`, `scripts/`, `docker/`, `config/`, `releases/`, `requirements/`, `upstreams.lock.json`, `pyproject.toml`, `LICENSE`, root `*.md`, `.gitignore`, `.gitattributes`, `.dockerignore` | the tool, build inputs, the Dockerfile, the release lock |
| `patches/` + the five series closures under `experiments/` (**778 files**: 761 patches + 17 series/include files — 742 vLLM, 14 TileLang, 4 NCCL, 1 tile_kernels, and the S1 sparknet patch byte-identical to 1120's) | `build prepare` applies them and refuses a missing patch |
| `manifests/sources/`, `manifests/suites/2026-11-26-spark-ds41f-1126-tp4/`, `releases/spark-ds41f-1126/` | `build prepare --lock`, the qualified-shape identity, and the release lock the build reads |
| `experiments/2026-09-29-determinism/` (319 files) | `sonar.py` hard-codes it for `sonar mixed`; keeps the `bench --suite` menu working |
| `docs/` (4.6 MB) | `README.md` here cites `setup.md`, `memory-profiles.md`, `switchless-topology.md` |
| `host/recovery/` (11 files) | `scripts/host-recovery` (setup stage 1) sources it |

**Not vendored:** ~30,800 files — bench receipts under `experiments/**/{runs,receipts,results}`,
`tests/`, `state/`, `site/`. Nothing in build, doctor, cluster or bench reads them.

## The four site patches (re-apply after every re-vendor)

Each one exists because this checkout is **not** the repository root, and upstream's tooling
assumed it was. Scripts: `../dev-tools/vendor/appliers/` (tracked); the closure-only extraction
they run against is `../dev-tools/vendor/closure/` — see `../dev-tools/vendor/README.md`.

| # | file | change | what breaks without it |
|---|---|---|---|
| O1 | `config/nodes-ring4.json` (**new**, committed) | our ring map, 2-PF subset | the node map cannot be named `*.local.json` (secret scan fails it) and cannot be `config/nodes.json` (the 3-node default that `cluster sync` rewrites) |
| O2 | `spark_ds41f/config.py` | `git status --porcelain --untracked-files=all -- .` and `git ls-files -z -- .` | the repo-wide checks see every other recipe → "deployment requires a clean local repository" forever |
| O3 | `spark_ds41f/cluster.py` | `profile_committed()` resolves `config/*.json` under the checkout's own path (via `git rev-parse --show-toplevel`) | git resolves `REV:config/x.json` from the top level → always False → the first `cluster sync` aborts "the deployed commit does not carry it" |
| O4 | `config/site.json` (**new**, `git add -f`) | `{"shape": "tp4-ring-4k"}` | ignored by upstream's `.gitignore`; without it the site's shape does not reach the nodes |

`config/cluster.json` is also rewritten for this site (deployment, master, sockets, GID pin
dropped, `tp4-ring-4k` added, served name, 4 KiB allocator). `host.home` is the pin's own
`$HOME` again since 2026-12-06 — `node_home()` resolves it per node from the map's `ssh_user`.
It is a **site file**, not a patch: the release lock lives in
`releases/spark-ds41f-1126/cluster.json` and is untouched.

**At 1126 the re-vendor is where most of O1–O4 stop being optional edits and become
inherited behaviour.** Upstream added `$HOME` as `host.home` and `config/site.json` as a
first-class site layer, so a stock checkout now deploys with no commit — but only from the
repository root. This tree is a subdirectory, so O2, O3 and O4 are still required exactly as
written; O1's name constraint (no `*.local.json`, no `config/nodes.json`) is unchanged.

### Site patch S1 — the sparknet WFE park (a *build-series* patch, not a checkout patch)

Distinct from O1–O4 above: those edit the vendored tooling; this one extends the sparknet
source series the image is built from, so it changes `local.spark-ds41f.sparknet.tree`.

| | |
|---|---|
| file | `experiments/2026-10-26-spark-ds41f-candidate/candidate-55/sparknet/0004-perf-oneshot-park-the-RoCE-proxy-on-the-doorbell-wi.patch` |
| series | **the only entry** in that directory's `series` (v0.6.0 upstreamed 0001–0003; the 1126 lock records `patch_count 0` for sparknet) |
| changes | `sparknet/oneshot/_roce_proxy.c` only: `SPARKNET_ROCE_WFE=1` parks the proxy thread on the GPU-written doorbell with `LDXR`+`WFET` instead of spin-polling; `SPARKNET_ROCE_WFE_SLICE_US` (default 1000) and `SPARKNET_ROCE_WFE_DRAIN_US` (default 2000) are its knobs; `roce_stat(7)/(8)/(9)` report engagement and the resolved values |
| identifiers (1120 base) | `patch_head f56c7c4515`, `expected_tree 326f1bb5200a`, `patchset_sha256 213bc99292…`, `patch_count 4` |
| identifiers (1126 base) | `patch_head fbcea6997275`, `expected_tree 402482c637fd`, `patchset_sha256 0bca46cc64…`, `patch_count 1` — derived by `build prepare --lock` on a node, never on Windows (see below) |
| what breaks without it | nothing — with `SPARKNET_ROCE_WFE` unset the idle branch is byte-for-byte the pre-patch code. It is a measured power optimisation, not a correctness fix |
| measured | −19.6 W four-node active load (−5.1 %) against flanking controls agreeing to 4.05 W; no latency cost (per-point median deltas ≤ 1.8 %); research.md 2026-11-29 + the 2026-11-30 plug correlation |
| why it is a series patch | the proxy `.c` is compiled at **runtime** by `_proxy.py`, hashing the source file it reads; a `docker cp` is erased by `bin/start.sh --replace`, so the only durable route is the build series |

**Derive the identifiers on a Linux node.** `git am` normalizes line endings, so a Windows
checkout yields a different `patch_head`/`expected_tree` from upstream's toolchain — and
`build prepare --lock` then refuses the tree. Run it on a node, then copy the four values into
**both** `upstreams.lock.json` and the source manifest.

Re-applying after a re-vendor: copy the patch into that directory, make `series` list that one
name, and re-pin **both** `upstreams.lock.json` and `manifests/sources/2026-11-26-…-source.json`
(a mismatch between them is what `doctor` reports as "patch-set fingerprint differs"). Then `bin/spark build prepare --lock --only sparknet` re-derives `patch_head` and
`expected_tree` — **do not hand-write those two**, `git am` hashes depend on the committer
identity the toolchain pins (`PATCH_COMMITTER`, `build.py:325`); a locally computed head will
differ and `build prepare` will refuse the series.

### Verify a re-vendor

```bash
# 1. the patch closure is byte-exact (no CR rewriting, no missing patch)
python3 - <<'PY'
import pathlib
root = pathlib.Path(".")
bad = [str(p) for p in root.rglob("*")
       if p.is_file() and b"\r" in p.read_bytes()
       and p.suffix in {".py",".sh",".json",".md",".env",".patch",".yaml",".yml",".txt"}]
print("CR-bearing text files:", len(bad)); bad and print("\n".join(bad))
PY

# 2. only the intended files differ from the pin
git -C <a checkout at 890f8654> diff --stat 890f8654 -- .     # expect exactly 6 modified files:
                                                              # config/cluster.json, upstreams.lock.json,
                                                              # manifests/sources/2026-11-26-…-source.json,
                                                              # spark_ds41f/{config,cluster}.py,
                                                              # experiments/…/sparknet/series
                                                              # + 4 added: nodes-ring4.json, site.json,
                                                              # the S1 patch, VENDORED-AT.md
                                                              # (1,476 of the 1,486 tracked files are byte-identical)

# 3. it still works
python3 bin/spark doctor                    # configuration OK
python3 bin/spark --cluster-config config/cluster.json cluster start     # the plan, no --apply

# 4. modes survive: the node-side tooling runs bin/spark and the executed scripts/* as paths
git ls-files -s -- bin scripts | grep -v '100644'
```

**Step 4 is not optional.** The first vendor pass committed the whole tree `100644`, and upstream pins
`bin/spark` plus every executed script (`memguard.sh`, `memguard-start.sh`, `host-recovery`,
`configure-swap`, `install-*`, `lab_idle_start.sh`) at `100755`. A mode-stripped checkout fails on the
nodes with `Permission denied` at `cluster start` — it did, on the first bring-up. Restored in
`4f9d77f`, `2edb188`, `2bb68d0`; blob SHAs match the pin, so only modes changed.

## Byte identity and line endings

The build consumes 730 files and **none of them contain CR bytes upstream**, so `git am`
receives exact bytes. This recipe ships `.gitattributes` with `* -text`: measured on a
workstation with `core.autocrlf=input`, a CRLF blob hashes as `422c2b7a…` through the index
without the attribute and `c30dea8a…` (raw) with it. The cost of being wrong is a patch that
silently no longer applies, so the attribute stays.

**When re-vendoring, extract to a Linux filesystem.** Applying the site scripts on Windows
with a default text-mode writer is what produced CRLF in `cluster.json` and `cluster.env` on
the first attempt; the appliers now force `newline="\n"`, but the vendored *unmodified* files
must never pass through a text-mode copy tool either.

## Upstream drift

Rechecked **2026-12-06**. `main` is **49 commits past the pin**
(`git rev-list --count 890f8654..origin/main`; tip `4cc0b8c8`), 10 of them since the 2026-12-02
audit's `18fd762c`. **None of it changes the image or the serve args:** the only build/serve
input touched in `890f8654..main` is `config/release-tests.json` (+1 line) — no
`config/cluster.json`, `upstreams.lock.json`, `releases/` lock, `docker/` or `requirements/`
change. The rest is candidate work under `experiments/` (candidate-75/76/77/78, DFly2 drafting
`0870`, PP, and the 4 KiB contiguous-pool experiment #1348, **closed unmerged**) plus host
tooling on `main`: site settings without a commit (`config/site.json.set`, `50aa26a`),
first-start progress and model/kernel checks, `sync_node_map --hostname` (#1344), LLDP-aware
cabling, fan-control 0.1.5 with driver-refusal handling and `host.fan_control` honoured
(#1355/#1358), `configure-time-sync` and a hardware-clock warning in `doctor --live` (#1364),
and GLP/first-start warning lines.

The earlier revision of this section said "**63** commits past the pin" at that same tip; the
figure is not reproducible — `git rev-list --count 890f8654..18fd762c` is **39**. Most likely it
counted PR numbers or pre-merge branches. Use the command, not the prose.

**Deploy only a promoted `spark-ds41f-*` tag, and the next one is imminent** — the owner said
benching for it started 2026-12-01 and a release follows (forum `t384438` p235, 2026-12-02), and
`candidate-78` qualification is in flight (#1360, forum p251). Do **not** re-vendor to `main`;
re-pin when the tag ships.

Two upstream facts outlive this pin: **#1348** is closed unmerged, so nothing upstream replaces
`expandable_segments` on 4 KiB pages (divergence setting 7 stays as it is); and **#1356** is open
and unfixed — a short prompt-logprobs request beside live decodes kills the engine, and
`prompt_logprob.py` is unchanged in 1126, so this lane is probably exposed. Keep
`prompt_logprobs`, and `echo` + `logprobs`, off the endpoint until it is fixed.
