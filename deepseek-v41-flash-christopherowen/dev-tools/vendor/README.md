# vendor — re-vendor tooling

Two steps, in this order. `upstream/VENDORED-AT.md` is the authoritative record of the pin, the
site patches, the retired S1 sparknet patch and the byte-identity checks; this file covers only
the tooling.

## 1. Materialise the closure-only tree — `closure/`

The vendored tree is **not** a copy of the upstream repository: it is the patch-series closure
(the release lock's seeds followed through each series' `include`/`series` lines) plus the trees
the build, doctor, cluster and bench commands read. For 1209 that is **1,087 files**; the site
layer edits 3 of them and adds 2, giving the **1,090 tracked files** recorded in `VENDORED-AT.md`
(including that record itself).

```bash
# once, in a scratch directory
git clone --bare https://github.com/christopherowen/spark-ds41f upstream.git
git -C upstream.git fetch --tags

python3 closure/extract.py --repo upstream.git --rev spark-ds41f-1209 \
    --lock releases/spark-ds41f-1209/upstreams.lock.json --out vendor-1209 \
    --suites 2026-12-09-spark-ds41f-1209-tp4 2026-12-09-spark-ds41f-1209-tp4-c32 \
             2026-12-09-spark-ds41f-1209-tp4-sampled 2026-12-09-spark-ds41f-1209-tp4-single-stream
```

`extract.py` streams its files through `git archive`, so the bytes and the modes are the pin's
own, and it prints the executable census (1209: **130** — restore them in the index with
`git update-index --chmod=+x` after `git add` on a Windows workstation, which records `100644`).
`--suites` names the `manifests/suites/` directories to carry; the release's own suite set is what
`tp4-ring`'s `benchmark_reference` needs.

`closure.py` is the closure walk on its own (it prints the file list from a lock at a revision);
`vendorbuild.py` is the unfinished 1126 variant of `extract.py` and is kept only as history.

## 2. Apply the site layer — `appliers/`

| script | what it does |
|---|---|
| `site-values.py` | rewrites `config/cluster.json` for this site and writes `config/site.json` (O4) |
| `nodes-map.py` | writes `config/nodes-ring4.json` (our 2-PF ring map, O1) |
| `scope-git-checks.py` | adds `-- .` to `git status` / `git ls-files` in `spark_ds41f/config.py` (O2) |
| `scope-profile-path.py` | resolves `profile_committed()` under the checkout's own path in `spark_ds41f/cluster.py` (O3) |
| `verify-vendor.sh` | applies the layer to a candidate tree, commits it into a stand-in repo, and runs upstream's `doctor`, `render` and the start plan |

Run them **from the tree root** (`upstream/`), after `extract.py`. `nodes-map.py` takes the map
path as its argument; `site-values.py` defaults to `config/cluster.json`.

`site-values.py` writes the deployment branch as **`main`** unless `RECIPE_DEPLOY_BRANCH` says
otherwise, and emits the site shape's `speculative.copy_drafts_max_drafts` block only when
**`RECIPE_COPY_DRAFTS`** is set. The 1209 validation tree needs both: it was produced with
`RECIPE_DEPLOY_BRANCH=dev RECIPE_COPY_DRAFTS=30 python3 site-values.py config/cluster.json`, and
the flip-back commit returns the branch to the default while keeping the KV override. Rerunning
the applier on an already-applied tree is safe (the site note is appended only once).

**After the site layer** the tree differs from the pin in 3 edited files (`config/cluster.json`,
`spark_ds41f/config.py`, `spark_ds41f/cluster.py`) plus 2 added (`config/nodes-ring4.json`,
`config/site.json`) — the counts in `VENDORED-AT.md`. There is no sparknet series edit at 1209:
S1 retired into the release lock.

## Verify a re-vendor

```bash
python3 bin/spark doctor                                   # configuration OK
python3 bin/spark render spark-0f0b                        # the launch, byte-for-byte
```

The CLI imports `fcntl`, so run those on a node — or from WSL on the workstation, with the tree
committed into a stand-in repository (that is what `verify-vendor.sh` sets up) — never from a
Windows Python. Plus the three checks in `VENDORED-AT.md` §"Verify a re-vendor": no CR-bearing
text files, only the intended files differ from the pin, and the `100755` modes survive.
