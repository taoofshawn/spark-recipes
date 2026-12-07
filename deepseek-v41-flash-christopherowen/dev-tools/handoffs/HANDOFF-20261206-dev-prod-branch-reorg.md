# HANDOFF — dev/prod branch split + archive all lanes but `deepseek-v41-flash-christopherowen`

Date written: 2026-12-06. **P0–P5 executed 2026-12-06** (receipts in §10). What remains is P5.3
(the four-node rollout), blocked on the owner merging the `prod-0` → `main` PR — `main` is gated
by a repository rule that rejects direct pushes (`GH013`). Read this whole file before touching
a branch.

---

## 0. Owner decisions already made — do not relitigate

| # | decision | consequence |
|---|---|---|
| D1 | **History is additive.** `main` keeps its existing commits; the first "prod" commit *deletes* non-prod files rather than rewriting history. | No force-push, no branch-protection override, no node re-clone. Never `--force` to main. |
| D2 | **Filter whitelist = the proposal in §3.** | Prod = recipe + upstream + ops docs + `model-name-proxy/`. Everything else dev-only. |
| D3 | **Keep `model-name-proxy`.** All client configuration stays as-is until clients can be reconfigured in one coordinated change. | Proxy stays on `main` (prod) and in its current runtime state. Do **not** revert the served name to upstream's `deepseek-v4.1-flash` in this reorg. |

Additional standing owner preferences that constrain the work:

- **The christopherowen lane is the one that stays.** The other three are archived.
- **The thermal/scheduling host work is to be retained** (`cpu-clocks.service`,
  `nvidia-gpu-clocks.service`, the GRUB `zz-tp4-perf.cfg` drop-in). It currently lives **only on the
  nodes** — see §7, this is the highest-value item in the whole plan.
- **Do not perform the 1126 boot in this session.** The reorg is files and branches; bringing 1126
  up is `bring-up-spark-recipe` work and is a separate, later step (§9 P6).

---

## 1. Current state (verified 2026-12-06, not remembered)

| fact | value |
|---|---|
| `origin/main` | `8ddf90a` — "Site branch pin main (#105)" |
| `origin/dsv41f-1126-update` | `942e6e3` — 4 commits, the pending 1126 re-vendor + divergence audit |
| `origin/docs-open-items` | `bf018d1` — pre-existing, unrelated; leave alone |
| Lane serving right now | `spark-ds41f`, image `spark-ds41f:1120`, container up 3 days |
| Proxy serving right now | `model-name-proxy` up 11 days, `:4000` → `spark-llm` → `:8000`, `BACKEND_MODEL=deepseek-v41-flash` |
| Node checkout | all four nodes on `main` @ `8ddf90a`, clean except two untracked NVFP4 bench JSONs (pre-existing, see §8) |
| Repo `.git` | 43 MB |
| Active lanes (tracked files) | christopherowen 1,551 · SGLang 1,546 · FP8 719 · NVFP4 370 · proxy 7 |

`deployment.branch` in the recipe's `upstream/config/cluster.json` is **`main`**, and
`site/lane.env` `DEPLOY_BRANCH="main"`. `bin/start.sh` refuses to start from any other branch.
**This is why `main` must stay the deploy branch** and why prod is a filtered export rather than a
merge target: `cluster sync` requires the deployed commit to be published on `origin/main`.

---

## 2. Target topology

```
topic branches ──> dev ──(promote: whitelist export, new commit)──> main
                    │                                                │
                    └── everything: recipe, upstream, research,      └── what the 4 nodes
                        receipts, handoffs, archived lanes, skills       pull and serve
```

- **`dev`** is the working branch and the only place research/handoffs/receipts land. It also keeps
  the archived lanes' trees (see §5) so their history and provenance stay reachable.
- **`main`** is prod: the recipe, its vendored `upstream/`, its ops docs, the proxy. It is produced
  only by a promotion.
- **A promotion is a normal commit on `main`** whose parent is the previous `main` and whose tree is
  `dev`'s tree filtered through the whitelist. Not a merge, and never a force-push. Consequence,
  accepted: `main`'s history is a linear sequence of artefact snapshots with foreign parents, and
  `git log main` will not show the dev commits. `git log` on `dev` is the history; each prod commit
  message must name the dev commit it was cut from.
- **Nothing in the recipe changes for this.** `DEPLOY_BRANCH`/`deployment.branch` stay `main`; the
  nodes' checkouts and `cluster sync` are untouched.

Alternative considered and rejected: point the nodes at `dev` and make `main` a docs-only branch.
It would require `deployment.branch: dev`, editing `site/lane.env`, and a node-side branch switch —
i.e. it changes the served artefact to reorganize files, which is the wrong trade.

---

## 3. The whitelist (prod content)

Ship to `main`:

| path | why |
|---|---|
| `deepseek-v41-flash-christopherowen/upstream/**` | the vendored tree; `build prepare` needs every patch byte |
| `deepseek-v41-flash-christopherowen/bin/**` | start/stop/guard |
| `deepseek-v41-flash-christopherowen/site/fabric/**` | fabric facts, netplan, preflight, host scripts |
| `deepseek-v41-flash-christopherowen/site/{lane.env,gate-gid-slot.sh,FROM-ZERO.md}` | lane constants, the GID gate, the rebuild runbook |
| `deepseek-v41-flash-christopherowen/{README.md,.gitattributes}` | ops doc; `* -text` is load-bearing for patch bytes |
| `model-name-proxy/**` | D3 — client configuration stays |
| `README.md` | repo-level entry point (must be rewritten, see §6) |
| `AGENTS.md` | agent/ops context (must be rewritten, see §6) |

Dev-only (do **not** ship):

- `deepseek-v41-flash-christopherowen/research.md` — provenance, dated changelog, decisions,
  gate receipts, watchlist
- `deepseek-v41-flash-christopherowen/site/bench/**` — 14 tracked receipt files, 3.5 MB
- `.agents/skills/**` — 7 tracked files; tooling, not serving
- `.research/**` — untracked today (gitignored); keep it that way
- `.archived/**` — 330 tracked files
- the three archived lane directories

**Known documentation breakage this creates** (fix in §6, same promotion):
the recipe `README.md` cites `research.md` at lines 32, 126, 132, 140, 224 and 243 — including the
`Docs in this recipe` table row. On prod those become dead links. Replace with a single line:
"Provenance, dated changelogs, gate receipts and decision records live on the `dev` branch."
`site/FROM-ZERO.md:159` says baselines "live in `research.md`" — same treatment.

Everything else in the prod tree is self-contained: `bin/*` and `site/*` contain **zero** references
to sibling lane directories (verified). The only cross-lane reference is a provenance line in
`site/fabric/REUSE.md:11` naming `deepseek-v41-flash-tp4-switchless/site/fabric/` as the origin of
vendored host scripts. That is history, not a dependency — decide consciously: keep the sentence
(it stays true) and note the lane is on `dev`.

---

## 4. Order of operations

Phases P0–P5 are **one session**. P6 and P7 are separate sessions and must not be bundled.

### P0 — preflight (5 min, no writes)
1. `git fetch --all --prune`; confirm `origin/main` is still `8ddf90a` and
   `origin/dsv41f-1126-update` is `942e6e3`. If either moved, stop and re-read.
2. Confirm the lane is serving 1120 and the proxy is healthy (it is; re-check anyway — a boot or a
   proxy change during the reorg makes §9 P5's "no serving change" claim false).
3. Record `git rev-parse` of every branch in this file's §10 receipt block.

### P1 — create the branches (owner may need to do the protection change)
1. `git branch dev origin/main` → `git push -u origin dev`.
2. In GitHub settings: **protect `dev`** (no direct pushes by agents, same rule as `main`), and
   keep `main` protected. Agents push topic branches only.
3. From here on, **no new commits to `main`**. Everything lands on `dev` via topic branches.

### P2 — land the pending work
1. Merge `dsv41f-1126-update` → `dev` **preserving the 4 commits** (`--no-ff` merge commit, or
   fast-forward since it is a linear descendant). Do not squash: `13599d8` and `8139004` carry
   reasoning that the audit references.
2. Verify on `dev`: `git diff origin/dsv41f-1126-update dev` is empty.

### P3 — build the promotion mechanism (on `dev`)
1. Write `scripts/promote-to-prod.sh` (repo root, dev-only path — but see the note below) that:
   - refuses unless the worktree is clean and `dev` equals `origin/dev`;
   - refuses to run if `main` moved since the last promotion (compare recorded SHA);
   - exports the whitelist from `dev` using **git plumbing only** —
     `git read-tree`/`git checkout-index`, or `git archive dev <paths>` extracted into a temp index —
     **never** a filesystem copy. Byte fidelity matters: `upstream/.gitattributes` is `* -text`
     because a CRLF rewrite silently breaks `git am` patch application (see the recipe's
     `VENDORED-AT.md` §"Byte identity and line endings");
   - builds the tree on top of the current `main` parent, commits with a message naming the dev
     SHA, and prints the resulting `git diff --stat main..<new>`;
   - **does not push.** Pushing main is an owner action.
2. Add a **dry-run mode** and run it: inspect the resulting tree (file list + sizes) against §3
   before anything is pushed. Expect roughly 1,57x files from the recipe + 7 proxy files + 2 root docs.
3. Place the script where prod can also use it or where it is obviously dev tooling. Recommended:
   `dev-tools/promote-to-prod.sh` on `dev` only (not whitelisted), so prod carries no reorg
   machinery. Do not put it under `.agents/` (that is skills).

### P4 — the reorg itself (on `dev`)
1. Move the three lanes to `.archived/` with `git mv` (R = rename, history follows):
   `glm-v53-flash-nvfp4-tp4-switchless`, `glm-v53-flash-fp8-tp4-switchless`,
   `deepseek-v41-flash-tp4-switchless`. Consider `.archived/2026-12-archive/` to date the move.
2. Rewrite the repo-level `README.md`: one active lane, the proxy, and a short "archived" pointer.
3. Rewrite `AGENTS.md`: it is 237 lines of four-lane context — the lane table, the delete-any-recipe
   rule, the lane-switching section and most of the failure-mode table become dev-only history.
   Keep: topology, the fabric facts, the four-PF invariants, the teardown rule, and the
   christopherowen invariants.
4. `.gitignore`: the 10 FP8-lane entries become dead (harmless, but delete them; they are dev-only
   paths that no longer exist). Keep `*/logs/` and `.research/`.
5. `deepseek-v41-flash-christopherowen/bin/guard.sh`: the `GUARD_KNOWN` table has four lanes'
   patterns. **Do not delete it** — it still detects a stale container from an archived lane, which
   is exactly what it is for. Add a comment that the other three are archived. (If the owner prefers
   the "one lane" simplification from the divergence-audit README, that is a separate edit with its
   own verification; not in this reorg.)
6. `.agents/skills/`: `update-recipe`, `adopt-recipe`, `bench-recipe-update`,
   `bring-up-spark-recipe` all assume multiple lanes. They are dev-only (not whitelisted), so the
   reorg only needs to stop them lying: add a header line to each saying the repo now runs one lane
   and the multi-lane tables are historical. Do not attempt to rewrite them here.
7. `model-name-proxy`: **no change** (D3). Its `.env` comments list all four lanes' served names —
   that is accurate documentation of `SPOOF_FROM`, leave it.
8. Verify nothing in the kept lane references an archived path:
   ```
   git grep -n 'glm-v53\|deepseek-v41-flash-tp4-switchless' -- \
     deepseek-v41-flash-christopherowen/bin deepseek-v41-flash-christopherowen/site \
     deepseek-v41-flash-christopherowen/upstream
   ```
   Expect only the `site/fabric/REUSE.md` provenance line (§3).

### P5 — first promotion: today's serving content, minus non-prod files
This is the important one: **promote a tree that changes no serving behaviour**, so the branch model
is proven before 1126 ever boots.
1. Dry-run the promotion on `dev` at this point. The recipe on `dev` is **not yet 1126** if you cut
   the promotion before P2's merge — it *is* 1126 after P2, so **do this promotion against a
   worktree of `main`+filtered recipe at `8ddf90a`'s recipe content**, not `dev`'s.
   Concretely: cut the first prod commit from `main` by filtering the **pre-1126** recipe. The
   cleanest way: `git worktree add /tmp/prod0 origin/main`, apply the filter there, commit. The
   result must satisfy: `git diff <new prod commit> origin/main -- deepseek-v41-flash-christopherowen`
   shows **only** the deletion of `research.md` and `site/bench/**` (plus the README/FROM-ZERO doc
   edits from §3).
2. Push to `main` (owner).
3. On all four nodes: `git pull` on `main`, then `python3 bin/spark doctor` from the recipe's
   `upstream/`. Expect `configuration OK`. **Do not boot.** The lane keeps serving the running
   1120 container; `cluster sync` is not needed because no serving value changed.
4. Record the promotion receipt (§10).

### P6 — later session: promote 1126 and bring it up
1. Promote `dev` → `main` again (this time the recipe content is 1126).
2. Then `bring-up-spark-recipe`: `build prepare --lock` on a node (it must print
   `fbcea6997275` / `402482c637fd`; anything else means stop), build, distribute, `./bin/start.sh`,
   gates G1–G9. The lane goes down for this.
3. This is where a mismatch between prod and dev would hurt most — which is why P5 exists.

### P7 — later session: adopt the thermal/scheduling host work into the repo
See §7. Needs a reboot window; not part of the reorg.

---

## 5. Archiving: what "archive" means here

Precedent in this repo: `.archived/` holds the 2-node-era recipes, **tracked**, 330 files, with
their research intact. Follow it:

- `git mv <lane> .archived/2026-12-archive/<lane>` on `dev`. History follows the rename
  (`git log --follow` works).
- Prod never carries them (they are outside the whitelist), so `main` gets *smaller* — which is the
  point: today `main` carries 4,182 tracked files across lanes + 330 archived; prod will carry the
  one lane + proxy.
- **Deleting them later is a separate decision.** Keeping them on `dev` costs nothing at runtime and
  preserves the research the divergence audit cites.
- The repo-root `README.md`/`AGENTS.md` deletion rule ("any recipe directory may be deleted at any
  time") becomes vacuous with one lane; keep the wording on `dev`, drop it from prod.

---

## 6. Byte-fidelity and other traps

1. **Never use a filesystem copy for the promotion.** `upstream/` ships `.gitattributes` `* -text`
   and the build consumes 761 patch files with `git am`. A CRLF rewrite produces hashes that do not
   match the lock; `build prepare` then refuses with a "patch-set fingerprint differs" error that
   looks like a vendor fault. Use `git read-tree`/`checkout-index`/`archive`.
2. **Mode bits.** `bin/spark` and 30 scripts must stay `100755`. After any promotion, run
   `git ls-files -s -- deepseek-v41-flash-christopherowen/upstream/{bin,scripts,host} | grep -v 100644`
   and expect 31 lines. This exact trap bit the first vendor pass (see `VENDORED-AT.md`).
3. **Do not promote `dev`'s `.agents/` or `.research/`.** `.research/` is gitignored and untracked —
   confirm with `git status --porcelain --ignored` before and after.
4. **`site/bench/` is 3.5 MB of receipts.** It is dev-only; the recipe's bench tooling does not read
   it (the `bench` command writes there, and prod has no bench workflow). Verify by running
   `bin/spark bench --help` on a prod worktree — it must not require the directory to exist.
5. **Do not touch `docs-open-items`.** It is an unrelated pre-existing branch.

---

## 7. The thermal/scheduling work (highest-value item in this plan)

Three host-level changes exist **only on the four nodes**, installed by a separate `ansible-sparks`
session. None is in this repo, and none is verified after a reboot.

| item | current state (verified 2026-12-06) | evidence | action |
|---|---|---|---|
| `cpu-clocks.service` | `enabled` + `active` since 2026-11-27; P-cores `cpu5-9,15-19`, `auto_select=0`, governor `performance`, ceiling 3000 MHz (stock 3900); `ExecStop` restores 3900 | **Measured, strong:** at TP2, TEB 91/88 vs 91/90 (parity), energy 38.5/53.2 vs 41.9/60.6 Wh, peak temp 67.5/65.1 & 71.9/63.7 °C vs 84.2/78.5 & 89.7/78.0 °C | **Adopt into the repo.** Copy the unit verbatim to `deepseek-v41-flash-christopherowen/site/fabric/scripts/node/host/`, add an install/verify script following the existing `hold-existing.sh` / `tp4-iommu.sh` conventions, and have `site/fabric/preflight.sh` assert the cap is active. |
| `nvidia-gpu-clocks.service` | `enabled` + `active`; `nvidia-smi -pm 1`, `-lgc 250,2000` (stock max 3003 MHz) | **Unmeasured.** No A/B of 2000 vs stock anywhere in `.research/` | Adopt the unit as-is (same treatment), but label it unproven in `research.md` and schedule an A/B. It may be giving away GPU boost headroom. |
| GRUB `zz-tp4-perf.cfg` (`iommu.passthrough=1`) | installed, wins lexical ordering, CX7 PFs report `identity` | **Applied but benefit unmeasured** | Not this lane's file (it ships in the NVFP4 recipe's `site/fabric/` too). Archiving that lane means this recipe must carry its own copy — decide explicitly, and keep `tp4-iommu.sh --status` in preflight. |

**Boot survival is unproven for all three.** Uptime is 4 weeks 1 day; the units were applied live.
A reimage loses them silently. This is the single most likely way this cluster loses its thermal
profile, and the reason to adopt them into the repo before anything else in this plan.

Sequence note: the unit *sources* can be added to the repo in P4 with no runtime effect. The
`--apply`/reboot verification is P7.

---

## 8. Pre-existing dirt (do not "fix" as part of this)

- `spark-0f0b` has two untracked NVFP4 bench JSONs:
  `glm-v53-flash-nvfp4-tp4-switchless/upstream/bench/bringup-20261015-{accept,conc}.json`.
  Archiving that lane on `dev` does not remove them from the node's working tree. Decide later;
  record them so a `git pull` failure is not a surprise.
- `origin/docs-open-items` at `bf018d1` — untouched.
- The worktree on the workstation currently carries only the pushed topic branch; `git status` was
  clean at handoff time.

---

## 9. Verification checklist (run in this order, record results in §10)

**After P2:** `git diff origin/dsv41f-1126-update dev` empty.

**After P3 (dry run):**
- [ ] promoted file list matches §3 exactly, nothing extra, nothing missing
- [ ] `git ls-files -s` mode check: 31 `100755` files under the recipe's `upstream/{bin,scripts,host}`
- [ ] no `.research/`, `.agents/`, `.archived/`, or `research.md` in the promoted tree
- [ ] `git diff --stat` against the previous `main` touches only the expected paths

**After P5 (prod at pre-1126 content):**
- [ ] `git diff <prod> origin/main -- deepseek-v41-flash-christopherowen` = `research.md` +
      `site/bench/**` deletions + the §3 doc edits, nothing else
- [ ] on a prod worktree: `python3 bin/spark doctor` → `configuration OK`
- [ ] on a prod worktree: `git ls-files -s -- .../upstream/bin .../upstream/scripts | grep -c 100755`
      → 31
- [ ] all four nodes: `git pull` on `main` + `doctor` OK; `docker ps` still shows `spark-ds41f` up
- [ ] proxy still healthy, `/v1/models` on `:4000` still returns `spark-llm`

**Never in this session:** `./bin/start.sh`, `build image`, `cluster sync --apply`.

---

## 10. Receipt block (fill in as you go)

```
P0  main=8ddf90a dev-created=8ddf90a topic=942e6e3 lane=spark-ds41f:1120(Up 7d) proxy=healthy:4000->spark-llm BACKEND_MODEL=deepseek-v41-flash
P1  dev=8ddf90a created locally; PUSHED 1351a4d -> origin/dev (2026-12-06 18:5x)  protection=pending(owner, GitHub)
P2  dev-after-merge=942e6e3  diff-vs-topic=EMPTY
P3  script=dev-tools/promote-to-prod.sh dry-run-tree=1546 files/26,957,650 B mode100755=31/31 OK (top-level=.gitignore AGENTS.md README.md recipe model-name-proxy; forbidden=none)
P4  archive-commit=be1bbd6  docs-commit=2c88bb1  agents-md-lines=180  readme-lines=59
P4+ dev-tip=1351a4d (whitelist: root .gitignore added, owner decision)
P5  prod-commit=17280c4 (rebase-merge of dc0803e; tree 4bd4240) parent=8ddf90a from-dev=2c88bb1(docs)/1351a4d(whitelist)
    doctor=OK  nodes-pulled=4/4  lane=spark-ds41f:1120 (up 7d, no restart)  proxy=healthy  chat-roundtrip=200 deepseek-v41-flash
```

### P5.3 rollout (2026-12-06 ~19:30, complete)

`origin/main` = `17280c4`, parent `8ddf90a`, trailers intact, tree
`4bd4240370226741a91f4c659331c792fd9c38af` — identical to the reviewed `prod-0`
(`git diff prod-0 origin/main` empty). 1490 files, 11 mode-100755 in
`upstream/{bin,scripts,host}`, zero forbidden paths, recipe payload byte-identical to
`8ddf90a`, `DEPLOY_BRANCH`/`deployment.branch` still `main`. The PR was rebase-merged (new SHA,
same tree/message); `origin/prod-0` was deleted after the merge.

All four nodes: `git pull --ff-only` advanced `main` `8ddf90a` → `17280c4` (1 commit, 3004 files
changed, +170/−1,317,654), zero tracked modifications, `research.md` absent from the index, and
`python3 bin/spark doctor` → **`configuration OK`** on every node.

| node | HEAD | doctor | untracked leftovers |
|---|---|---|---|
| spark-0f0b | 17280c4 | OK | `glm-v53-flash-fp8-tp4-switchless/`, `glm-v53-flash-nvfp4-tp4-switchless/` |
| spark-6d14 | 17280c4 | OK | `glm-v53-flash-fp8-tp4-switchless/` |
| spark-6d90 | 17280c4 | OK | `glm-v53-flash-fp8-tp4-switchless/` |
| spark-6d24 | 17280c4 | OK | `glm-v53-flash-fp8-tp4-switchless/` |

The leftovers are untracked files that lived under the retired lanes (deploy mirrors such as the
FP8 `upstream/cluster.env` and `upstream/scripts/node/etc/<node>/`, plus the two NVFP4 bench
JSONs on the head). They were never tracked and **were not deleted**; cleaning them is a separate
owner decision.

Serving verified after the rollout: `spark-ds41f` still `spark-ds41f:1120`, `Up 7 days`;
`model-name-proxy` running since 2026-11-21 (no restart); `:4000/v1/models` → `spark-llm`; one
chat completion through the proxy returned 200 with `model=deepseek-v41-flash`. **Nothing was
restarted; no image, container or cluster state changed.**

Open: `dev` protection is **not** enabled yet (the direct push of `dev` succeeded). P6/P7 remain
separate sessions.

### Follow-up (2026-12-06, after P5.3): the content contract in AGENTS.md

`dev` `a8c59d1` rewrote AGENTS.md's branch section into an explicit, durable contract:

- the **complete prod whitelist** as a table (what may live on `main`, and why), and the
  dev-only list (research, `site/bench`, `.agents`, `.archived`, `.research`, `dev-tools`);
- the rule for new content: a runtime path is authored on `dev` and, if it is a new path, the
  whitelist in `dev-tools/promote-to-prod.sh` **and** the table are amended in the same commit;
- the real promotion mechanics: dry-run, review, topic branch, **PR required** (`GH013`),
  **rebase-merge** to keep the `Promotion-*` trailers, never force-push;
- the duplicated vendor pin is replaced by a `site/lane.env` pointer, so AGENTS.md is now
  **identical on both branches** and cannot drift on a re-vendor. `README.md` points at it.

Because `main` only advances by PR, the prod copy rides on `origin/prod-docs` = `4ccc78d`
(parent `17280c4`, docs-only: only AGENTS.md + README.md change, tree still 1490 files, both
files identical to `dev`'s — built with a temporary index, no filesystem copy). Merge the same
way (**Rebase and merge**) and delete the branch afterwards; then reconcile locally with
`git branch -f main origin/main`.

The docs commit carries `Promotion-Base: 17280c4`, so `promote-to-prod.sh` will still accept
`main` as "moved only by a promotion" at P6.

### Follow-up 2 (2026-12-06): `docs-open-items` reviewed and merged into `dev`

`origin/docs-open-items` (`bf018d1`, one commit on `8ddf90a`) adds a 36-line "Open items — the
live list (updated 2026-11-30)" to `deepseek-v41-flash-christopherowen/research.md`: host items
owned by `ansible-sparks` (the `cpu-clocks` boot-survival gap, no source of truth, the GPU lock
`250,2100 → 250,2000` change, the deliberately-skipped 64 KiB/memory-saver, the 8 standing
doctor WARNs), engine-side items not started (the NCCL proxy thread at ~99 % of a core, energy
per token, the S1-b gap, `3a+3b` non-additivity, E-core pinning, `shm_broadcast`, the qualified
shape) and two watch items.

**Verdict: keep, and it can only go to `dev`** (research.md is not whitelisted; prod never
carries it). It is the durable list, and several items exist nowhere else on `dev` — in
particular the NCCL proxy thread, energy per token, `3a+3b` additivity and `shm_broadcast`.
Merged as `7d28851` (merge commit, branch preserved). The only conflict was research.md, since
the 1126 re-vendor restructured that file; resolution was placement only — the section now sits
after the 2026-12-02 divergence audit and before the entry template, content verbatim (verified
`git diff HEAD^1 HEAD` = +36 lines in research.md, nothing else).

Proof that dev-only content does not leak into prod: the promotion dry-run tree before and
after the merge is identical (`483895b`), and the promoted file count stays 1546.

`origin/docs-open-items` is now contained in `dev`; deleting the remote branch is the owner's
call (left in place).

### Owner decisions recorded 2026-12-06

- **`dev` stays unprotected.** The topic-branch rule in AGENTS.md is therefore convention, not
  enforcement. AGENTS.md does not claim otherwise; if an explicit "(dev is intentionally
  unprotected)" line is wanted, it should ride with the next AGENTS.md edit so the two copies
  stay identical.
- `main` is protected by a repository ruleset that requires a PR; rebase-merge is the only
  merge method that preserves the `Promotion-*` trailers.

### Ready for 1126 work (verified 2026-12-06 19:5x)

- `dev` = `origin/dev` = `7d28851`, worktree clean.
- Promotion preconditions pass: `main` tip `898354c` carries `Promotion-Base:`, dry run builds
  1546 files / 31 × 100755 / no forbidden paths, parent = current `main`.
- `doctor` on `dev`'s 1126 tree (fresh clone, no `--live`): **`configuration OK`**.
- The P6 promotion itself would change 133 files (+33,249/−13,818) against `main` — exactly the
  1126 re-vendor. The remaining P6 gate is node-side: `build prepare --lock` must print
  `fbcea6997275` / `402482c637fd`, then build/distribute/boot (lane down) and G1–G9.

**Push status (2026-12-06 ~18:5x):** `origin/dev` = `1351a4d` (published); `origin/prod-0` =
`dc0803e` (published as the PR topic branch, one commit ahead of `main`, merge-base `8ddf90a`).
`origin/main` is **still `8ddf90a`**: a direct fast-forward push was rejected by the repository
ruleset with `GH013: Changes must be made through a pull request`. This answers §11 Q4 — an
owner-run push of a promotion commit is **not** accepted; `main` can only advance via a PR (or
a ruleset bypass the owner would have to enable). Per the repo's "agents do not open PRs" rule
the branch is published and this is the stopping point.

**Owner action to unblock P5.3:** open the PR `prod-0` → `main`
(https://github.com/taoofshawn/spark-recipes/compare/main...prod-0) and merge with **"Rebase
and merge"**. Do **not** use "Create a merge commit" (its auto-message drops the
`Promotion-Base:` trailer, so `promote-to-prod.sh` would later refuse at P6) or "Squash"
(it rewrites the message). Rebasing a single commit onto its own parent keeps the parent, the
tree and the message/trailers; only the SHA changes (new committer date), so `main` will NOT be
`dc0803e` — verify `git rev-parse origin/main^{tree}` equals
`4bd4240370226741a91f4c659331c792fd9c38af` and that the message still carries the trailers.
Then `git pull --ff-only` + `python3 bin/spark doctor` on all four nodes (P5.3) and protect
`dev` in GitHub settings.

### P5 build + pre-push gate (2026-12-06)

`prod-0` = `dc0803e`, parent `8ddf90a`, built in a worktree of `origin/main` (`C:\wt\prod0`)
by filtering through §3 and applying the doc edits — the handoff's own P5.1 method. The
recipe payload is **byte-identical to `8ddf90a`**: `git diff origin/main dc0803e --
deepseek-v41-flash-christopherowen/upstream` is empty, so every blob *and* mode is preserved.

- **File list (1490):** `upstream/**` 1430 · `bin/**` 3 · `site/fabric/**` 42 ·
  `site/{lane.env,gate-gid-slot.sh,FROM-ZERO.md}` 3 · recipe `{README.md,.gitattributes}` 2 ·
  `model-name-proxy/**` 7 · root `README.md`+`AGENTS.md` 2 · root `.gitignore` 1 (owner-approved
  addition, see below). Full list: `.research/P5-prod-filelist.txt`. Zero paths outside the
  whitelist; zero forbidden paths (`promote-to-prod.sh --check prod-0` → OK).
- **Non-deletion changes vs `origin/main` = 6 files:** `.gitignore`, `AGENTS.md`, `README.md`,
  `deepseek-v41-flash-christopherowen/README.md`, `.../site/FROM-ZERO.md`,
  `.../site/fabric/nccl-4pf/build-4pf.sh`. Everything else is a deletion.
- **§9 P5 predicate holds:** the recipe-scoped diff is exactly `research.md` +
  `site/bench/**` (14 files) + those 3 doc edits — 18 files, +7/−120,106.
- **Mode 100755:** prod-0 has **16 recipe-wide / 11** under `upstream/{bin,scripts,host}` —
  identical to `origin/main`. The handoff's **31 is a 1126 property**: the 1126 re-vendor
  restores 19 mode bits and adds `scripts/tool_gate.py` (11+20=31). The promotion dry run
  from `dev` therefore reports **31/31 OK**; P5 must keep 11 or it would not be pre-1126
  content. Mode *fidelity* is exact, which is what §6.2 is about.
- **doctor:** `"configuration OK"`, exit 0, on a real prod checkout with no `research.md` and
  no `site/bench/` (WSL clone of `prod-0` at `/tmp/prodcheck`; the Windows CLI is Linux-only).
  `bench --help` also exits 0 with `site/bench` absent (§6.4).
- **`dev` promotion dry run (what P6 would push):** 1546 files, 31 × 100755, zero content
  delta vs `dev`. Delta vs the P5 commit: +70 / −14 paths, **all inside `upstream/`** (the
  1126 re-vendor: 52 candidate patches, 11 suite manifests, 2 release files, `tool_gate.py`,
  docs) — the reorg shape is identical. List: `.research/P6-dryrun-filelist.txt`.

- **`.gitignore` decision (owner, at the gate): KEEP on prod.** It is not in §3, so it is a
  deliberate single addition, shipped verbatim from `dev` and whitelisted in the promotion
  script (`P4+` commit) so P6 will not delete it again. Rationale: prod is what the nodes pull
  into; without it every node worktree shows untracked `logs/`, `__pycache__/` and leftover
  retired-lane debris after the first pull. On `dev` its FP8 rules were re-anchored, not
  deleted, because 17 untracked vendored docs move with the archived directory.

Handoff corrections found while executing:

1. §6.3: `.research/` is not wholly untracked — 11 files were tracked before the ignore rule.
   They are still correctly excluded from prod by the whitelist; no action.
2. §3 / P4.8: "the only cross-lane reference is `site/fabric/REUSE.md:11`" is wrong — three
   more `VENDORED from glm-v53-flash-fp8-…` provenance comments exist (`bootstrap-node.sh`,
   `deploy-host.sh`, `render-netplan.sh`). They are history, not dependencies; kept.
3. §3 missed one dead `research.md` link in the kept lane: `site/fabric/nccl-4pf/build-4pf.sh:17`.
   Fixed the same way as the README/FROM-ZERO references (dev branch pointer) on both `dev`
   and prod-0.
4. `.gitignore` is not in the §3 whitelist, so a literal filter deletes it from prod. Resolved
   as above (owner decision): kept, with the rules re-anchored on `dev`.

P0 evidence (2026-12-06):
- `git fetch --all --prune` → `origin/main` `8ddf90a`, `origin/dsv41f-1126-update` `942e6e3`,
  `origin/docs-open-items` `bf018d1` (untouched). Neither moved: match §1.
- All four nodes: `main` @ `8ddf90a`, no modified tracked files. `spark-0f0b` carries the two
  pre-existing untracked NVFP4 bench JSONs (§8) — confirmed, and nothing else.
- Serving: `spark-ds41f` = image `spark-ds41f:1120`, Up 7 days (all four ranks).
  `model-name-proxy` Up 2 weeks (healthy); `:4000/v1/models` → `spark-llm`, backend
  `:8000/v1/models` → `deepseek-v41-flash`. Deployed proxy env == repo `model-name-proxy/.env`
  (SPOOF_RESPONSES=0, SPOOF_MODEL=spark-llm, BACKEND_MODEL=deepseek-v41-flash,
  SPOOF_FROM=deepseek-v41-flash,glm-5.3-flash, UPSTREAM=127.0.0.1:8000).
- Correction to §6.3: `.research/` is **not** wholly untracked. `.gitignore` ignores it, but 11
  files were tracked before that rule (`git ls-tree origin/main -- .research`), so they remain
  tracked. They are still excluded from prod by the whitelist; no action needed, but the
  "untracked" claim in §6.3 is inaccurate.
- Finding for the P5 gate: root `.gitignore` is **not** in the §3 whitelist, so a literal filter
  deletes it. The nodes currently rely on it to hide `.../christopherowen/logs/`,
  `upstream/**/__pycache__/` and (under the three lanes prod deletes) untracked deploy mirrors
  such as `glm-v53-flash-fp8-tp4-switchless/upstream/cluster.env`. Flagged for the owner at the
  pre-push gate; not silently added.

---

## 11. Open questions for the owner (answer before P3 if possible)

1. **Does `site/FROM-ZERO.md` belong on prod?** It is the from-zero rebuild runbook — arguably ops,
   arguably history. Recommendation: **prod** (it is the rebuild path, and a wiped node needs it).
2. **Do the archived lanes stay on `dev` forever, or move to a separate archive repo later?**
   Recommendation: stay on `dev`; revisit after the branch model has been stable for a release.
3. **Should `AGENTS.md` on prod keep the four-lane failure-mode table?** Recommendation: no — prod
   keeps the fabric/topology/teardown invariants and the christopherowen-specific rows only.
4. **Is `main`'s protection rule "no direct pushes" satisfied by an owner-run push of a
   promotion commit?** **ANSWERED 2026-12-06: NO.** `git push origin prod-0:main` (owner identity,
   SSH) was rejected with `GH013: Changes must be made through a pull request`. `main` can only
   advance via a PR (or a ruleset bypass the owner would have to enable). The branch `prod-0` is
   published so the PR is one click; merge it with **"Rebase and merge"** (keep the trailers —
   see §10), then run P5.3. Also: `dev` is currently **unprotected** (the direct push of `dev`
   succeeded), so add its rule in GitHub settings.
