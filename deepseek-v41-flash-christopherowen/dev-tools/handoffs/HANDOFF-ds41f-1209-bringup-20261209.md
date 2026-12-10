# HANDOFF — bring `deepseek-v41-flash-christopherowen` up on `spark-ds41f-1209` (from `dev`)

> **Superseded 2026-12-10.** Its first run is recorded in `REPORT-ds41f-1209-bringup-20261209.md`
> (image built and synced, lane booted and serving) and several of its gates turned out to be
> wrong for this pin — retired-lane log markers, the build's memory requirement used as a serving
> gate, and an `error` grep that flags a designed TileLang fallback. The follow-up work lives in
> **`HANDOFF-ds41f-1209-gates-and-promotion-20261210.md`**, which also carries the corrected gate
> set and the measured KV line. Keep this file for the build/stop/start procedure and its
> measurements; do not run its §8 gates.

**Execute this on the sparks.** It is written for an agent with no context beyond this file and
the repository: everything needed is here or named here. The recipe change is committed and
pushed on **`dev`**; **nothing on the cluster has been built, synced or booted yet.**

This cut-over is validated **from `dev`, before anything is promoted to `main`.** The nodes are
switched to a `dev` checkout for the run, and only after the gates pass does a two-line flip-back
commit return the recipe to `main` and the owner promote it. Read §8 before you start so you know
where your responsibility ends.

| | |
|---|---|
| repo (on each node) | `~/code/spark-recipes` (this repository) |
| branch for this run | **`dev`** — `deployment.branch` and `site/lane.env` `DEPLOY_BRANCH` both say `dev` for this window |
| pin | `spark-ds41f-1209` → `dd884172`; image `spark-ds41f:1209` |
| head node | `spark-0f0b` (10.69.43.170); workers `spark-6d14`/`-6d90`/`-6d24` (.171/.172/.173) |
| currently serving | `spark-ds41f:1120` from a `main` checkout (one container `spark-ds41f` per node, started 2026-11-29) — this handoff replaces it, and can roll back to it |
| served names | backend `deepseek-v41-flash` on `:8000`; stable client name `spark-llm` on `:4000` through the `model-name-proxy` container (do not touch it) |
| shape | `tp4-ring-4k` — 1M context, 16 seqs, 8,192 batched, 10.5 GiB KV, stock 4 KiB pages, no memory saver |
| estimated wall time | 2.5–4 h, dominated by the first image build (~30–60 min) and the first boot's kernel compile (up to 45 min) |

## 0. Read this first

1. `deepseek-v41-flash-christopherowen/README.md` — the ops doc: start/stop, the divergence table,
   the issue list `1209` arrived with, and the failure table.
2. `deepseek-v41-flash-christopherowen/research.md` — the 2026-12-09 entries: the re-vendor, the
   issue set, and this `dev`-validation decision with its flip-back requirement.
3. `deepseek-v41-flash-christopherowen/upstream/VENDORED-AT.md` — the pin, the four site patches,
   the deployment-branch note, and how to verify the tree.

**Rules that are not negotiable:**

- **Do not push `main` and do not promote.** The flip-back commit and the promotion are the
  owner's; your job ends at §8, with a validated lane on `dev` and a report.
- **Only `./bin/start.sh` and `./bin/stop.sh`.** Never `upstream/bin/spark ... --apply` by hand,
  never `--change-shape`, never a one-rank launch, never `docker run`.
- **One lane at a time.** `bin/start.sh` enforces it (fail-closed). If it refuses, read the message
  and stop; do not work around it.
- **Do not edit files on the nodes.** No `sed -i`, no `scp`, no heredocs into tracked paths, no
  `git commit` on a node. Recipe changes flow through the workstation; anything you must remember
  goes in your report.
- **Stopping removes containers.** `bin/stop.sh` captures each node's engine log into
  `logs/<stamp>-<node>-spark-ds41f.log` first, then removes the containers. Never `docker rm` by
  hand.
- **Do not benchmark cold.** The engine JIT-compiles on first boot; a bench before ~30 min of
  serving reads ~30 % slow. The gates are correctness, not performance.
- If a gate fails: **capture logs first** (the engine log exists only in the container), then
  report. Rollback is at the end.

## 1. Preconditions (10 min)

**On the workstation** (not a node), confirm the branch you are about to deploy:

```bash
git -C ~/code/spark-recipes fetch origin
git -C ~/code/spark-recipes log -1 --oneline origin/dev      # record this — it is what you deploy
grep -E '^(PIN|PIN_TAG|IMAGE|SHAPE|DEPLOY_BRANCH)=' \
  ~/code/spark-recipes/deepseek-v41-flash-christopherowen/site/lane.env
# expect PIN=dd884172 PIN_TAG=spark-ds41f-1209 IMAGE=spark-ds41f:1209
#        SHAPE=tp4-ring-4k DEPLOY_BRANCH=dev
```

**On every node** (head and workers), record the starting state and check the switch is safe:

```bash
git -C ~/code/spark-recipes status --porcelain        # must be empty (tracked and untracked)
git -C ~/code/spark-recipes rev-parse --abbrev-ref HEAD   # main, from the previous deploy
uname -r; getconf PAGESIZE                            # 6.17.0-1032-nvidia / 4096 on all four
free -g | sed -n 2p                                   # record MemAvailable
df -h ~/code/spark-recipes | tail -1                  # head needs ≳64 GiB free for the build
docker version --format '{{.Server.Version}}'; docker buildx version
ls -d ~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/1bae0e10*
```

All four nodes must report the **same kernel and page size** — `cluster start` refuses mixed
kernels. The model snapshot must exist on all four (no download; the weights are unchanged from
1126). The `dev` tree is larger than `main`'s (4,169 files / 78 MB against 1,490 / 25 MB), so the
first fetch on each node takes a minute and needs a little disk.

Call the cluster yours before doing anything heavy: read `~/spark-hold.json` on the head and, if
another agent holds the cluster, write `~/spark-request.json` and wait.

## 2. Switch the nodes to `dev` (5 min)

On **each node**, including the head:

```bash
cd ~/code/spark-recipes
git fetch origin --prune
git checkout -B dev origin/dev        # `-B` makes the local dev match origin/dev exactly
git rev-parse --abbrev-ref HEAD       # dev
git rev-parse HEAD                    # the same commit on all four, and on the workstation
git status --porcelain                # empty
```

`-B` resets a stale local `dev` if one exists; if `git status` showed modifications in step 1, stop
before this — `cluster sync` and `bin/start.sh` both refuse a dirty checkout, and you must not
clean up someone else's work.

This is a **deployment branch change, not a serving change**: the branch string appears in no
rendered launch, and the image you are about to build is identical on either branch. `cluster
sync` only accepts commits reachable from `origin/dev` while this tree says `dev`.

## 3. Stop the running 1120 lane (5–10 min)

On the head:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh                 # logs first, then stop + remove all four containers
docker ps -a --filter name=spark-ds41f     # empty on every node afterwards
```

The container name is unchanged across releases, and `cluster stop` refuses only when the running
engine spans a *different number of nodes* than the profile — it spans four, the profile covers
four, so it proceeds. The stop runs from the `dev` tree even though the container was started from
the 1120 tree; that is expected.

Optionally reclaim the old build's JIT cache now that the engine is stopped — **not required**
(1209 namespaces its caches by TileLang/vLLM version), only if disk is tight:

```bash
cd upstream && python3 bin/spark --cluster-config config/cluster.json cache status
# and, if needed: python3 bin/spark --cluster-config config/cluster.json cache clear --apply
```

## 4. `build prepare` — fetch sources and apply the patch series (~20–40 min)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
python3 bin/spark build prepare
```

Requires **≥64 GiB MemAvailable** on the head and network access (git sources plus a hash-locked
CUDA/wheel set). It is resumable; if it stops on a fetch, fix the network and re-run.

**Read its per-source summary against this table — these are the release lock's own values, and
there is no local patch on any of them any more:**

| source | patches | `patch_head` | `expected_tree` |
|---|---:|---|---|
| vllm (canonical `vllm-project/vllm` `de7cf7f8cb5d`) | 19 | `ebbddec2e825` | `844016254286` |
| nccl (`v2.32.3-1`) | 4 | `cf042e6608b6` | `bae6b6ad4d6c` |
| tilelang (`v0.1.16`) | 14 | `04c7647a40f1` | `272ad5cae823` |
| sparknet (`v0.6.0`) | **2** | `b969994b2134` | `c30a397d4977` |
| tile_kernels (`patches/tile_kernels/series`) | 1 | — | `cb2fa41c8af2` (image label) |
| `packages/spark_ds41` (local wheel, no patches) | — | — | `f35e4da7cb03` |

`build prepare` prints each source as `prepared <patch_head> (tree <expected_tree>)` with
12-character prefixes, so those strings are directly comparable. `sparknet = 2` is the check that
matters most: it proves the retired S1 series edit did not leak back in. A "missing patch",
"patch-set fingerprint differs" or a tree that is not these values: **stop and report** (the tree
is wrong; do not hand-copy patches).

## 5. `build check` and `build image` (~30–60 min)

```bash
python3 bin/spark --cluster-config config/cluster.json build check
python3 bin/spark --cluster-config config/cluster.json build image --apply
```

- The build pulls a **new base image** (`docker.io/vllm/vllm-openai@sha256:9e55ab45…`, several
  GB) and compiles the `packages/spark_ds41` wheel in-image on the official ARM64 `cu135-nightly`
  base. Give it network and time; it refuses to overwrite an existing tag.
- It needs the lane **down** (step 3) and no `^dsv41-` container.
- It ends with a GPU import smoke test. A failure there is a build failure: capture the last ~200
  lines and report.

Then check the six source-tree labels the image carries:

```bash
docker image inspect spark-ds41f:1209 --format '{{json .Config.Labels}}' | python3 -m json.tool
```

Expect exactly these (they are also `site/lane.env EXPECTED_LABELS`):

```
vllm 84401625  nccl bae6b6ad  tilelang 272ad5ca
tile_kernels cb2fa41c  sparknet c30a397d  spark_ds41 f35e4da7
```

A `sparknet` label other than `c30a397d` means S1's patch is still in the build series — stop.

## 6. `cluster sync` (10–25 min)

```bash
python3 bin/spark --cluster-config config/cluster.json cluster sync --apply
```

This detaches every node at the head's published commit, copies the site files (node map,
`config/site.json`) and the image from the head to every node that lacks it, and creates the
`{checkout}/cache` mount sources. It refuses a commit that is not reachable from
`origin/<deployment.branch>` — that check fails if (a) a node is not on the commit the head is on,
or (b) the recipe still says `main` while the nodes are on `dev`.

Verify on every node afterwards:

```bash
git -C ~/code/spark-recipes rev-parse HEAD                  # all four identical to the head's
docker image inspect spark-ds41f:1209 --format '{{.Id}}'    # identical on all four
```

## 7. First start (up to 45 min for the kernel compile)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/start.sh --dry-run
# expect: "site agrees: shape tp4-ring-4k, container spark-ds41f, image spark-ds41f:1209, branch dev"
# and the exact cluster-start command with --apply --replace --unqualified-shape

./bin/start.sh
```

`bin/start.sh` runs the guard, asserts site agreement, then `cluster start --apply --replace
--unqualified-shape`: defragment host memory (1209 sweeps 2 MiB hugepages first — a few minutes on
some boots), arm the 5 GiB startup memory guard, launch workers 1–3 then rank 0, wait for
`/v1/models`, switch to the 3 GiB steady guard. It prints a `still starting after Nm` line with
the head rank's last log line every 60 s.

**Do not start a second one while the first is compiling.** If `/v1/models` does not answer within
3,600 s the start fails and prints why; capture `docker logs --tail 300 spark-ds41f` before a
retry.

**Record these from the head's log** (they are gates, not trivia):

| line | expected |
|---|---|
| `GPU KV cache size: … tokens, Maximum concurrency …` | **≈11,010,048 tokens, ≈10.50x** (`43,008 blocks × 256 tokens` at 262,144 B/block). If it says ≈12,667,392 (12.08x) the `copy_drafts_max_drafts` padding (issue #1391) is absent — also fine, but write down which one you saw |
| `Copy drafts widen the CUDA-graph capture range from … to …` | present; our ladder ends at 96 rows (16 seqs × (1+5 drafts)) |
| NCCL init | 4 ranks; channel lines only with `NCCL_DEBUG=INFO` (not set, so silence is normal) |
| allocator | **no** `expandable_segments` warning; env carries `PYTORCH_CUDA_ALLOC_CONF=garbage_collection_threshold:0.6` |
| sparknet | env carries `SPARKNET_ROCE_HOST_WAKE=1`, `SPARKNET_ROCE_IDLE_SPIN_MS=25`, `SPARKNET_ROCE_PREFILL_POLL_BUSY=1` |

## 8. Gates (all of them, before any measurement)

Run every gate; record pass/fail and the numbers. A failure stops the handoff at that gate.

| # | gate | pass criterion |
|---|---|---|
| G1 | identity | `/v1/models` returns 200 with `deepseek-v41-flash`, `max_model_len` 1,048,576 |
| G2 | chat | one prose round-trip returns coherent text; no `U+FFFD` in output |
| G3 | forced tool call | `chat_template_kwargs:{"thinking":true}` with a tool schema returns a well-formed `tool_calls` |
| G4 | emoji/CJK decode probe | 0 × U+FFFD over ~200 tokens of mixed emoji/CJK |
| G5 | ring health | 0 `NCCL WARN` lines in all four logs; only `rocep1s0f0`/`rocep1s0f1` named |
| G6 | long prefill | one ~993K-token prefill completes; record MemAvailable on the head before/after and the min during |
| G7 | KV capacity | the startup line's token count matches step 7's table (record the exact number) |
| G8 | **quality probe (#1366)** | the amortisation prompt in [issue #1366](https://github.com/christopherowen/spark-ds41f/issues/1366) ends with `ANSWERS` / `PAYMENT: $9,979.09` / `BALANCE_36: $655,863.79` / `INTEREST_36: $165,110.97` (not a loop to the token cap) |
| G9 | **thinking budget (#1384)** | a request with `thinking_token_budget: 50` completes and its reasoning length is **not** bounded — expected regression at this pin; record the observed behaviour, do **not** treat it as a gate failure |
| G10 | **structured output (#1387)** | one `response_format: {"type":"json_schema", …}` request returns valid JSON; record its TTFT/latency beside a plain chat request (expect ~2× slower: grammar rows cross the Wi-Fi control plane) |
| G11 | prompt-logprobs | `prompt_logprobs` and `echo`+`logprobs` are **not** sent to a live ring (#1356); if you must test the refusal path, do it with the lane idle and expect a policy response, not a feature test |
| G12 | guard | a start attempt from another recipe's `bin/start.sh` (dry-run is enough) refuses while this lane serves |
| G13 | teardown idempotence | `./bin/stop.sh` then `./bin/start.sh` once more succeeds within ~10 min warm; the stop removes the containers rather than leaving them |
| G14 | corruption watch | grep all four logs for `msgspec.ValidationError`, `AsyncLLM output_handler failed`, `Xid 13`, `Xid 43` — any hit is a reportable event (see failure table) |

If the cluster dies during a gate: `./bin/stop.sh` captures logs and removes containers; then
`./bin/start.sh`. Report which gate, the log lines, and whether it repeated.

## 9. Two follow-up A/Bs (only after every gate passes; optional if time is short)

Record both in `research.md` on `dev` (a `### 2026-12-?? — …` entry) and, if they run on the lane,
as receipts under `site/bench/` on a **workstation** clone (never edit the node checkouts). Do not
change the shipped config without both numbers.

1. **Copy-draft depth (issue #1391).** Default 31 (KV blocks padded to 262,144 B). Candidate:
   `shapes.tp4-ring-4k.speculative.copy_drafts_max_drafts = 30` in `upstream/config/cluster.json`
   (32-row ring → 227,840 B blocks, ≈12,667,392 tokens in the same pool; an external four-node
   site booted 30 clean on 1209, issue #1386 comment). One variable: same shape, two boots, the
   startup KV line plus one decode grid and one c1/c8 pair. **Changing the node checkout is out of
   scope** — this A/B needs a recipe commit on `dev` and a re-sync; propose it in your report
   instead of doing it in this window.
2. **Structured-output cost (issue #1387).** One `json_schema` request and one plain request of the
   same prompt length, same concurrency, three repeats; record TTFT and throughput.

## 10. Before you hand back: the flip-back and the promotion (owner's step)

**Your part ends when G1–G14 pass on `dev`.** Then:

1. **Owner (on the workstation):** commit the two-line flip-back on `dev` —
   `site/lane.env` `DEPLOY_BRANCH="main"` and `upstream/config/cluster.json`
   `"branch": "main"` — and verify it is serve-neutral: `bin/spark doctor` →
   `configuration OK`, and `render spark-0f0b` **byte-identical** to the validation tree's (the
   branch value appears in no launch). Push `dev`.
2. **Owner:** promote `dev` → `main` with `dev-tools/promote-to-prod.sh` and a rebase-and-merge PR.
3. **You (nodes), only when the owner says `main` carries the promoted commit:**

   ```bash
   cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
   ./bin/stop.sh                          # capture logs, remove containers
   git -C ~/code/spark-recipes fetch origin
   git -C ~/code/spark-recipes checkout main
   git -C ~/code/spark-recipes pull --ff-only
   cd upstream
   python3 bin/spark --cluster-config config/cluster.json cluster sync --apply
   cd .. && ./bin/start.sh                # warm boot, ~2–10 min
   ```

   The image is the same (`spark-ds41f:1209`, same six labels) — nothing is rebuilt. Re-run only
   G1, G2 and G7 (identity, chat, KV line) plus the corruption grep (G14), because the only change
   is the branch string that gates deploys.

If the owner decides not to promote, the lane stays on `dev` and the same containers keep serving;
say so in the report rather than reverting anything yourself.

## Rollback (any point, from either branch)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh                       # capture logs, remove containers (every node)
# on every node, including the head: put the checkout back where it was
git -C ~/code/spark-recipes fetch origin
git -C ~/code/spark-recipes checkout main       # the branch `main` is at the previous deploy
git -C ~/code/spark-recipes pull --ff-only
./bin/start.sh                      # serves spark-ds41f:1120 again
```

The `spark-ds41f:1120` image is still on every node (the new build never overwrites a tag), and it
was built from the previous `main`. If `main` has already been promoted and 1209 is bad, roll back
to the previous `main` commit (`git log origin/main`, take the commit before the promotion; it is
named in the promotion commit's `Promotion-Base:` trailer). Do the rollback on **all four nodes** —
mixed rank state is invalid.

## Failure table

| symptom | action |
|---|---|
| `bin/start.sh`: `wrong checkout: … is on "main", this lane pins "dev"` | the node did not get the step-2 switch; run it there. (After the flip-back the message names `main` instead) |
| `cluster sync`: "refusing to deploy …: it is not published on origin/main" | the recipe still says `main` while the nodes are on `dev` (or the flip-back landed too early). Check `grep branch upstream/config/cluster.json`; stop and report |
| `build prepare` reports a missing patch or a patch-head/tree mismatch | stop; the vendored closure is wrong (do not hand-copy patches). Report the source and the value it printed |
| `build image` refuses: memory | `free -g`; the build needs ≥64 GiB MemAvailable. Stop anything else, retry |
| `cluster start`: "no release benchmark qualifies this shape" | expected — the shape is unqualified. `bin/start.sh` already passes `--unqualified-shape`; a bare `bin/spark` call without it will refuse |
| `cluster start`: "the nodes run different kernels" | boot every node into `6.17.0-1032-nvidia`; do not start mixed |
| `cluster start` (no `--replace`): "container already exists" | expected after a stop that kept containers; `bin/start.sh` passes `--replace`. Never remove by hand |
| `Permission denied` running `bin/spark` or `scripts/*` | the tree's modes were lost (100644). `git ls-files -s deepseek-v41-flash-christopherowen/upstream | grep -c 100755` must be **130**. Stop and report — do not chmod on the node |
| head log: `msgspec.ValidationError: Expected object \| null, got str` + `AsyncLLM output_handler failed` | issue #1388: a corrupt request's quarantine crashed the APIServer. Capture the four logs, `./bin/stop.sh`, `./bin/start.sh`, report the trigger request if known |
| `Xid 13`/`Xid 43` in the kernel log | issues #1036/#1386. Capture `dmesg` and the four engine logs. At 16 seqs this should not happen; report immediately |
| engine never reaches `/v1/models` (3,600 s timeout) | capture `docker logs --tail 500 spark-ds41f` on the head and the `logs/` from the failed start; report. Do not retry blindly more than once |
| a gate's quality answer differs from G8 | report the request, the full reasoning and the answer; do not "fix" the engine |
| `git checkout -B dev` refuses or shows local changes on a node | stop — someone's work is on that node. Do not discard it |

## Facts you should not have to look up

- **Pin** `spark-ds41f-1209` → `dd884172`; image `spark-ds41f:1209`; six labels (step 5).
- **Deployment branch for this run is `dev`.** Both `deployment.branch` and `DEPLOY_BRANCH` say so;
  the flip-back commit returns them to `main` before promotion. The branch is a deploy gate, not a
  serve input — it appears in no rendered launch.
- **What changed vs 1120/1126:** the engine is canonical vLLM + a `spark_ds41` wheel; our sparknet
  parking patch (S1) retired into the release lock (`sparknet patch_count 2`); the allocator
  override, narrowed cpuset and `SPARKNET_ROCE_WFE*` are gone; the container cpuset is now
  `0-9,15-19` (the recipe pins NCCL proxies to cores 0–4).
- **The shape is still unqualified** (no upstream benchmark for `tp4-ring-4k`):
  `--unqualified-shape` stays, and promoting our own bench run is a separate change.
- **Site layer** is four patches (O1 node map, O2 scoped git checks, O3 `profile_committed` path,
  O4 committed `site.json`); `config/cluster.json` carries 32 leaf-value differences, each with a
  verdict in the README's divergence table.
- **Upstream docs caveat:** the vendored `upstream/docs/setup.md` is the **tag's** copy and lacks
  the post-tag upgrade section (§9) and two corrected shape rows. Steps 3–7 above are the upgrade
  procedure for this lane; do not treat the vendored copy as the guide.
- **Known open issues at this pin** (README has the table): #1391 KV padding, #1388/#1389
  quarantine crash, #1384 thinking budget, #1387 json_schema on the ring, #1386 60-seq overrun
  (out of scope), #1366 quality probe, #1036 XID 43, #1356 prompt-logprobs.

## Report

Leave the lane **serving on `dev`** if every gate passed; otherwise leave it stopped and the
cluster as you found it (containers removed, `main` untouched). Report, in this order:

1. the `dev` commit you deployed, and the six image labels;
2. each step's exit outcome (switch/stop/prepare/check/image/sync/start) and the wall time;
3. the startup KV line verbatim, and MemAvailable before/during/after the 993K prefill;
4. gates G1–G14 pass/fail with the numbers;
5. anything that did not match this handoff, with the log lines;
6. the two A/Bs' numbers if you ran them;
7. an explicit statement of whether you stopped before §10 (the flip-back/promotion) — you should
   have, unless the owner told you the promotion was done.

The owner turns that into the `research.md` entry, does the flip-back and promotion, and asks for
§10's node-side re-sync.
