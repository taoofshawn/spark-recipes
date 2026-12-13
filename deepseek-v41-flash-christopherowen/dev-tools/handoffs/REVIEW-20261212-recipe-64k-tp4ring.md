# Review — `deepseek-v41-flash-christopherowen` after the 64 KiB / `tp4-ring` cut-over

- **Date:** 2026-12-12 (America/New_York)
- **Repository / branch:** `spark-recipes`, `dev`
- **Revision reviewed:** `dev` HEAD `3bbb652`; the deployed node commit is `d038695` (the shape-flip commit)
- **Companion document:** `REVIEW-20261212-ansible-sparks-host-baseline.md` (host-side repo review)
- **Status:** review only. No file or service state was changed on any node or repository, no service was restarted, and no bench was re-run during the review.

## 1. Verdict

The 64 KiB / `tp4-ring` cut-over is **complete and healthy**. Live read-only verification on all
four nodes matches the reports: upstream's kernel pair (`7.0.0-1019-nvidia-64k`, 64 KiB pages,
`kho=off`, driver `580.178.04`), the MOK-enrolled memory saver (`dgx-spark-memory-saver 0.4.1`),
the 16 GiB 64 KiB swap, and the lane serving the upstream-qualified `tp4-ring` shape from
`spark-ds41f:1209-o5` with **16,126,901 KV tokens (15.38×)**, a 5/5 quality receipt, and zero NCCL
WARN / Xid / `ibv_reg_mr` lines.

The repository's **runtime configuration is internally consistent** (`site/lane.env`,
`upstream/config/cluster.json`, `upstream/config/site.json`, the running image labels, and
`bin/start.sh`'s drift check all agree), and the bench receipt on the head node is the one the
research table describes.

The repository's **operations documentation is not consistent with that state**. The prod-bound
README, `AGENTS.md`, the root README, `FROM-ZERO.md` and `VENDORED-AT.md` still describe the
pre-flip "parked on the 4 KiB fallback" lane, and the divergence table's file counts are wrong.
Promotion is gated on the expected `dev` → `main` flip-back, but the tree should not be promoted
until these documents are corrected: on promotion they become what the nodes and the next operator
read.

No upstream change addresses any blocker. The pin stays `spark-ds41f-1209` plus O5.

## 2. What was verified

Method: read-only SSH checks on all four nodes, read-only repository/config inspection on the
workstation and on the head node, and an unauthenticated GitHub API recheck of upstream. No bench
re-run, no reboot, no restart, no container change, no file write on a node.

### 2.1 Host, all four nodes

| fact | `spark-0f0b` | `spark-6d14` | `spark-6d90` | `spark-6d24` |
|---|---|---|---|---|
| `uname -r` | `7.0.0-1019-nvidia-64k` | same | same | same |
| `getconf PAGESIZE` | 65536 | 65536 | 65536 | 65536 |
| cmdline | `iommu.passthrough=0 iommu.passthrough=1 kho=off` | same | same | same |
| driver | `580.178.04` | same | same | same |
| GPU persistence | Enabled | Enabled | Enabled | Enabled |
| GPU clock at idle | 1982 MHz | 1969 MHz | 1982 MHz | 1989 MHz |
| `cpu-clocks` / `nvidia-gpu-clocks` / `chrony` | active / active / active | same | same | same |
| P-core state | governor `performance`, max 3,000,000, `auto_select=0` (cpu5/9/15/19 sampled) | same | same | same |
| memory saver | DKMS `dgx-spark-memory-saver/0.4.1, 7.0.0-1019-nvidia-64k: installed`; packing `Y` | same | same | same |
| swap | `/swap-64k.img` | same | same | same |
| MOK | `CN=DGX Spark local module signing` enrolled (sampled on the head; the saver loads on all four) | same | same | same |
| kernel package version | `7.0.0-1019.19~24.04.2` (`linux-modules-nvidia-580-open` `+2`) | same | same | same |
| driver component version | `580.178.04-0ubuntu0.24.04.1` | same | same | same |
| holds | 23 | 23 | 23 | 23 |
| GRUB default | pinned to the 64 KiB entry | same | same | same |
| IOMMU type on `rocep1s0f0` | `identity` | same | same | same |
| OTA meta | `dgx-spark-ota-update-meta 26.09.2` held (candidate `26.09.3`) | same | same | same |
| CX7 firmware, both HCAs | `28.50.1002` | `28.50.1002` | `28.50.1002` | `28.50.1002` |

Rows reported as "same" were verified on all four nodes where they are part of `preflight.sh`
(kernel, page size, `kho`, driver, saver/packing, swap, holds); exact package versions, the MOK
listing and the GRUB line were sampled on `spark-0f0b`.

The `DGX_OTA_VERSION` field in `/etc/dgx-release` differs in shape between hosts (see the companion
ansible review): `spark-0f0b` and `spark-6d14` carry **both** `7.5.0` and `7.6.0` lines; `spark-6d90`
and `spark-6d24` carry only `7.6.0`. The held package version is uniform at `26.09.2`.

### 2.2 Serving state

| check | result |
|---|---|
| containers | `spark-ds41f` = `spark-ds41f:1209-o5`, up 16 h on all four; `model-name-proxy` healthy on the head |
| `GET :8000/v1/models` | 200, id `deepseek-v41-flash`, `max_model_len` 1,048,576 |
| `GET :4000/v1/models` | 200, id `spark-llm` (proxy backend `BACKEND_MODEL=deepseek-v41-flash`) |
| engine KV line | `GPU KV cache size: 16,126,901 tokens`, `Maximum concurrency … 15.38x` |
| transport / driver errors in the head log | `NCCL WARN` = 0, `Xid` = 0, `ibv_reg_mr` = 0 |
| GPU clock lock journal | `nvidia-smi -lgc 250,2000` applied at boot `22:37:33`, service `Finished` |
| image tree labels | vllm `84401625`, nccl `bae6b6ad`, tilelang `272ad5ca`, tile_kernels `cb2fa41c`, sparknet `c30a397d`, spark_ds41 `326e9d8c` — all six equal `site/lane.env` `EXPECTED_LABELS` |
| rollback images present | `spark-ds41f:1209` and `spark-ds41f:1120` on all four nodes |
| preflight | `site/fabric/preflight.sh` → **ALL CHECKS PASS**, `CONTRACT_DIGEST=ebb9733317a47032e5e17fe37ba7dfcb3c30f006333bbda3eb27a5ba3103f323` |
| start dry-run | `[start] site agrees: shape tp4-ring, container spark-ds41f, image spark-ds41f:1209-o5, branch dev @ d038695`; guard correctly refuses because this recipe is already running |

### 2.3 Repository and configuration identity

- `site/lane.env`: `PIN="dd884172"`, `PIN_TAG="spark-ds41f-1209"`, `IMAGE="spark-ds41f:1209-o5"`,
  `SHAPE="tp4-ring"`, `SHAPE_UNQUALIFIED=0`, `DEPLOY_BRANCH="dev"`.
- `upstream/config/cluster.json`: `default_shape: "tp4-ring"`, `deployment.branch: "dev"`,
  `container.image: "spark-ds41f:1209-o5"`.
- `upstream/config/site.json`: `{"shape": "tp4-ring"}`.
- `bin/start.sh --dry-run` drift check passes on the head node, so the three files agree.
- The nodes' checkout is clean and detached at `d038695`; each node's local `origin/dev` is also at
  `d038695` (the four later `dev` commits are not fetched there). `origin/main` is `898354c`
  (2026-12-06, pin 1120) — prod is still two pin moves behind.
- Working tree on the workstation: one uncommitted file, `README.md` (the H1/H2/H3 boot-survival
  paragraph, +8/−3).

### 2.4 Bench receipt

The referenced receipt exists on the head node at
`~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream/results/private/bench/20261212T041511Z/bench.json`
(1,644,788 bytes, gitignored by the upstream tree). Its `identity.cluster_config_sha256` is
`919f25c9801f346b42795b3cca384ce6e4528e0c4a913bcb1b5bffbceb7f9670`, which is the SHA-256 of the
deployed `config/cluster.json`; `started_utc=20261212T041511Z`, `finished_utc=20261212T061252Z`;
the quality suite reports `passed: true` with 5/5 passing runs. The research table's quality and
capacity rows are therefore traceable to this receipt, and the receipt is traceable to the
deployed config.

### 2.5 Not verified

- The bench numbers were **not** re-measured. They are validated by receipt identity, the 5/5
  quality verdict, and the live KV line, not by a new run.
- The O5 corrupt-request behaviour was not re-injected; it is validated by the image's
  `spark_ds41.tree=326e9d8c…` label matching the O5-patched tree and the recorded CPU-only
  before/after test.
- No host script was executed; `kernel-align-64k.sh`, `driver-align-178.sh` and `hold-existing.sh`
  were read only.

## 3. Findings

Severity: **P0** = fix before promotion, **P1** = operational correctness, **P2** = hygiene /
doc correction. Line numbers are from the working tree on 2026-12-12; the recipe README carries the
uncommitted +5-line H1/H2/H3 edit, so lines after ~L242 are shifted +5 relative to `3bbb652`.

### R-1 [P0] The prod-bound ops docs still describe the parked 4 KiB lane

The flip commit `d038695` changed only `site/lane.env`, `upstream/config/cluster.json` and
`upstream/config/site.json`. Every document that describes the lane's state was left at the
2026-12-11 parked version.

Contradictions, most consequential first:

| file | line(s) | still says | actual state |
|---|---|---|---|
| `README.md` | 40 | shape `tp4-ring-4k`, on the 4 KiB fallback, "parked while the MOK enrollment is pending; `tp4-ring` … is the target" | `tp4-ring` on the 64 KiB kernel, saver installed |
| `README.md` | 46 | section heading "The host is on upstream's kernel pair; the lane is parked on the 4 KiB fallback" | lane is on the qualified shape |
| `README.md` | 69–75 | "`tp4-ring` … is what the cluster serves **once** the MOK is enrolled" | already serving it |
| `README.md` | 153 (row 8) | 4k shape is "the profile we actually serve" | rollback only |
| `README.md` | 154 (row 9) | generated tree's `default_shape` is `tp4-ring-4k` | `tp4-ring` |
| `README.md` | 158 (row 13) | `host.fan_control=false` "until the enrollment lands; re-running `install-fan-control` completes it, then this flips to `true`" | enrollment is done; the fan floor is **unsupported by the EC firmware**, so `false` is the correct lasting state (research 2026-12-12) |
| `README.md` | 374–375, 384 | failure modes keyed to `SHAPE_UNQUALIFIED=1` and "the parked `tp4-ring-4k`" | `SHAPE_UNQUALIFIED=0`; only the rollback shape is unqualified |
| `AGENTS.md` | 97 | "1M / 10.5 GiB KV per rank (16 seqs) parked on `tp4-ring-4k`; target `tp4-ring`" | serves `tp4-ring`, 16.5 GiB / 32 seqs |
| `AGENTS.md` | 172–177 | "The lane is currently PARKED on the rollback … Until then `cluster start` needs `--unqualified-shape` … after the enrollment …" | all conditions met |
| `AGENTS.md` | 214–215 | failure modes say `SHAPE_UNQUALIFIED=1` and 4 KiB pages are "correct while parked" | outdated |
| `README.md` (root) | 8 | "TP4 … `tp4-ring-4k`, 1M context" | `tp4-ring` |
| `README.md` (root) | 27–29 | deploy branch is `main`, stated as an unconditional invariant | currently `dev` under the declared 1209 validation window |
| `site/FROM-ZERO.md` | 19, 47–51 | fallback/parked state and "until that is done the lane is PARKED" | same contradiction |
| `site/FROM-ZERO.md` | 183, 191, 204 | `--unqualified-shape` / "while parked" signatures | same |
| `upstream/VENDORED-AT.md` | 66 | `config/site.json` value is `{"shape": "tp4-ring-4k"}` | `tp4-ring` |
| `upstream/VENDORED-AT.md` | 82–83 | reproduce the served tree with `RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30` | served tree is reproducible with the default `tp4-ring` |
| `upstream/VENDORED-AT.md` | 93–100 | "`dev` for the validation window … until the gates pass" | gates have passed; only the flip-back remains |

**Why it matters:** `README.md` and `AGENTS.md` are on the prod whitelist; promoting the current tree
would ship an operations document that tells the next operator the lane is parked, that
`cluster start` needs `--unqualified-shape`, and that fan control is one enrollment away. The root
README and `FROM-ZERO.md` have the same problem for anyone rebuilding.

**Fix:** rewrite the state sections around the post-flip facts (shape `tp4-ring`, 64 KiB kernel,
saver installed, fan floor unavailable, F1/F3 open), then commit. The pending H1/H2/H3 paragraph is
accurate and can be committed with that change; only its "owned by `ansible-sparks`" sentence needs
the R-4 correction first.

### R-2 [P0] Divergence-table file counts are wrong and mutually inconsistent

The vendored tree now carries **1,093** tracked files, not 1,090. Commit `e3ffd15`
("vendor host/kernel-memory … closure gap found by Phase D") added three pin files
(`upstream/host/kernel-memory/{README.md,spark-ds41f-kernel-memory,spark-ds41f-kernel-memory.service}`)
without updating the counts.

Correct breakdown:

- 1,090 files from the 1209 closure (the original 1,087 plus the three recovered `host/kernel-memory` files)
- 5 of those edited by the site layer (`config/cluster.json`, `spark_ds41f/config.py`,
  `spark_ds41f/cluster.py`, `packages/.../scheduler/mixin.py`,
  `packages/.../tests/v1/worker/test_blast_radius.py`)
- 1,085 byte-identical to the pin
- 2 site-added files (`config/nodes-ring4.json`, `config/site.json`) plus this re-vendor record
- **8 files differ, 1,093 tracked**

Current statements:

| file | line(s) | statement | correct |
|---|---|---|---|
| `README.md` | 38 | "1,090 tracked files: 1,089 from the pin (1,084 byte-identical, 3 site-edited, 2 site-added) plus this recipe's re-vendor record" | 1,093: 1,090 from the pin (1,085 identical, 5 edited), 2 site-added, plus the record |
| `README.md` | 82 | "Of 1,090 files, **6 differ** — three upstream files edited and three files added — and the other 1,084 are byte-identical" | 1,093 files; 8 differ (5 edited, 3 added); 1,085 identical |
| `upstream/VENDORED-AT.md` | 6–8 | "1,087 files from the 1209 closure … 1,082 are byte-identical … **1,090 tracked files** carry this record" | 1,090 closure files, 1,085 identical, 1,093 tracked |

The three statements also contradict each other (1,084 vs 1,082 identical; 3 vs 5 edited), so this is
not just a stale number.

**Fix:** update both documents to the 1,093/1,085/5/3 split; keep the executable verification in
`VENDORED-AT.md` §"Verify a re-vendor" aligned with the same numbers.

### R-3 [P0] Promotion gate: branch flip, node checkout, and the pending README edit

- `site/lane.env` `DEPLOY_BRANCH="dev"` and `upstream/config/cluster.json` `deployment.branch="dev"`.
  `dev-tools/promote-to-prod.sh` explicitly refuses a tree in that state (the check is at
  lines 220–226 of the script). This is the expected F3 step, not a fault, but it is a hard gate.
- The node checkouts are **detached at `d038695`**, and each node's local `origin/dev` is still
  `d038695`; `dev` tip is `3bbb652`. `bin/start.sh` accepts a detached HEAD only when it is the tip
  of `origin/<DEPLOY_BRANCH>`, so any fetch on a node before the flip makes the next start refuse
  until the node is re-synced.
- The uncommitted `README.md` edit must be committed as part of the doc correction.
- After promotion, the nodes must be moved to the promoted `main` commit (checkout `main` /
  `cluster sync`) and `bin/start.sh --dry-run` re-run, otherwise they stay detached at a `dev`
  commit that is no longer the deployed branch.

**Fix order:** commit the corrected docs + H1/H2/H3 paragraph → commit the flip-back → dry-run
promotion → owner PR/rebase-merge → re-sync nodes → re-run preflight and start dry-run → restart (or
explicitly verify the serving commit) and record the promotion receipt in `research.md`.

### R-4 [P1] Host-setting ownership is misdocumented, and the settings are not gated

`README.md` lines 232–240 say all three H1/H2/H3 settings "are applied to the machines themselves by
a separate `ansible-sparks` repository. They are not in this repo." That is wrong for **H3**:

- H1 `cpu-clocks.service` and H2 `nvidia-gpu-clocks.service` are in `ansible-sparks` (verified live;
  the installed unit files match the role templates).
- H3 `iommu.passthrough=1` is **this repo's**: `site/fabric/scripts/node/etc/default/grub.d/zz-tp4-perf.cfg`
  says it is installed by `scripts/deploy-host.sh`, and `site/fabric/scripts/node/host/tp4-iommu.sh`
  manages it (`--apply/--revert/--status`). `ansible-sparks` contains no IOMMU code.

Two follow-on problems:

1. `README.md` H1 recommends "move the unit file into this repo". That now conflicts with
   `ansible-sparks`' explicit "do not duplicate kernel/clock policy here" rule and would create two
   sources of truth. Keep the units in `ansible-sparks`; make the recipe **verify** them.
2. Nothing in `site/fabric/preflight.sh` checks H1, H2, H3 or time sync. The README recommended
   keeping `tp4-iommu.sh --status` in preflight; it is not there. The same applies to
   `chrony` without `rtcsync` — the documented EC-latch cause. A reimage or OTA can still drop any
   of these silently, which is exactly the risk the H1/H2/H3 work was meant to retire.

**Fix:** correct the ownership text and the H1 recommendation; add read-only gates (H1:
`scaling_governor`/`scaling_max_freq`/`auto_select`; H2: unit active + boot journal + persistence,
never `clocks.max.sm`; H3: `tp4-iommu.sh --status` or cmdline + `identity`; time sync: chrony active
with `rtcsync` absent).

### R-5 [P1] The fan-control documentation contradicts the 2026-12-12 finding

`README.md` row 13 (line 158) treats `host.fan_control=false` as a temporary state that ends when the
MOK key is enrolled ("re-running `scripts/install-fan-control` completes it, then this flips to
`true`"). The 2026-12-12 watchlist entry establishes the opposite: on EC `0x03000d07` the firmware
does not answer floor writes (`set-state 1` → `EREMOTEIO`; PR #5 test report), so the floor is
**unavailable by firmware design**, and `false` is the correct state until NVIDIA ships an EC
firmware that restores it or the driver grows a working write path.

**Fix:** rewrite row 13 and the 2026-12-11 "to finish the migration" list: enrollment is done, the
saver is installed; fan control stays `false` with the EC reason and the watch links
(issue #6, PRs #4/#5). Do not list "re-run `install-fan-control`" as a pending step.

### R-6 [P1] `FROM-ZERO.md` is not a complete rebuild runbook

1. It never mentions the `ansible-sparks` playbook, yet claims everything runs "from this recipe's
   directory alone". A wiped node rebuilt from this document would lack H1/H2 (CPU/GPU caps), UPS,
   headless mode, journald bounds and NVMe APST settings. Add a host-baseline step that runs
   `ansible-playbook -i inventory.yml playbook.yml --vault-password-file .vault-pass` (or document
   why it is optional) before the recipe stages.
2. It assumes `wlP9s9` and `10.69.43.17x` exist, but neither is provisioned by this repo and the
   `wifi` role in `ansible-sparks` is commented off. Document the management-link restore and the
   static-address/DHCP-reservation dependency.
3. The rollback paragraph (lines 75–78) says "the memory service activates the matching swap and
   stock UVM loads". Research (2026-12-11 gotcha) says the first 64 KiB boot silently reformats
   `/swap.img` with a 64 KiB header, so a fallback boot has **no active swap** until
   `sudo mkswap /swap.img && sudo systemctl start spark-ds41f-kernel-memory.service`. The rollback
   recipe must include that repair (and note `mkswap` on an active swapfile fails silently).
4. The MOK enrollment line says "at a firmware console" without the details that cost the migration
   time: MokManager renders on HDMI only (KVM is the path), and `mokutil --timeout` must be set in
   its own SSH command and verified in NVRAM before the reboot chain. Those are recorded only in
   the dev run ledger; a prod from-zero operator does not get them.

**Fix:** add the host-baseline step, management-link/address preconditions, the fallback swap repair,
and a short MOK console note to `FROM-ZERO.md`.

### R-7 [P2] `versions.env` still carries the archived GLM lane's pins

`site/fabric/scripts/node/bootstrap/versions.env`:

- line 42: `IMAGE_DIGEST="ghcr.io/fujitsupolycom/sparkring-glm53-sparkcache@sha256:0d4029b3…"` — the
  archived GLM image, not this lane's locally built `spark-ds41f:1209-o5`.
- lines 120–121: `MODEL_REV` / `DRAFT_REV` point at GLM-5.3-Flash and the DFlash2 drafter.
- line 94: `CX7_FW="28.45.4028"` — all four nodes now report `28.50.1002`.
- line 80 and the header: `OS_RELEASE=""` with the pre-migration "ranks 0–1 run 24.04.4 and ranks
  2–3 run 24.04.5" note.

`preflight.sh` and `bootstrap-node.sh` only consume the kernel/driver/saver block, so nothing gates
on these values today. But the file is documented as "the source for host and artifact versions",
and a future `verify-node.sh` (referenced in the comments but not present in this recipe) or a
bootstrap `--check` review would compare against the wrong lane's pins.

**Fix:** delete the unused archived-lane pins (or re-pin them to this lane) and correct the header
note; keep `KERNEL*`, `KERNEL_PKGS`, `DRIVER`, `MEMORY_SAVER_*`, `RDMA_CORE_MIN`, `DOCKER_MIN`,
`NVIDIA_CTK_MIN`, `CX7_FW=28.50.1002`, `TAILSCALE_MIN`.

### R-8 [P2] `bin/start.sh` has stale comments and misstates the start order

- Header line 7 says the served shape is `tp4-ring-4k` (the runtime reads `lane.env`, so this is
  comment-only).
- The dry-run text at line 130 says "ranks 3->2->1->0", which the README itself lists as a corrected
  claim: upstream launches workers 1–3 in parallel and rank 0 last. The dry-run is an operator-facing
  plan print, so it should be right.

**Fix:** update both strings.

### R-9 [P2] `VENDORED-AT.md` and `README.md` disagree on the `copy_drafts` decode evidence

`upstream/VENDORED-AT.md` line 105 says c8 decode was "22–27 % faster" with the `30` override.
`README.md` row 18 (line 163) and the #1391 row (line 213) say the decode magnitude is **not
established** (repeats read 44–65 tok/s per request across boot ages) and that the adoption rests on
KV capacity alone. The README is the defensible account; `VENDORED-AT.md` should match it.

**Fix:** delete the decode-magnitude claim from `VENDORED-AT.md` and keep the deterministic
capacity result (10,394,503 → 12,032,860 tokens).

### R-10 [P2] `research.md` is stale in three places

- The "Open items — the live list (updated 2026-12-09)" section (line 1264 onward) still describes
  the parked state, the pending MOK enrollment and `cpu-clocks` never having survived a reboot. It
  should be replaced with the post-flip list.
- The 2026-12-12 entries are `####` subsections under the 2026-12-11 `##` entry (lines 1557, 1592,
  1603). The file's own template uses one dated `##` per entry; promote them.
- The 2026-12-11 table says `spark-6d90` CX7 firmware is `28.45.4028` "others 28.50.1002".
  Live readback is `28.50.1002` on all four. The run ledger has the same stale line (ledger lines 27,
  107–108, 122).
- The "Watch items → `main` since 1209: 6 commits (tip `235d3359`)" line is superseded by the
  2026-12-12 recheck (22 commits, tip `2ac5ddb7`).

### R-11 [P2] The 2026-12-11/12 bench receipts are not in `site/bench/`

`AGENTS.md` says `<recipe>/site/bench/**` holds benchmark receipts. The last committed receipt is
`2026-11-29-s1-ship-check`. The host-baseline comparison receipts (`20261211T134306Z`,
`20261211T135458Z`) and the qualifying `20261212T041511Z` receipt exist only in the head node's
gitignored `upstream/results/private/bench/`. `research.md` carries the tables, but the raw evidence
a future reviewer would want is not in the repo. The 12-12 `bench.json` is 1.6 MB.

**Fix:** copy the qualifying receipt into `site/bench/2026-12-12-tp4-ring-qualified/` (the directory
is dev-only, so size is not a prod concern), or state explicitly in `research.md` that it lives only
on the head.

### R-12 [P3] Small state notes

- `26.09.3` is now the `dgx-spark-ota-update-meta` candidate. The hold is correct; add "evaluate
  26.09.3 later" to the watch list so a future `apt full-upgrade` does not decide it by accident.
- `README.md` line 184 says upstream `main` is 18 commits past the tag; the 2026-12-12 recheck reads
  22 (tip `2ac5ddb7`). Update when the README is rewritten.
- `README.md` line 195's "two weeks of serving 1120" and line 213's "the site shape now sets 30" are
  historical statements that read as current; qualify them in the rewrite.

## 4. Open items and blockers

### 4.1 Retired by the cut-over (verified)

| item | evidence |
|---|---|
| 64 KiB kernel + `kho=off` root cause | live kernel/pages/cmdline; reserved boot figure unchanged at 3.94 GiB per the run ledger |
| driver `580.178.04` + component holds | live `nvidia-smi`, 23 holds, exact package versions |
| MOK enrollment | `mokutil --list-enrolled` shows `CN=DGX Spark local module signing` |
| memory saver | DKMS installed `0.4.1` for the 64k kernel, packing `Y`, `/swap-64k.img` |
| `tp4-ring` qualification | receipt `20261212T041511Z`, quality 5/5, KV 16,126,901, bench table in research |
| H1/H2/H3 boot survival | live units/governor/`auto_select`, GPU journal, `identity` IOMMU |
| D7/F2 copy-drafts capacity question | `tp4-ring` reads 16.1M tokens, above upstream's 6.5M reference; no override on the qualified shape |
| O5 applied | image label `spark_ds41.tree=326e9d8c…` |
| 6d90 CX7 firmware drift | live `28.50.1002` on all four (docs still say otherwise) |
| GB10 clock latch | cleared by the AC walk; serving at 1969–1989 MHz under the 2 GHz lock |

### 4.2 Open items

| item | state | owner / next |
|---|---|---|
| **F1** delete `tp4-ring-4k` shape + applier branch | open | owner; after a settled healthy period (one boot is not enough) |
| **F3** promotion | open — **gated** | owner; docs (R-1/R-2) + flip-back (R-3) first |
| **F4** fan floor | blocked upstream/firmware | no working d07 write path; `host.fan_control=false` is correct; watch issue #6 / PRs #4/#5 |
| **B3** collective probe | open / unproven | all four ranks die with `CUDA_ERROR_LAUNCH_FAILED`, no Xid; needs `CUDA_LAUNCH_BLOCKING=1` or an Xid look, not another blind re-run |
| **H2** GPU clock A/B | open | recipe says unproven; `ansible-sparks` claims ~1 % decode / ~40 W per pair — reconcile (R-4, A-10) |
| **H3** IOMMU A/B | open | active/verified, benefit never measured |
| **R2** `site.json set{}` migration | deferred | own change after promotion |
| **R1** un-vendor | deferred | only with a planned redeploy |
| **#1396** DSpark starvation deadlock | new upstream PR, open | a ~20 s low-acceptance request collapses c1 decode until restart; reproduced on `tp4-ring` with `copy_drafts=31` — our shape. Watch; no fix at pin |
| **#1397** 1209 quality degeneration | new, open | intermittent "word salad"; our 5/5 gate passed, keep watching |
| **#1388 / #1389 / #1392 / #1394** | open | O5 containment stays; candidate-82 `473ae68a` (`tilelang_copy.py` copy index) looks like the real fix but is unreleased. Keep `prompt_logprobs` off (#1394 not covered) |
| **#1356** prompt-logprobs crash | open | keep `prompt_logprobs` and `echo`+`logprobs` off |
| **#1036** XID 43 | open, no mitigation | preserve logs with `bin/stop.sh`; watch |
| **GB10 clock latch recurrence** | cleared | can recur after firmware or AC events; add the time-sync gate (R-4) |
| **26.09.3** OTA candidate | available, held | evaluate in a separate window |
| **Evidence location** | open | commit the 12-12 receipt to `site/bench/` (R-11) |

### 4.3 Blockers

| blocker | type | resolution |
|---|---|---|
| Tree deploys from `dev` | hard gate | flip-back commit; `promote-to-prod.sh` refuses otherwise |
| Prod docs describe the parked lane | hard gate (correctness) | R-1/R-2 fixes before promotion |
| Node checkouts detached at `d038695`, `origin/dev` not fetched | operational | re-sync to the promoted `main` commit after promotion |
| No serving blockers | — | lane healthy, 4/4, 0 warnings, preflight green |
| Host rebuild story incomplete | operational | R-4/R-6 + ansible review A-1/A-3/A-4/A-6 |
| Fan floor unavailable | external | accepted; `host.fan_control=false` |
| #1396 / #1397 / #1036 | serving risk | monitor, restart policy, keep probes off |

## 5. Upstream recheck — 2026-12-12

Read-only GitHub API pass (unauthenticated; `merged_at` is authoritative where mergeability is
lazy).

- **Releases/tags:** none since `spark-ds41f-1209` (`dd884172`, 2026-12-09). No candidate-82 tag.
- **`main`:** 22 commits past the tag, tip `2ac5ddb7`; four newer than the 2026-12-10 check:
  `2ac5ddb7` (merge #1398, site per-shape address), `0dac4cdc` (site), `55e1e3c9` and `c3810377`
  (RIPAL experiment READMEs). All docs/site/experiments; no `config/`, `packages/`, `releases/`,
  `manifests/` or `docker/` change. **Nothing to re-vendor.**
- **Tracked items:** #1389 and #1392 (O5's source) remain unmerged; #1394 is still an issue with no
  PR; #1391 still open; #1384, #1386, #1387, #1393, #1395, #1356, #1036, #1366 unchanged; #1337
  closed, not merged.
- **New since 2026-12-10:**
  - **#1396** (PR, open): break the DeadRows/OnlineAcceptanceEstimator starvation deadlock. A
    low-acceptance request can kill DSpark spec decode until restart (~20 s event; c1 85–90 → 48–49
    tok/s). Reproduced on `tp4-ring` with `copy_drafts_max_drafts=31`. **Directly relevant to this
    shape.**
  - **#1397** (issue, new): 1209 thinking occasionally degenerates into incoherent output (3× in 2
    days; none on 1126). No fix; not shape-specific.
  - **#1388** gained site reports (long-context `>65K`, and a tp8 containment success) plus the
    candidate-82-r12 `473ae68a` copy-index hypothesis: a read-only overlay of
    `spark_ds41/sampling/tilelang_copy.py` gave 0 quarantines in ~10 h. The commit is only on the
    `candidate-82` branch, not `main`, not tagged.
- **Fan control:** issue #6 open, 0 comments; PR #5 open, conflicts, head in a fork; PR #4 open;
  no commit since 2026-12-08; no release after v0.1.5. **No working d07 floor-write path.**
- **Kernel/saver/MOK docs:** `config/kernel-trial.json` and `docs/recovery.md` byte-identical to the
  tag; `docs/setup.md`'s shape table change predates the 12-10 check; still no console-enrollment
  walkthrough.

**Conclusion:** pin stays `spark-ds41f-1209` + O5. Watch `candidate-82` / the next release for the
copy-index fix; nothing upstream retires O5, the `copy_drafts` override, or the
`prompt_logprobs` restriction.

## 6. Next steps

### P0 — before any promotion

1. Commit the pending H1/H2/H3 README paragraph after correcting its H3 ownership sentence (R-4).
2. Rewrite the stale state text: recipe README (R-1 rows), `AGENTS.md` (97, 172–177, 214–215), root
   README (8, 27–29), `FROM-ZERO.md` (19, 47–51, 75–78, 183, 191, 204), `VENDORED-AT.md` (66,
   82–83, 93–100).
3. Fix the counts (R-2) in README and `VENDORED-AT.md`.
4. Fix `versions.env` leftovers (R-7) and `bin/start.sh` comments/order (R-8).
5. Commit the flip-back (`DEPLOY_BRANCH="main"`, `cluster.json` `deployment.branch="main"`); run
   `dev-tools/promote-to-prod.sh --dry-run`; owner opens/merges the PR with "Rebase and merge".
6. Re-sync the nodes to the promoted `main` commit; re-run `site/fabric/preflight.sh` and
   `./bin/start.sh --dry-run`; restart (or explicitly verify the serving commit) and record the
   promotion receipt in `research.md`.

### P1 — host hardening

7. Add read-only preflight checks for H1, H2, H3 and time sync (R-4).
8. Add the `ansible-sparks` step, management-link/address preconditions, fallback swap repair and
   MOK console note to `FROM-ZERO.md` (R-6).
9. Fix the ansible `DGX_OTA_VERSION` parser and re-run its play in `--check` (companion A-1); decide
   `host_parity_strict`.
10. Correct the fan-control row and the "finish the migration" list (R-5).

### P2 — watch and experiments

11. Watch #1396, #1397 and candidate-82; keep `prompt_logprobs` off; monitor for
    `numerical_corruption` quarantine lines and decode-acceptance collapse; re-pin only when a
    post-1209 release carries the copy-index fix.
12. Commit the 12-12 receipt to `site/bench/` (R-11); refresh the research open-items list and the
    CX7 note (R-10); add 26.09.3 to the watch list.
13. B3 with `CUDA_LAUNCH_BLOCKING`/Xid isolation; H2 and H3 A/Bs; F1 after the soak.

## 7. Open questions for the owner

1. Promote immediately after the doc/flip-back work, or wait for a post-1209 release that carries
   the #1388 copy-index fix?
2. H1/H2 ownership: keep the units in `ansible-sparks` and add recipe-side verification (recommended),
   or move them into `site/fabric/scripts/node/host/`? The first avoids duplication; the second makes
   the recipe self-contained.
3. Is the `ansible-sparks` GPU-cap claim (~1 % decode / ~40 W per pair) backed by a receipt we can
   cite? It would close H2 or require narrowing the range.
4. Delete `tp4-ring-4k` (F1) after how long of a healthy soak?
5. Where should the large bench receipts live long-term: committed `site/bench/` (dev) or head-node
   only?

## Appendix A — evidence commands (read-only)

```bash
# host state, all four nodes
ssh <node>.shawndo.intra 'uname -r; getconf PAGESIZE; tr " " "\n" </proc/cmdline | grep -E "^(kho|iommu)";
  nvidia-smi --query-gpu=driver_version,persistence_mode,clocks.sm --format=csv,noheader | head -1;
  systemctl is-active cpu-clocks nvidia-gpu-clocks chrony;
  grep -E "^(#)?rtcsync" /etc/chrony/chrony.conf; swapon --show=NAME --noheadings;
  cat /sys/module/nvidia_uvm/parameters/uvm_pack_sysmem_leaf_tables;
  apt-mark showhold | wc -l; cat /sys/devices/system/cpu/cpu5/cpufreq/scaling_max_freq;
  cat /sys/class/infiniband/rocep1s0f0/device/iommu_group/type'

# serving
ssh spark-0f0b.shawndo.intra 'docker ps; curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8000/v1/models;
  curl -s http://127.0.0.1:4000/v1/models | head -c 300;
  docker logs spark-ds41f 2>&1 | grep -m2 "GPU KV cache size";
  docker logs spark-ds41f 2>&1 | grep -c -E "NCCL WARN|Xid|ibv_reg_mr"'

# image identity
ssh spark-0f0b.shawndo.intra 'docker inspect --format "{{json .Config.Labels}}" spark-ds41f'

# host contract
ssh spark-0f0b.shawndo.intra 'cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen &&
  bash site/fabric/preflight.sh && ./bin/start.sh --dry-run'

# packages / MOK / saver / OTA
ssh spark-0f0b.shawndo.intra 'dpkg-query -W linux-image-7.0.0-1019-nvidia-64k nvidia-kernel-common-580;
  sudo -n mokutil --list-enrolled | grep -A1 "DGX Spark"; dkms status | grep memory;
  dpkg-query -W dgx-spark-ota-update-meta; apt-cache policy dgx-spark-ota-update-meta | head -6'
```

## Appendix B — stale-statement index (working tree, 2026-12-12)

- `README.md`: 40, 46, 69–75, 82, 153, 154, 158, 184, 195, 213, 232–240, 242–249, 287–296,
  374–375, 384.
- `AGENTS.md`: 97, 170–177, 214–215.
- `README.md` (root): 8, 27–29.
- `site/FROM-ZERO.md`: 19, 47–51, 75–78, 183, 191, 204.
- `upstream/VENDORED-AT.md`: 6–8, 66, 74–91, 102–109, 173–179.
- `site/fabric/scripts/node/bootstrap/versions.env`: 42, 80, 94, 120–121.
- `bin/start.sh`: 7, 130.
- `research.md`: 1264–1322, 1469–1470, 1557, 1592, 1603.
- `dev-tools/handoffs/RUN-20261211-host-baseline-64k.state.md`: 27, 107–108, 122.
