# Site layer for the in-repo layout — `deepseek-v41-flash-christopherowen`

Applied to a vendored checkout of `christopherowen/spark-ds41f` living at
`spark-recipes/deepseek-v41-flash-christopherowen/upstream/`. The scripts are pin-independent
except `vendor.sh`, which hardcodes the 1120 pass it was written for; the current pin and the
closure extraction are described in `../README.md`.

| script | what it does |
|---|---|
| `vendor.sh` | the **1120-era** one-shot that builds the closure-only tree on a Linux node (1,099 files / 21.8 MB at 1120). Kept as the record of that pass; for the current pin use `../closure/`. |
| `verify-vendor.sh` | takes a vendored tree, applies the four patches below into a stand-in repo, and runs upstream's `doctor`, `doctor --live`, `cluster start` plan and `render` |
| `site-values.py` | rewrites `config/cluster.json` for this site |
| `nodes-map.py` | writes `config/nodes-ring4.json` (our ring) |
| `scope-git-checks.py` | adds `-- .` to `git status` and `git ls-files` in `spark_ds41f/config.py` |
| `scope-profile-path.py` | resolves `profile_committed()`'s probe under the checkout's own path in `spark_ds41f/cluster.py` |

## Why the four patches exist

Vendored inside `spark-recipes`, upstream's checkout is not the repository root. Everything
else in upstream is fine with that; four things are not:

1. **`tracked_secret_problems()`** (`config.py:633`) fails any *tracked* path ending
   `.local.json` → the node map is named `config/nodes-ring4.json`.
2. **`repository_dirty()`** (`config.py:616`) runs `git status` repo-wide → sees every other
   recipe. Scoped to `.`.
3. **`profile_committed()`** (`cluster.py:80`) probes `REV:<path>`, which git resolves from the
   repository top level → always False here, so the first `cluster sync` aborts. Resolved under
   the checkout's own path.
4. **`config/site.json`** must be tracked (`git add -f`) because it carries the site's shape.

Two filename notes:

- The node map **cannot** be `config/nodes.json`: that name is the 3-node triangle default and
  `cluster sync` rewrites it unconditionally from the head's file.
- `*.local.json` is forbidden for anything tracked, hence `nodes-ring4.json`.

## Byte identity

The build consumes the patch closure (778 files at 1126: 761 patches + 17 series/include files);
**none contain CR bytes** upstream, so `git am` gets exact bytes. The recipe ships
`.gitattributes` (at `deepseek-v41-flash-christopherowen/.gitattributes`) with `* -text`, which
was measured to keep a CRLF blob's hash unchanged where the default (`core.autocrlf=input`)
rewrote it. Re-verify after any re-pin:

```bash
git -C upstream diff --stat 890f8654      # after the site layer alone: 3 modified + 2 added;
                                          # the finished tree is 6 modified + 4 added
```
