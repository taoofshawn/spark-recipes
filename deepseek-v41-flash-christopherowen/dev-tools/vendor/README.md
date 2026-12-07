# vendor — re-vendor tooling

Two steps, in this order. `upstream/VENDORED-AT.md` is the authoritative record of the pin, the
four site patches, the S1 sparknet patch and the byte-identity checks; this file covers only the
tooling.

## 1. Materialise the closure-only tree — `closure/`

The vendored tree is **not** a copy of the upstream repository: it is the patch-series closure
(the release lock's seeds followed through each series' `include`/`series` lines) plus the files
the build, doctor, cluster and bench commands read. For 1126 that is **1,482 files**; the site
layer adds 4, giving the **1,486 tracked files** recorded in `VENDORED-AT.md`.

```bash
# once, in a scratch directory
git clone --bare https://github.com/christopherowen/spark-ds41f upstream.git
git -C upstream.git fetch --tags

# per pin: edit REV and LOCK at the top of extract.py / vendorbuild.py first
python3 closure/vendorbuild.py        # writes vendor-<tag>/  (extract.py is the narrower variant)
```

`closure.py` is the closure walk on its own (it prints the file list from a lock at a revision);
`vendorbuild.py` materialises a tree. Both take `REV` and `LOCK` as constants — change them for
the next tag, and derive S1's identifiers on a node afterwards, never on Windows (`git am`
line-ending normalisation changes the hashes; `VENDORED-AT.md`).

## 2. Apply the site layer — `appliers/`

| script | what it does |
|---|---|
| `site-values.py` | rewrites `config/cluster.json` for this site |
| `nodes-map.py` | writes `config/nodes-ring4.json` (our 2-PF ring map) |
| `scope-git-checks.py` | adds `-- .` to `git status` / `git ls-files` in `spark_ds41f/config.py` (patch O2) |
| `scope-profile-path.py` | resolves `profile_committed()` under the checkout's own path in `spark_ds41f/cluster.py` (patch O3) |
| `verify-vendor.sh` | applies the layer to a candidate tree, commits it into a stand-in repo, and runs upstream's `doctor`, `doctor --live`, `cluster start` plan and `render` |
| `vendor.sh` | the **1120-era** one-shot (hardcodes `spark-ds41f-1120`); kept as the record of that pass — for a new pin use `closure/` or edit its `PIN`/tag lines |

Then create `config/site.json` (`{"shape": "tp4-ring-4k"}`, committed with `git add -f` — upstream
ignores it) and re-apply the S1 sparknet patch plus its two re-pin files per `VENDORED-AT.md`
§"The four site patches" and §"Site patch S1".

**After the site layer alone** the tree differs from the pin in 3 edited files (`config/cluster.json`,
`spark_ds41f/config.py`, `spark_ds41f/cluster.py`) plus 2 added (`config/nodes-ring4.json`,
`config/site.json`). **The finished tree** also carries the S1 patch and its lock/manifest re-pin:
6 edited + 4 added, 1,476 byte-identical — the counts in `VENDORED-AT.md`.

## Verify a re-vendor

```bash
python3 bin/spark doctor                                   # configuration OK
python3 bin/spark --cluster-config config/cluster.json render spark-0f0b   # the launch, byte-for-byte
```
plus the three checks in `VENDORED-AT.md` §"Verify a re-vendor": no CR-bearing text files, only
the intended files differ from the pin, and the `100755` modes survive.
