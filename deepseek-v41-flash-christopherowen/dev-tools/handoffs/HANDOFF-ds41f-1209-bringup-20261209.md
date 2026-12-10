# HANDOFF — bring `deepseek-v41-flash-christopherowen` up on `spark-ds41f-1209`

**Execute this on the sparks.** It is written for an agent that has no context beyond this file
and the repository: everything needed is here or named here. The recipe change it exercises is
already committed and pushed; **nothing on the cluster has been built, synced or booted yet.**

| | |
|---|---|
| repo (on each node) | `~/code/spark-recipes` (this repository) |
| recipe | `deepseek-v41-flash-christopherowen` |
| branch the nodes deploy | **`main`** (`deployment.branch` and `site/lane.env` `DEPLOY_BRANCH`); `dev` is where the work was committed |
| pin | `spark-ds41f-1209` → `dd884172`; image `spark-ds41f:1209` |
| head node | `spark-0f0b` (10.69.43.170); workers `spark-6d14`/`-6d90`/`-6d24` (.171/.172/.173) |
| currently serving | `spark-ds41f:1120` (one container `spark-ds41f` per node, started 2026-11-29) — this handoff replaces it |
| served names | backend `deepseek-v41-flash` on `:8000`; stable client name `spark-llm` on `:4000` through the `model-name-proxy` container (do not touch it) |
| shape | `tp4-ring-4k` — 1M context, 16 seqs, 8,192 batched, 10.5 GiB KV, stock 4 KiB pages, no memory saver |
| estimated wall time | 2.5–4 h, dominated by the first image build (~30–60 min) and the first boot's kernel compile (up to 45 min) |

## 0. Read this first

1. `deepseek-v41-flash-christopherowen/README.md` — the ops doc: start/stop, the divergence table,
   the issue list `1209` arrived with, and the failure table.
2. `deepseek-v41-flash-christopherowen/research.md` — the 2026-12-09 entries: what the re-vendor
   changed, the decisions taken, and the expected numbers below.
3. `deepseek-v41-flash-christopherowen/upstream/VENDORED-AT.md` — the pin, the four site patches,
   and how to verify the tree. **If a site patch is missing, errors appear far from their cause.**

**Rules that are not negotiable:**

- **Do not push `main`.** The owner promotes `dev` → `main`. If the nodes' `main` does not yet
  carry the re-vendor (step 1 says how to check), **stop and report**.
- **Only `./bin/start.sh` and `./bin/stop.sh`.** Never `upstream/bin/spark ... --apply` by hand,
  never `--change-shape`, never a one-rank launch, never `docker run`.
- **One lane at a time.** `bin/start.sh` enforces it (fail-closed). If it refuses, read the message
  and stop; do not work around it.
- **Do not edit files on the nodes.** No `sed -i`, no `scp`, no heredocs into tracked paths.
  Recipe changes flow `dev` → `main` → `git pull`. Anything you must remember goes in your report.
- **Stopping removes containers.** `bin/stop.sh` captures each node's engine log into `logs/`
  first, then removes the containers. Do not skip it, and do not `docker rm` by hand.
- **Do not benchmark cold.** The engine JIT-compiles on first boot; a bench before ~30 min of
  serving reads ~30 % slow. The gates below are correctness, not performance.
- If a gate fails: **capture logs first** (the engine log exists only in the container), then
  report. Rollback is at the end.

## 1. Preconditions (10 min)

Run on `spark-0f0b`, from `~/code/spark-recipes`.

```bash
git fetch origin
git log -1 --oneline origin/main                      # expect: the 1209 re-vendor commit
git -C deepseek-v41-flash-christopherowen log -1 --oneline
grep -E '^(PIN|PIN_TAG|IMAGE|SHAPE)=' deepseek-v41-flash-christopherowen/site/lane.env
# expect PIN=dd884172, PIN_TAG=spark-ds41f-1209, IMAGE=spark-ds41f:1209, SHAPE=tp4-ring-4k
```

If `origin/main` has no commit touching `upstream/config/cluster.json` with
`spark-ds41f:1209`, the promotion has not happened: **stop and report** (do not merge, do not
promote).

Then, on **every node**:

```bash
uname -r; getconf PAGESIZE                                   # 6.17.0-1032-nvidia / 4096 on all four
git -C ~/code/spark-recipes status --porcelain               # empty (clean tracked worktree)
git -C ~/code/spark-recipes rev-parse --abbrev-ref HEAD      # main
free -g | sed -n 2p                                          # record MemAvailable
df -h ~/code/spark-recipes | tail -1                         # build host needs ≳64 GiB free
docker version --format '{{.Server.Version}}'; docker buildx version
ls -d ~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/1bae0e10*
```

All four nodes must report the **same kernel and page size** — `cluster start` now refuses mixed
kernels (`kernel_agreement_problems`). The model snapshot must exist on all four (no download
needed; the weights are unchanged from 1126).

Call the cluster yours before doing anything heavy: read `~/spark-hold.json` on the head and, if
another agent holds the cluster, write `~/spark-request.json` and wait. (Upstream's own policy;
this repo runs one lane, so a foreign holder is an anomaly worth reporting.)

## 2. Bring `main` to every node (5 min)

On the head, then on each worker (or let `cluster sync` do it in step 6 — but the build needs the
tree on the head, so pull there first):

```bash
cd ~/code/spark-recipes && git pull --ff-only
git log -1 --oneline     # must be the 1209 re-vendor commit
```

Do this **before** stopping: `bin/stop.sh` reads the checked-out `config/cluster.json`, and it
should already be the 1209 one when you stop.

## 3. Stop the running 1120 lane (5–10 min)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh                 # saves logs/<stamp>-<node>-spark-ds41f.log, stops + removes all four containers
docker ps -a --filter name=spark-ds41f     # empty on every node afterwards
```

Upstream's `cluster stop` refuses only when the running engine spans a *different number of
nodes* than the profile; ours spans four and the profile covers four, so it proceeds. The
container name is unchanged across releases.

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

Requires **≥64 GiB MemAvailable** and network access (git sources + a hash-locked CUDA/wheel set).
It is resumable; if it stops on a fetch, fix the network and re-run.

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
`{checkout}/cache` mount sources. It refuses a commit that is not published on `origin/main` —
that is the check that fails if step 1 was wrong.

Verify on every node afterwards:

```bash
git -C ~/code/spark-recipes rev-parse HEAD      # all four identical
docker image inspect spark-ds41f:1209 --format '{{.Id}}'   # identical on all four
```

## 7. First start (up to 45 min for the kernel compile)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/start.sh --dry-run
# expect: "site agrees: shape tp4-ring-4k, container spark-ds41f, image spark-ds41f:1209, branch main"
# and the exact cluster-start command with --apply --replace --unqualified-shape

./bin/start.sh
```

`bin/start.sh` runs the guard, asserts site agreement, then `cluster start --apply --replace
--unqualified-shape`: defragment host memory (1209 sweeps 2 MiB hugepages first — a few minutes
on some boots), arm the 5 GiB startup memory guard, launch workers 1–3 then rank 0, wait for
`/v1/models`, switch to the 3 GiB steady guard. It prints a `still starting after Nm` line with
the head rank's last log line every 60 s.

**Do not start a second one while the first is compiling.** If `/v1/models` does not answer
within 3,600 s, the start fails and prints why; capture the head's log (`docker logs --tail 300
spark-ds41f`) before retrying.

**Record these from the head's log** (they are gates, not trivia):

| line | expected |
|---|---|
| `GPU KV cache size: … tokens, Maximum concurrency …` | **≈11,010,048 tokens, ≈10.50x** (`43,008 blocks × 256 tokens` at 262,144 B/block). If it says ≈12,667,392 (12.08x), the `copy_drafts_max_drafts` padding (issue #1391) is not present — also fine, but write down which one you saw |
| `Copy drafts widen the CUDA-graph capture range from … to …` | present; our ladder ends at 96 rows (16 seqs × (1+5 drafts)) |
| NCCL init | 4 ranks, channel lines only with `NCCL_DEBUG=INFO` (not set, so silence is normal) |
| allocator | **no** `expandable_segments` warning; the env carries `PYTORCH_CUDA_ALLOC_CONF=garbage_collection_threshold:0.6` |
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
| G11 | prompt-logprobs | `prompt_logprobs` and `echo`+`logprobs` requests are **not** sent to a live ring (#1356); if you must test the 400 path, do it with the lane idle and expect it to be unsupported policy, not a feature test |
| G12 | guard | a start attempt from another recipe's `bin/start.sh` (dry-run is enough) refuses while this lane serves |
| G13 | teardown idempotence | `./bin/stop.sh` then `./bin/start.sh` once more succeeds within ~10 min warm; containers are removed by the stop, not left behind |
| G14 | corruption watch | grep all four logs for `msgspec.ValidationError`, `AsyncLLM output_handler failed`, `Xid 13`, `Xid 43` — any hit is a reportable event (see failure table) |

If the cluster dies during a gate: `./bin/stop.sh` captures logs and removes containers; then
`./bin/start.sh`. Report which gate, the log lines, and whether it repeated.

## 9. Two follow-up A/Bs (only after every gate passes)

Record both in `research.md` on `dev` (a `### 2026-12-?? — …` entry) and, if they run on the
lanes, as receipts under `site/bench/`. Do not change the shipped config without both numbers.

1. **Copy-draft depth (issue #1391).** Default 31 (KV blocks padded to 262,144 B).
   Candidate: `shapes.tp4-ring-4k.speculative.copy_drafts_max_drafts = 30` in
   `upstream/config/cluster.json` (32-row ring → 227,840 B blocks, ≈12,667,392 tokens in the same
   pool; an external four-node site booted 30 clean on 1209, issue #1386 comment). One variable:
   the same shape, two boots, the startup KV line plus one decode grid and one c1/c8 pair.
2. **Structured-output cost (issue #1387).** One `json_schema` request and one plain request of
   the same prompt length, same concurrency, three repeats; record TTFT and throughput. This
   quantifies the Wi-Fi control-plane penalty before anyone complains about it.

## Rollback (any point)

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh                       # capture logs, remove containers (every node)
# on every node, including the head: put the checkout back on the 1126 vendor commit
git -C ~/code/spark-recipes fetch origin
git -C ~/code/spark-recipes checkout <previous-main-commit>   # the commit `main` was at before the promotion
./bin/start.sh                      # serves spark-ds41f:1120 again
```

The `spark-ds41f:1120` image is still on every node (the new build never overwrites a tag), and
the previous `main` commit is recorded in the promotion commit's `Promotion-Base:` trailer. Do
the rollback on **all four nodes** — mixed rank state is invalid.

## Failure table

| symptom | action |
|---|---|
| `build prepare` reports a missing patch or a patch-head/tree mismatch | stop; the vendored closure is wrong (do not hand-copy patches). Report the source and the value it printed |
| `build image` refuses: memory | `free -g`; the build needs ≥64 GiB MemAvailable. Stop anything else, retry |
| `cluster sync`: "the deployed commit does not carry it" | the O3 site patch is missing from `spark_ds41f/cluster.py` (see `VENDORED-AT.md`). Stop and report |
| `cluster start`: "no release benchmark qualifies this shape" | expected — the shape is unqualified. `bin/start.sh` already passes `--unqualified-shape`; a bare `bin/spark` call without it will refuse |
| `cluster start`: "the nodes run different kernels" | boot every node into `6.17.0-1032-nvidia`; do not start mixed |
| `cluster start` (no `--replace`): "container already exists" | expected after a stop that kept containers; `bin/start.sh` passes `--replace`. Never remove by hand |
| `Permission denied` running `bin/spark` or `scripts/*` | the tree's modes were lost (100644). `git ls-files -s deepseek-v41-flash-christopherowen/upstream | grep -c 100755` must be **130**. Stop and report — do not chmod on the node |
| head log: `msgspec.ValidationError: Expected object \| null, got str` + `AsyncLLM output_handler failed` | issue #1388: a corrupt request's quarantine crashed the APIServer. Capture the four logs, `./bin/stop.sh`, `./bin/start.sh`, report the trigger request if known |
| `Xid 13`/`Xid 43` in the kernel log | issues #1036/#1386. Capture `dmesg`, the four engine logs and the shape's seq count. At 16 seqs this should not happen; report immediately |
| engine never reaches `/v1/models` (3,600 s timeout) | capture `docker logs --tail 500 spark-ds41f` on the head and the `logs/` from the failed start; report. Do not retry blindly more than once |
| a gate's quality answer differs from G8 | report the request, the full reasoning and the answer; do not "fix" the engine |

## Facts you should not have to look up

- **Pin** `spark-ds41f-1209` → `dd884172`; image `spark-ds41f:1209`; six labels (see step 5).
- **What changed vs 1120/1126:** the engine is canonical vLLM + a `spark_ds41` wheel; our sparknet
  parking patch (S1) retired into the release lock (`sparknet patch_count 2`); allocator override,
  narrowed cpuset and `SPARKNET_ROCE_WFE*` are gone; the container cpuset is now `0-9,15-19`
  (the recipe pins NCCL proxies to cores 0–4).
- **The shape is still unqualified** (no upstream benchmark for `tp4-ring-4k`): `--unqualified-shape`
  stays, and a promotion of our own bench run is a separate change.
- **Site layer** is four patches (O1 node map, O2 scoped git checks, O3 `profile_committed` path,
  O4 committed `site.json`); `config/cluster.json` carries 32 leaf-value differences, each with a
  verdict in the README's divergence table.
- **Upstream docs caveat:** the vendored `upstream/docs/setup.md` is the **tag's** copy and lacks
  the post-tag upgrade section (§9) and two corrected shape rows. The upgrade procedure is
  summarised in steps 3–6 above; do not treat the vendored copy as the upgrade guide.
- **Known open issues at this pin** (README has the table): #1391 KV padding, #1388/#1389
  quarantine crash, #1384 thinking budget, #1387 json_schema on the ring, #1386 60-seq overrun
  (out of scope), #1366 quality probe, #1036 XID 43, #1356 prompt-logprobs.

## Report

Leave the lane **serving** if every gate passed; otherwise leave it stopped and the cluster as
you found it. Then report, in this order:

1. the commit `main` was at, and the six image labels;
2. each step's exit outcome (prepare/check/image/sync/start) and the wall time;
3. the startup KV line verbatim, and MemAvailable before/during/after the 993K prefill;
4. gates G1–G14 pass/fail with the numbers;
5. anything that did not match this handoff, with the log lines;
6. the two A/Bs' numbers if you ran them.

The owner turns that into the `research.md` entry and, if the lane is good, a promotion note.
