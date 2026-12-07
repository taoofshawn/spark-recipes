# HANDOFF — adopt `spark-ds41f-1120` as the in-repo recipe `deepseek-v41-flash-christopherowen`

**STATUS: PLAN ONLY. Nothing built, nothing deployed, no lane touched, nothing committed.**
Every claim below was verified 2026-11-21/22 against the pinned upstream tree, the live nodes
(read-only), and a **working simulation of the in-repo layout** built and exercised at
`spark-0f0b:/tmp/sr-final` (no container started, nothing outside `/tmp` changed).

**Supersedes** `.research/HANDOFF-ds41f-adoption-20261122.md` (fork layout) and
`.research/spark-ds41f-adoption/spec-and-plan.md` (1107 pin). Those remain the provenance
record for the model/stack research. This document is the work order.

---

## 0. Answer to "is there any reason to avoid this?"

**No blocker. Four real obstacles, all small, all solved and verified in the simulation.**
The reason the earlier plan chose a fork was mechanical, not principled: upstream's tooling
runs git from *its own* checkout and assumed that checkout is the repository root. Vendored
inside `spark-recipes` that assumption breaks in four places — none of them about serving.

| # | obstacle (found by running it, not reading) | fix | verified |
|---|---|---|---|
| O1 | `tracked_secret_problems()` (`config.py:633`) fails any **tracked** path ending `.local.json` → the node map could not be committed under that name | name it `config/nodes-ring4.json` (it deliberately is **not** `config/nodes.json`: that name is the 3-node triangle default and `cluster sync` rewrites it unconditionally) | `tracked_secret_problems() == []` |
| O2 | the **repo-wide** `git status --untracked-files=all` (`config.py:616`) sees every other recipe's files → "deployment requires a clean local repository" forever (the head already carries 2 untracked NVFP4 bench receipts) | two-line patch: add `-- .` to `git status` and to `git ls-files -z` | scoped check reports `''` with dirt elsewhere; secret scan `[]` |
| O3 | `profile_committed()` (`cluster.py:80`) probes `REV:<path>` with git's **root-relative** resolution → always False here, so the first `cluster sync` would abort with "the deployed commit does not carry it" | patch: resolve `config/<x>.json` under the checkout's own path inside the repo (`git rev-parse --show-toplevel`) | `profile_committed(HEAD, config/cluster.json) == True`, `…/config/nope.json == False` |
| O4 | `config/site.json` is git-ignored by upstream **and** the secret-scan suffix rule matches nothing here, but the file must reach every node | commit it with `git add -f`; `cluster sync` also copies it from the head's working tree | `dirty: ''`, `secrets: []`, shape resolves to `tp4-ring-4k` |

Two more findings that do **not** block:

- **Nothing to worry about for patch byte-identity.** The build consumes 730 files: 5 series
  files + 725 patches. **Zero of them contain CR bytes** upstream (the 351 CR-bearing files
  live in `experiments/**/runs` and receipts, outside the closure). The vendored tree under
  this repo's `core.autocrlf=input` keeps all 1,098 unpatched files **byte-identical** to
  upstream (`git ls-tree` SHA comparison). The 6 CR-bearing files that *are* vendored are
  `docs/logo.png`, `docs/og.png` and 4 CSVs — none read by the build. Belt-and-braces: the
  recipe ships `deepseek-v41-flash-christopherowen/.gitattributes` with `* -text`, which was
  measured to preserve a CRLF blob's hash unchanged (`c30dea8a…` both sides) where the default
  rewrote it (`422c2b7a…`). See §3.5.
- **`cluster sync`'s detach is git-level, not our check.** A *tracked* modification anywhere in
  the repo still makes `git checkout --detach` refuse (verified: `error: Your local changes to
  the following files would be overwritten`). Untracked files elsewhere are fine (verified).
  That is correct behaviour and needs no patch — it just means "the repo must be clean of
  tracked edits", which it already is.

**One accepted, documented limitation:** `VENDORED-AT.md` provenance is *by inspection*, not
enforced at runtime — 3 files intentionally differ from upstream (the two patched modules and
`config/cluster.json`), 1,098 are byte-identical. The plan records the comparison command so
any future re-pin re-runs it.

---

## 1. What changes versus the fork plan

| | fork (previous plan) | **in-repo (this plan)** |
|---|---|---|
| delivery | `taoofshawn/spark-ds41f`, branch `site-shawndo` | directory `deepseek-v41-flash-christopherowen/` on the existing branch; **no new repo, no fork to create** |
| `deployment.repository` | `https://github.com/taoofshawn/spark-ds41f.git` | `https://github.com/taoofshawn/spark-recipes` (already the origin on all four nodes) |
| `deployment.path` | `{home}/code/spark-ds41f` | `{home}/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream` |
| `deployment.branch` | `site-shawndo` | the branch actually pushed (`main` once merged) |
| how nodes get the code | `git clone` a second checkout | **already there** — the recipe rides the existing `~/code/spark-recipes` checkout; `cluster sync` (or `git pull`) updates it |
| site commit | a commit in the fork | a commit in `spark-recipes`, so it travels through the normal PR flow |
| Phase-1 work | clone + fork + push | **vendoring + 4 patches + recipe layer**; no fork, no extra clone |

Everything else from the previous plan stands unchanged: 1120 pin (`d3d40d94`), 2-PF subset,
in-image NCCL, stock 4 KiB host with no memory saver, `tp4-ring-4k` shape at the 2026-10-17
receipt sizing, `deepseek-v41-flash` served name (proxy untouched), GID pin removed, teardown
rule, gates G1–G10, the `SWITCHLESS_BIDIRECTIONAL` A/B, bench/qualify, rollback.

---

## 2. Verified state, 2026-11-22

| | |
|---|---|
| serving now | `deepseek-v41-flash-tp4-switchless` (SGLang/knapcio): `dsv41-head` + 3× `dsv41-worker`, plus `model-name-proxy` on the head |
| node checkouts | `~/code/spark-recipes` on **`recipe-decoupling-phase1` @ `2231a08`**, all four nodes; origin `https://github.com/taoofshawn/spark-recipes`; **head carries 2 untracked NVFP4 bench receipts**, workers clean |
| workstation repo | `main` @ `9065fc0`, clean, origin over SSH (`git@github.com:taoofshawn/spark-recipes.git`, which authenticates as `taoofshawn`) |
| live netplan | 4-PF, `10.10.{1..4}.0/24` + P2 octet `+2`, MTU 9000, matches the committed expectation |
| RoCE GIDs | exactly one IPv4 RoCE v2 GID per PF, all 16 PFs, all 4 nodes (today at index 3) |
| host pins | kernel `6.17.0-1032-nvidia`, 4 KiB pages, driver `580.173.02`, Secure Boot on, **no** memory saver, **no** `dgx-fan-control` |
| weights | `DeepSeek-V4.1-Flash-1017` @ `1bae0e10` on all four nodes; 48 safetensors + index + config + 2 tokenizer files; 476 GiB blobs; Engram shards 47/48 local |
| free space / RAM | 1.15–1.33 TB per node; 8–12 GiB free while the lane serves, ≥100 GiB after it stops |
| egress from nodes | github, pypi, `registry-1.docker.io`, NVIDIA CUDA sbsa repo reachable; base image digest `sha256:3cf14c52…` resolves (the tag `nightly-af1c0149…` no longer does — the build uses the digest) |
| mgmt link | `wlP9s9` Wi-Fi, 90–95 MB/s measured (≈30 GB image ≈ 6 min/node) |

### 2.1 What the simulation proved (`/tmp/sr-final` on the head)

Layout: `spark-recipes-sim/deepseek-v41-flash-christopherowen/upstream/` = 1,099 tracked
files / 21.8 MB of the pinned tree, committed into a git repo standing in for
`spark-recipes`; the 4 patches applied; site files in place.

```text
doctor                                  -> configuration OK
doctor --live                           -> configuration OK; live cluster matches with 10 warnings, 0 ERROR
cluster start  (plan)                   -> 4 nodes, TP4, 1,048,576 ctx, KV 10.5 GiB, spark-ds41f:1120
cluster sync   (plan)                   -> detach …/spark-recipes/deepseek-v41-flash-christopherowen/upstream
                                           at <sha>, then "image: not copied: spark-ds41f:1120 is not built"
render spark-0f0b                       -> --served-model-name deepseek-v41-flash, 16 seqs, 8,192 batched,
                                           KV 11,274,289,152, cg 96, NCCL_IB_HCA==rocep1s0f0,rocep1s0f1,
                                           sockets wlP9s9, no NCCL_IB_GID_INDEX, SPARKNET_ROCE_SUBNETS present
status                                  -> 4 nodes "not running  memguard=inactive"
profile_committed(HEAD, config/cluster.json) -> True   (was False before O3's patch)
tracked_secret_problems()               -> []           (was 1 finding before O1)
repository_dirty()                      -> ''           (was non-empty before O2)
```

---

## 3. The recipe's exact contents (all written; scripts in the scratch dir)

```text
deepseek-v41-flash-christopherowen/
├── README.md                     ops only: pin, image, start/stop, gates, boot markers, switching
├── research.md                   provenance + dated changelog + watchlist (forum t384438, upstream repo)
├── .gitattributes                `* -text`  (keep vendored bytes verbatim; §3.5)
├── bin/{start,stop,guard}.sh     same contract as the other three recipes
├── site/FROM-ZERO.md             four wiped nodes -> served lane, from this recipe alone
├── site/lane.env                 DEPLOY_PATH, CONFIG_REL, SERVED_NAME, PIN, IMAGE, EXPECTED_LABELS
├── site/gate-gid-slot.sh          gate: every routed PF carries exactly ONE IPv4 RoCE v2 GID
├── site/fabric/                  copied from deepseek-v41-flash-tp4-switchless/site/fabric (42 files, 220K)
└── upstream/                     the vendored 1120 tree (1,099 files, 21.8 MB) + the 4 site patches
```

### 3.1 What is vendored from upstream (and what is not)

Measured against the pin (`git ls-tree` byte totals):

| vendored | size | why |
|---|---|---|
| `spark_ds41f/`, `scripts/`, `bin/`, `docker/`, `config/` (minus `*.local.json`), `releases/`, `requirements/`, `upstreams.lock.json`, `pyproject.toml`, `LICENSE`, root `*.md` | ~2.0 MB | the CLI, build inputs, Dockerfile, release + lock |
| `patches/` + the 5 series closures under `experiments/` (**786 patches**) | 15.0 MB | `build prepare` applies them; `build.py` refuses a missing patch |
| `manifests/sources/` (the source manifest) + `manifests/suites/2026-11-20-spark-ds41f-1120-tp4/` | 0.4 MB | `build prepare --lock` and the qualified-shape identity |
| `experiments/2026-09-29-determinism/` (sonar's mixed-traffic corpus) | 319 files / 2.7 MB | `sonar.py:670` hard-codes it for `sonar mixed`; only `lab` uses that today, so **optional** — see P1-5b |
| `docs/` | 4.6 MB | optional (images + audits); drop to keep the diff small |
| **not** vendored | — | 27 MB of `experiments/**/runs|receipts|results` (bench receipts), `host/`, `site/`, `state/`, `tests/` — **none read by build, doctor, cluster or bench** |

Net, measured by building it twice (`vendor.sh` at the pin): **1,099 files / 21.8 MB** core
without `docs/` and without the sonar corpus; **1,415 files / 29 MB** with both. The existing
SGLang DeepSeek recipe is 26.5 MB, so the recipe stays in family either way.

### 3.2 The site layer — four files patched in the vendored tree

Scripts: `.research/spark-ds41f-adoption/scratch/patches/` (`site-values.py`,
`nodes-map.py`, `scope-git-checks.py`, `scope-profile-path.py`, documented in its `README.md`).

| file | change | obstacle |
|---|---|---|
| `config/cluster.json` | home `/home/sdrew`; `host.fan_control=false`; `deployment` = this repo @ the recipe's `upstream/`; master `10.69.43.170:29520`; sockets `wlP9s9`; `glp` dropped; `NCCL_IB_GID_INDEX` dropped; `tp4-ring-4k` shape added; served name `deepseek-v41-flash`; `default_shape=tp4-ring-4k` | — |
| `config/nodes-ring4.json` (**new**) | our ring, 2-PF subset, existing addresses | O1 (name), §3.3 |
| `spark_ds41f/config.py` | `git status … -- .` and `git ls-files -z -- .` | O2 |
| `spark_ds41f/cluster.py` | `profile_committed()` resolves under the checkout's own path | O3 |
| `config/site.json` | `{"shape": "tp4-ring-4k"}` — committed with `git add -f` | O4 |

`VENDORED-AT.md` in the recipe records all four with a re-apply recipe, and states the
invariant: **`git diff d3d40d94 -- upstream/` may show only these files.** Re-run
```bash
git -C deepseek-v41-flash-christopherowen/upstream diff --stat d3d40d94
```
after any re-pin; expected: `config/cluster.json`, `spark_ds41f/config.py`,
`spark_ds41f/cluster.py` (+ the new untracked-then-added `config/nodes-ring4.json`,
`config/site.json`). The SHA-by-SHA comparison used above is the authoritative form.

### 3.3 `config/nodes-ring4.json`

One stripe per neighbour; **port 0 = next rank, port 1 = previous rank**, with the parity flip
our netplan already forces.

| rank | node | mgmt | → next (peer) | → prev (peer) | subnets (f0 / f1) |
|---|---|---|---|---|---|
| 0 | spark-0f0b | 10.69.43.170 | `rocep1s0f0` (1) | `rocep1s0f1` (3) | 10.10.1.0/24 / 10.10.4.0/24 |
| 1 | spark-6d14 | 10.69.43.171 | `rocep1s0f1` (2) | `rocep1s0f0` (0) | 10.10.2.0/24 / 10.10.1.0/24 |
| 2 | spark-6d90 | 10.69.43.172 | `rocep1s0f0` (3) | `rocep1s0f1` (1) | 10.10.3.0/24 / 10.10.2.0/24 |
| 3 | spark-6d24 | 10.69.43.173 | `rocep1s0f1` (0) | `rocep1s0f0` (2) | 10.10.4.0/24 / 10.10.3.0/24 |

`ssh_user: sdrew`. sparknet rejects four PFs on a ring
(`a neighbour ring has no spare rail; nccl_hcas must equal the routed HCAs`), so this lane
rides two of the four addressed PFs. The host keeps all four (shared netplan, contract
digest unchanged) — the lane simply advertises two.

### 3.4 `tp4-ring-4k`

`extends: tp4-ring` + stock-4 KiB host (`memory_saver_required:false`) + the 2026-10-17
receipt's sizing: 1M ctx / 16 seqs / 8,192 batched / KV 10.5 GiB / retention 8192 →
cg 96, long-prefill 8096. Carries **no** `benchmark_reference`, so `cluster start --apply`
needs `--unqualified-shape` until P2-7 promotes our own run.

### 3.5 `.gitattributes` — `* -text`

Measured: with this repo's `core.autocrlf=input`, a CRLF blob hashed through the index without
`-text` becomes `422c2b7a…` where the raw bytes are `c30dea8a…`; with `* -text` the two agree.
The build closure has no CR bytes today, so this is insurance against a future re-pin that
adds one — `build prepare` compares patch heads/trees, and a silently rewritten patch would
fail in a confusing place.

---

## 4. Phase 1 — no lane stopped

Workstation plus read-only probes on the head. Nothing restarts, stops or rebuilds a
container. Ends by writing the Phase-2 handoff.

### P1-1 — Starting state (5 min)

```bash
cd ~/code/spark-recipes && git status --short && git log --oneline -1     # clean, 9065fc0
ssh spark-0f0b.shawndo.intra 'docker ps --format "{{.Names}}"; cd ~/code/spark-recipes && git rev-parse --short HEAD'
```

Accept: `dsv41-head` + `model-name-proxy` on the head, `dsv41-worker` on 1–3; all nodes at
`2231a08`; the head's 2 untracked NVFP4 receipts are expected (they do not matter any more —
O2's patch scopes the check).

### P1-2 — Build the vendored tree (30–40 min, workstation, network only)

```bash
cd ~/code/spark-recipes
git checkout -b adopt-ds41f-inrepo main
mkdir -p deepseek-v41-flash-christopherowen
# 1. seed the tree: the closure-only checkout, built on the head where the clone is cheap.
#    Script: .research/spark-ds41f-adoption/scratch/patches/vendor.sh (copy it to the head first).
scp .research/spark-ds41f-adoption/scratch/patches/vendor.sh spark-0f0b.shawndo.intra:/tmp/ds41f-vendor.sh
ssh spark-0f0b.shawndo.intra 'bash /tmp/ds41f-vendor.sh /tmp/vendor-out yes yes'   # docs + sonar corpus
rsync -a spark-0f0b.shawndo.intra:/tmp/vendor-out/ deepseek-v41-flash-christopherowen/upstream/
```

`.research/spark-ds41f-adoption/scratch/patches/vendor.sh` (must run on a Linux node: git +
python3) does exactly this: `--filter=blob:none --no-checkout` clone at `spark-ds41f-1120`,
asserts `HEAD == d3d40d94`, computes the closure (5 seeds → 730 files) by following `include`
lines **through git objects** (never a checkout), writes a non-cone `sparse-checkout` of the
code dirs + that closure + `manifests/sources/` + `manifests/suites/2026-11-20-…-tp4`, checks
out, asserts the tree is clean, strips `.git`, and rsyncs to the output dir.
Measured: `closure: 730 files`, then `vendored 1415 files, 29M` with `yes yes`; `1099` / `22M`
with `yes no`/`no no`.

Verified afterwards with `.research/spark-ds41f-adoption/scratch/patches/verify-vendor.sh`,
which copies the output into a stand-in repo, applies the four site patches, commits, and runs
upstream's own commands. Result on the 29 MB variant:

```text
configuration OK
configuration OK; live cluster matches with 10 warnings
plan: 4 nodes, TP4, context 1,048,576, KV 10.5 GiB, image spark-ds41f:1120
NCCL_IB_HCA==rocep1s0f0,rocep1s0f1    NCCL_SOCKET_IFNAME=wlP9s9    (no NCCL_IB_GID_INDEX)
1,417 tracked files / 30 MB     — 1,417 blobs scanned, 6 containing CR bytes (the 2 PNGs + 4 CSVs)
```

Then apply the site layer and record provenance:

```bash
cd deepseek-v41-flash-christopherowen/upstream
P=<repo>/.research/spark-ds41f-adoption/scratch/patches
python3 $P/site-values.py     config/cluster.json        # deployment, sockets, master, shape, names
python3 $P/nodes-map.py       config/nodes-ring4.json    # our ring (no .local suffix — O1)
python3 $P/scope-git-checks.py                           # O2
python3 $P/scope-profile-path.py                         # O3
printf '{\n  "shape": "tp4-ring-4k"\n}\n' > config/site.json
printf '* -text\n' > ../.gitattributes
# record: pin, tag peel, the 4-patch list, the SHA-comparison receipts, re-apply recipe
$EDITOR VENDORED-AT.md
```

Accept: `git -C . status --porcelain` shows only `config/cluster.json`,
`config/nodes-ring4.json`, `config/site.json`, `spark_ds41f/config.py` and `spark_ds41f/cluster.py`
— all five intended; `python3 bin/spark doctor` prints `configuration OK`; `python3 bin/spark render
spark-0f0b | grep -c enP7s7` prints `0`; `python3 -c "import sys;sys.path.insert(0,'.');from
spark_ds41f import config;print(config.tracked_secret_problems())"` prints `[]`.

### P1-3 — Recipe control surface (no cluster contact)

```text
bin/start.sh    guard -> cd $DEPLOY_PATH -> bin/spark --cluster-config config/cluster.json \
                cluster start --apply --replace [--unqualified-shape]
bin/stop.sh     docker logs spark-ds41f per node -> cluster stop --remove --apply --parallel -> verify absence
bin/guard.sh    this lane's copy of the shared guard, with the table below
site/lane.env   DEPLOY_PATH=$HOME/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
                CONFIG_REL=config/cluster.json  SERVED_NAME=deepseek-v41-flash
                PIN=d3d40d94  IMAGE=spark-ds41f:1120  + the five expected tree labels
```

`site/fabric/` is copied from `deepseek-v41-flash-tp4-switchless/site/fabric` (42 files) and
changes exactly two keys, because this lane's container is a different name:

```sh
CONTAINER_PATTERN="spark-ds41f"
CONTAINER_NAMES="spark-ds41f"        # one name, identical on all four nodes
```

`CONTRACT_DIGEST` and the four-PF `NCCL_IB_HCA` stay as they are: that block verifies **host**
fabric state, which every recipe shares. The README says so explicitly ("the digest is a host
contract, not this lane's HCA list").

`bin/guard.sh` `GUARD_KNOWN` for this recipe:

```sh
GUARD_KNOWN=(
  "glm53_fp8_dflash_tp4|fp8-lane|"
  "glm53-nvfp4-r*|nvfp4-lane|"
  "dsv41-*|deepseek-sglang-lane|dsv41-head dsv41-worker"
  "spark-ds41f|dsv41f-vllm-lane|spark-ds41f"
)
```

and the **same new entry** appended to `bin/guard.sh` in the three existing recipes. Container
names are knowledge, not a path dependency — the sanctioned exception from the decoupling work.

### P1-4 — Root docs (same commit)

- `README.md` lane list gains `deepseek-v41-flash-christopherowen`.
- `AGENTS.md` lane table row: stock `deepseek-ai/DeepSeek-V4.1-Flash-1017` @ `1bae0e10`;
  1M ctx / 10.5 GiB KV per rank; control `./bin/start.sh` → `bin/spark … cluster start`;
  upstream vendored `spark-ds41f-1120` @ `d3d40d94`. Add these failure modes:

| symptom | cause / fix |
|---|---|
| this lane starts beside a GLM lane | upstream's interlock matches only `spark-ds41f` and `^dsv41-`; it cannot see `glm53-*`. The refusal is **this recipe's** `bin/guard.sh`; never run `bin/spark` by hand |
| `cluster sync` says "the deployed commit does not carry it" | the `profile_committed()` patch was lost in a re-vendor — see VENDORED-AT.md |
| `doctor` says "tracked secret-like path" | the node map was renamed back to `*.local.json`; it must stay `config/nodes-ring4.json` |
| `build prepare` reports a missing patch | a re-vendor dropped part of the closure; regenerate it with the closure script, do not hand-copy |
| NCCL `invalid usage` right after `SWITCHLESS_BIDIRECTIONAL` | even channel count ≥ 2 required; our 2-PF subset is one PCIe root — A/B `=1`/unset |
| image build refuses | needs ≥64 GiB MemAvailable and no `spark-ds41f`/`^dsv41-` container; stop the lane first |

- `model-name-proxy/.env` comment: this lane serves `deepseek-v41-flash` (same value as the
  SGLang DeepSeek lane; `SPOOF_FROM` already contains it → **no proxy edit**).
- `.gitignore`: nothing to add — the nested upstream `.gitignore` already covers `.work/`,
  `cache/`, `*.local.json`, `*.log`, `results/private/` (verified: build artifacts stay
  untracked). Do **not** add a repo-level `*.patch`/`benchmarks/` rule that would shadow the
  vendored tree; the root `benchmarks/` rule is path-anchored and does not affect it (verified
  with `git add --dry-run`).

### P1-5 — Optional extras (call it explicitly)

- **P1-5a `manifests/benchmarks/`**: 13 MB of upstream's public bench receipts. Not read by
  build/doctor/cluster/bench. **Recommendation: skip.**
- **P1-5b `experiments/2026-09-29-determinism/`** (2.7 MB, 319 files): only `sonar mixed` and
  `lab` read it. `bench --suite release` does **not** need it, but `bench --suite` on a suite
  using the `mixed` command would. **Recommendation: include** (2.7 MB buys a working `bench
  --suite` menu).
- **P1-5c `docs/`** (4.6 MB): optional. Include if the diff size is acceptable; it carries
  `setup.md`, `memory-profiles.md` and the upstream audits that the README cites.

### P1-6 — Static validation (no cluster contact)

```bash
find deepseek-v41-flash-christopherowen -name '*.sh' -printf '%p\0' | xargs -0 -n1 bash -n
(cd deepseek-v41-flash-christopherowen/upstream && python3 bin/spark doctor)
(cd deepseek-v41-flash-christopherowen/site/fabric && bash scripts/render-netplan.sh --check)
rsync -a deepseek-v41-flash-christopherowen/ /tmp/drill-ds41f/
(cd /tmp/drill-ds41f && ./bin/start.sh --dry-run)      # guard verdict + the exact command
(cd /tmp/drill-ds41f && ./bin/stop.sh  --dry-run)      # four log captures + the delegate
git -C deepseek-v41-flash-christopherowen/upstream diff --stat d3d40d94   # only §3.2's files
python3 -c "import json,glob;[json.load(open(p)) for p in glob.glob('deepseek-v41-flash-christopherowen/**/*.json',recursive=True)]"
```

Accept: `bash -n` clean; `configuration OK`; renderer `4/4 netplans and 4/4 fabric env files
identical`; the drill's dry runs behave; the diff-stat is exactly the recorded set.

### P1-7 — Commit, push, and stop

```bash
git add deepseek-v41-flash-christopherowen README.md AGENTS.md model-name-proxy/.env \
        glm-v53-flash-fp8-tp4-switchless/bin/guard.sh \
        glm-v53-flash-nvfp4-tp4-switchless/bin/guard.sh \
        deepseek-v41-flash-tp4-switchless/bin/guard.sh
git commit -m "adopt spark-ds41f-1120 as deepseek-v41-flash-christopherowen: vendored recipe + 4 site patches + guard table (no bring-up)"
git push -u origin adopt-ds41f-inrepo
```

Commit the vendored files with the normal `git add` (no `-f`) **except** the two site files the
nested `.gitignore` hides:

```bash
cd deepseek-v41-flash-christopherowen/upstream
git add -f config/nodes-ring4.json config/site.json
```

Report branch + commit range. **Stop.** Phase 1 changes nothing on the cluster.

---

## 5. Phase 2 — needs the lane down (hand to an off-spark model)

> **Preconditions.** Owner confirms production traffic is off the sparks **in-session** and
> grants *this* window. Phase 1 is merged to the branch the nodes check out, or the recipe is on
> each node's `~/code/spark-recipes`. Every command runs **on `spark-0f0b`** unless marked.
> One lane at a time; always stop with a lane's own `./bin/stop.sh`, start with its own
> `./bin/start.sh`. Capture logs before removing anything (`bin/stop.sh` does). Never edit files
> on the nodes — code arrives by `git pull` / `cluster sync`.

### P2-0 — Window open (5 min)

```bash
[workstation] ssh spark-0f0b.shawndo.intra 'curl -s localhost:8000/v1/models | head -c 300'
for h in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh $h.shawndo.intra 'hostname -s; free -g | sed -n 2p; df -BG / | tail -1; docker ps --format "{{.Names}}"'
done
```

### P2-1 — Bring the recipe to every node (5 min)

```bash
for h in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh $h.shawndo.intra 'cd ~/code/spark-recipes && git fetch -q origin && git checkout -q <merged-branch> && git pull -q --ff-only && git status --porcelain --untracked-files=all -- deepseek-v41-flash-christopherowen | head -3'
done
```

Accept: identical `git rev-parse HEAD` on all four; the vendored tree is clean (the 2 NVFP4
receipts on the head are irrelevant — the scoped check ignores them).

### P2-2 — Tear down the serving lane (10 min)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-tp4-switchless && ./bin/stop.sh
for h in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
  ssh $h.shawndo.intra 'free -g | sed -n 2p; docker ps -a --format "{{.Names}}"'
done
```

Accept: no `dsv41-*`, no stale `spark-ds41f`; ≥100 GiB MemAvailable per node.
`model-name-proxy` stays up.

### P2-3 — Build inputs and image (40–65 min total)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
git status --short -- .                     # must be empty
python3 bin/spark --cluster-config config/cluster.json build prepare
python3 bin/spark --cluster-config config/cluster.json build check
free -g | sed -n 2p                         # need >= 64 GiB
python3 bin/spark --cluster-config config/cluster.json build image --apply
```

`build prepare` fetches 8 pinned sources and applies 702 vLLM + 14 TileLang + 3 sparknet +
4 NCCL patches, verifying every patch head/tree. `build image` refuses next to a live DS4.1
service and below 64 GiB — both satisfied now.
Accept: `build inputs OK`; image `spark-ds41f:1120` on the head with the five
`local.spark-ds41f.*.tree` labels equal to `releases/spark-ds41f-1120/cluster.json`'s
`expected_labels` (`vllm 8fc99ca7`, `nccl 6af10aa7`, `tilelang 741806c7`,
`tile_kernels cb2fa41c`, `sparknet e06f6a06`).

### P2-4 — Distribute (10–25 min)

```bash
python3 bin/spark --cluster-config config/cluster.json build distribute --apply
```

Streams `docker save | ssh <node> docker load` and re-checks content identity per node
(~30 GB ≈ 6 min/node at the measured 90–95 MB/s).
Accept: `every node holds spark-ds41f:1120`.

Do **not** run `cluster sync` here: the nodes' checkouts are already at the commit (P2-1), and
`sync` would detach them — harmless, but it also re-copies the site files, which is not needed.
If you do run it, expect `all nodes now use deployment commit <sha>`; the `profile_committed()`
patch is what makes that line succeed instead of erroring.

### P2-5 — First boot

```bash
python3 bin/spark --cluster-config config/cluster.json cluster start          # plan: check shape + order
python3 bin/spark --cluster-config config/cluster.json cluster start --apply --replace --unqualified-shape
```

Defragments memory, arms a startup memguard (5 GiB / 0.25 s), launches **rank 3 → 2 → 1 → 0**,
waits for `http://127.0.0.1:8000/v1/models` (timeout 3600 s), then swaps to the steady memguard
(3 GiB / 2 s). The 4 KiB receipt's ready time was ~216 s warm; expect 4–10 min cold.
Accept: `cluster ready; memory guards are active on all nodes`; `/v1/models` 200 advertising
`deepseek-v41-flash` with `max_model_len 1048576`.

### P2-6 — Gates (all before any measurement)

| gate | how | pass |
|---|---|---|
| G1 identity | `curl -s localhost:8000/v1/models` | one name `deepseek-v41-flash`, ctx 1,048,576 |
| G2 round-trip | `POST /v1/chat/completions` — one short prompt, `max_tokens:16`, `temperature:0` | HTTP 200, coherent, `finish_reason` present |
| G3 tool call | same, one function tool, `tool_choice:"required"`, `chat_template_kwargs:{"thinking":true}` | one `tool_calls` entry, no 500 |
| G4 corruption | emoji + CJK prompt, 256 tokens | 0 × U+FFFD, characters intact |
| G5 NCCL | `docker logs spark-ds41f` on every node | 0 `NCCL WARN`; capture the ring/channel lines verbatim (4 channels, the `SWITCHLESS_BIDIRECTIONAL` acceptance or its explicit refusal); only `rocep1s0f0/f1` used |
| G6 memory | boot log + `free -g` during a 99xK prefill | record the `GPU KV cache size` / `Maximum concurrency` lines verbatim; MemAvailable never below guard + 1 GiB; `0.0` swap growth |
| G7 spec decode | boot log | `SpecDecoding` acceptance > 1 |
| G8 1M prefill | one ~993K-token request | completes; record MemAvailable low-water; no OOM, no retraction storm |
| G9 lane isolation | `cd ~/code/spark-recipes/glm-v53-flash-nvfp4-tp4-switchless && ./bin/start.sh` | **refuses**, exit 1, names `spark-ds41f`; nothing launched |
| G10 upstream interlock | `cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream && python3 bin/spark --cluster-config config/cluster.json cluster start --apply` | refuses "container spark-ds41f already exists; use --replace" |

Failure = stop, capture `docker logs` **before** removing anything, do not tune around it.

**D7 A/B (30 min):** with the lane stopped, set
`shapes.tp4-ring-4k.environment.NCCL_SWITCHLESS_BIDIRECTIONAL` to `1`, then delete the key;
per variant `cluster start --apply --replace` (warm JIT lives in `{checkout}/cache`) and record
c1/c4 decode. Keep the winner; `=2` is the shipped default.

### P2-7 — Bench and qualify (60–90 min, ≥30 min warm-up)

```bash
python3 bin/spark --cluster-config config/cluster.json bench --suite single-stream --label 2026-11-23-site-shawndo-tp4-4k
python3 bin/spark --cluster-config config/cluster.json bench          # default matrix, ~6 min
```

`bench` records the missing fan floor (`host.fan_control=false`) instead of refusing.
`bench --suite release` is **refused on a production profile** by design: its `engine` step
needs `VLLM_SERVER_DEV_MODE=1`, which production does not expose. Use `single-stream`,
`sampled` or `c32` for the promotion run, or run `release` on a dev arm with dev-mode on.

To drop `--unqualified-shape`: copy the run to
`manifests/suites/<date>-site-shawndo-tp4-4k/`, set
`shapes["tp4-ring-4k"].benchmark_reference` to that path, `doctor` (clean), commit, push,
`git pull` on the nodes, then `cluster start` without the flag. The identity it compares is
nodes/transport/kernel_backend = `4` / `oneshot-ring4` / `tilelang`, which our host matches —
a mismatch means the recording is wrong, not the comparison.

### P2-8 — Record and hand back

1. `research.md`: provenance (pin, tag peel, lock, labels, the 1,098-identical-blob receipt),
   this handoff, the D7 A/B, the gate receipts, the bench table, and a watchlist row for
   upstream `main` (57 commits past the pin; never deploy it).
2. `AGENTS.md` row: measured context/KV and the control surface.
3. Report branch + commit range; no PRs.

### Rollback (any point after P2-1)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
python3 bin/spark --cluster-config config/cluster.json cluster stop --remove --apply --parallel
docker logs spark-ds41f > /tmp/ds41f-fail-$(date +%s).log 2>&1 || true    # if the stop did not run
cd ~/code/spark-recipes/deepseek-v41-flash-tp4-switchless && ./bin/start.sh
```

Hosts change only in container state and `{checkout}/cache`. The shared netplan, the four-PF
NCCL lib and the other three recipes are untouched throughout.

---

## 6. Facts a Phase-2 executor wants up front

| | |
|---|---|
| recipe dir | `~/code/spark-recipes/deepseek-v41-flash-christopherowen/` |
| deployment | `…/deepseek-v41-flash-christopherowen/upstream` — `deployment.path`, and the checkout `cluster sync` detaches |
| container | **one name on every node: `spark-ds41f`** (not per-rank) |
| memguard | `spark-ds41f-memguard.service` per node, armed by `cluster start`, stopped by `cluster stop` |
| profile label | `spark.cluster-config=<config path>`; `cluster start` refuses to replace an engine from another profile |
| JIT caches | `upstream/cache/spark-ds41f/jit/{nv-compute,tilelang,triton,vllm}` — ignored by the nested `.gitignore`, survives removal; `cluster cache status|clear` |
| weights | `~/.cache/huggingface/hub` mounted read-only at `/hub`; no materialization step in this lane |
| proxy | untouched: `BACKEND_MODEL=deepseek-v41-flash`, `SPOOF_FROM` already contains it |
| upstream docs | `deepseek-v41-flash-christopherowen/upstream/docs/setup.md`, `memory-profiles.md`, `switchless-topology.md` |

### 6.1 The 10 live-doctor warnings (all `Warn`, none blocking)

`install 64kb page kernel`, `install memory-saver`, `configure nvme sleep settings`,
`disable nvme interrupt coalescing`, `management port off wireless`,
`disable idle desktop services and boot splash`, `enable nvidia-drm modeset`,
`put installed OS first in UEFI boot order` (6d90, 6d24), `defragment model weight shards`,
`build and distribute runtime image`.

- **Do not run `sudo nmcli radio wifi off`** — this site's management network *is* `wlP9s9`.
- 64 KiB / memory-saver / modeset / UEFI: out of scope (a host baseline all four lanes share).
- NVMe APST + coalescing: upstream's Engram tuning; forum t384438 #136 measures 54–56 µs vs
  199–242 µs p50 on our drive family with no measurable serving difference. Deferred, host-wide.
- The last two clear themselves in P2-3 / P2-4.

---

## 7. Risks and mitigations

| # | risk | evidence | mitigation |
|---|---|---|---|
| R1 | upstream's interlock cannot see the GLM lanes | `build.py:1524-1532`; live `--filter name=^glm53` → empty | this recipe's `bin/guard.sh`; G9 proves it |
| R2 | the GID slot moves after a link flap | upstream's `gid_setting_problems`; the FP8 lane hit this class | pin removed (discovery by address) + `site/gate-gid-slot.sh` before every start |
| R3 | `=2` assumes two PCIe roots; ours is one | `0000:01:00.0/1` vs `0002:01:00.0/1`; the patch validates channels, not roots | G5 records the lines; P2-6 A/B |
| R4 | sizing qualified on 64 KiB pages | `docs/memory-profiles.md`; the 4 KiB receipt | D5's exact receipt numbers; G6/G8 gate MemAvailable before any bench |
| R5 | the 4 patches could be lost in a future re-vendor | simulation: each one is load-bearing (`secrets`, `dirty`, `sync`) | `VENDORED-AT.md` re-apply recipe; P1-6's diff-stat; the AGENTS.md failure rows |
| R6 | a re-pin silently rewrites patch bytes | measured: `core.autocrlf=input` rewrites CRLF blobs unless `-text` | recipe `.gitattributes` `* -text`; `build prepare` verifies patch heads/trees |
| R7 | repo drift from other recipes | observed: 2 untracked receipts on the head | O2's scoping patch makes them irrelevant; tracked edits still block `checkout` (correct) |
| R8 | `main` drifts daily (57 commits) | `compare/1120...main` | pin `d3d40d94` in VENDORED-AT.md; re-pin is a deliberate, re-verified act |
| R9 | two lanes serve `deepseek-v41-flash` | design (D8) | one lane at a time; no proxy edit; verify with a chat round-trip, not `/models` |
| R10 | `bench --suite release` is refused in production | `bench.py:729` | use `single-stream`/`sampled`/`c32`, or a dev arm with `VLLM_SERVER_DEV_MODE=1` |

---

## 8. Out of scope

64 KiB kernel / memory-saver / modeset migration; the GLP steered second name; switched
topologies; TP1/TP2 shapes; upstream `main`; `manifests/benchmarks/` (13 MB); any change to the
shared netplan, the four-PF NCCL lib, or the other three recipes beyond their guard tables and
docs. A fork of upstream remains a valid fallback if these four patches ever grow into real
divergence — the vendored tree can be extracted back out with the same closure script.