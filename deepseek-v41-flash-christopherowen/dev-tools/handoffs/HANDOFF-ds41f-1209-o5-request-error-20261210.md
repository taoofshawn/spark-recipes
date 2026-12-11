# HANDOFF — O5: carry upstream PR #1389 (the #1388 quarantine fix) and validate it on `dev`

**Why:** the running lane is exposed. `spark_ds41/scheduler/mixin.py:665` stores a bare `str` in
`grammar_compile_error_reqs`, vLLM types that dict as `RequestError`, and when a request is flagged
`SinkOutcome.CORRUPTED` the APIServer's msgspec decode rejects the string, `AsyncLLM.output_handler`
dies and **rank 0 exits** — every in-flight request fails and the engine is down until it is
restarted. Confirmed on the released tag by upstream's own lab and several sites. Upstream's fix
exists only as an **unmerged PR (#1389)**; `main` carries no `packages/` change, so re-pinning would
not fix it. Verified in the live container 2026-12-10: the image label is `f35e4da7…`, the
assignment is the bare f-string, and `RequestError` appears 0 times in that file.

**What this handoff does, in order:** applies PR #1389 verbatim as site patch **O5**, re-derives the
`spark_ds41` tree label on a node, pins it in the lock and the site config, rebuilds the image under
a **new tag**, proves the fix with a CPU-only before/after test, then restarts the lane onto it —
all on `dev`. No promotion.

## Facts you need up front

| | |
|---|---|
| image now | `spark-ds41f:1209` (release, unpatched) — **keep it, it is the rollback** |
| image to build | **`spark-ds41f:1209-o5`** |
| `spark_ds41` label now | `f35e4da7cb03e8f4cd4a380158e8f59683e690ce457749a68bd2821cf79e4910` |
| lock field to re-pin | `upstreams.lock.json` → `sources.spark_ds41.expected_tree` (the **only** lock field that changes; the manifest `2026-12-09-…-source.json` has no `spark_ds41` entry, and doctor does not check this tree — `build check`/`build image` compare the built image's labels with the config) |
| config to update | `config/cluster.json`: `container.image` and `container.expected_labels["local.spark-ds41f.spark_ds41.tree"]`; `site/lane.env`: `IMAGE` and `EXPECTED_LABELS` |
| allowed | commits on `dev` from the workstation; on the nodes `git pull`, `bin/spark build …`, `./bin/stop.sh`, `./bin/start.sh`, and **CPU-only `docker run --rm` of the image for the test** (no `--gpus`) |
| not allowed | `--gpus` containers, touching `spark-ds41f` by hand, `--change-shape`, editing tracked files on a node, `prompt_logprobs`/`echo`+`logprobs` (#1356/#1394), any promotion |

## Phase 0 — apply the patch (workstation, `dev`; no cluster impact)

PR #1389 is two hunks. Apply them verbatim and credit the PR in the commit message.

**1. `packages/spark_ds41/spark_ds41/scheduler/mixin.py`** — in `_quarantine_corrupted_sink_outputs`,
after the early `if not corrupted_ids: return`, add the import, and wrap the error:

```python
        from vllm.outputs import RequestError
```
```python
            self.grammar_compile_error_reqs[req_id] = RequestError(
                code="numerical_corruption",
                message=(
                    f"Numerical corruption (NaN/Inf or runaway residual {ev.value:g} "
                    f"at row {ev.value_row}) detected during generation."
                ),
                retryable=True,
            )
```
(the second block replaces the f-string assignment it currently has).

**2. `packages/spark_ds41/tests/v1/worker/test_blast_radius.py`** — in
`test_scheduler_mixin_isolates_corrupted_request_from_healthy_peers`, after
`assert r0.sink_provisional == 11 and r2.sink_provisional == 33`, append the assertions and
msgspec round-trip from the PR (`isinstance(req_err, RequestError)`, `code == "numerical_corruption"`,
`retryable is True`, `"2.14748e+09" in req_err.message`, encode/decode `EngineCoreOutputs`).

Commit as `dsv41: O5 - carry PR #1389 (quarantine wraps RequestError)` with the PR URL, then:
- `upstream/VENDORED-AT.md`: add **O5** to the site-patch table (file, change, why: the quarantine
  path otherwise kills the APIServer; re-apply = re-apply PR #1389 until a tag carries it), and
  update the identity counts: **1,082 byte-identical** (was 1,084), **5 edited upstream files**
  (was 3), and the "only the intended files differ" expectation in §"Verify a re-vendor".
- `research.md`: a 2026-12-10 entry (why O5, the evidence it is not active, the validation plan, and
  that it retires at the next re-pin that carries the upstream fix).
- Push `dev`.

## Phase 1 — derive the new tree label on a node (no build)

On the head, after `git -C ~/code/spark-recipes pull --ff-only`:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
python3 - <<'PY'
import sys; sys.path.insert(0, ".")
from pathlib import Path
from spark_ds41f.build import tree_digest
print(tree_digest(Path("packages/spark_ds41")))
PY
```

It must be a **new** 64-hex value (not `f35e4da7…` — if it still is, the pull did not carry the
patch). Derive it on Linux: `tree_digest` hashes `str(relative)`, so Windows separators would give a
different value.

## Phase 2 — pin the label and the tag (workstation, `dev`)

1. `upstreams.lock.json` → `sources.spark_ds41.expected_tree` = the derived value. Leave the sibling
   `tree_digest` field alone (release provenance, not read by the build).
2. `config/cluster.json` → `container.image: "spark-ds41f:1209-o5"` and
   `container.expected_labels["local.spark-ds41f.spark_ds41.tree"]` = the derived value.
3. `site/lane.env` → `IMAGE="spark-ds41f:1209-o5"` and the `spark_ds41.tree=` value in
   `EXPECTED_LABELS`.
4. Commit (`dsv41: O5 - pin the spark_ds41 tree and build spark-ds41f:1209-o5`), push.

Then on **all four nodes**: `git -C ~/code/spark-recipes pull --ff-only`, and on the head:

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen/upstream
git -C ~/code/spark-recipes status --porcelain     # clean
python3 bin/spark build prepare                    # must NOT rewrite upstreams.lock.json
git -C ~/code/spark-recipes status --porcelain     # still clean; a modified lock means the derived value was wrong — stop
python3 bin/spark doctor                           # configuration OK
```

## Phase 3 — prove the fix, then build and restart

**A/B the fix with the old image first** (CPU-only, lane stays up):

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
T=upstream/packages/spark_ds41/tests
docker run --rm -v "$PWD/$T:/tests:ro" --entrypoint python3 spark-ds41f:1209 \
  -m pytest /tests/v1/worker/test_blast_radius.py -k isolates_corrupted -q -p no:cacheprovider
# EXPECT FAIL on the unpatched image: the stored error is a str, so isinstance(..., RequestError) fails.
# De-risked 2026-12-10 against the release image: `1 failed, 5 deselected … in 4.96s`, and the source
# probe below printed False. (The `-p no:cacheprovider` only silences read-only-mount cache warnings.)
```

Mount only `tests/` — mounting the package would shadow the installed one. Then build:

```bash
cd upstream
python3 bin/spark --cluster-config config/cluster.json build check
python3 bin/spark --cluster-config config/cluster.json build image --apply    # ~10 min; rebuilds the spark_ds41 wheel
docker image inspect spark-ds41f:1209-o5 --format '{{json .Config.Labels}}' | python3 -m json.tool
# the six labels must equal site/lane.env EXPECTED_LABELS, spark_ds41.tree = the Phase 1 value
```

Re-run the same test against the **new** image — it must **pass**:

```bash
docker run --rm -v "$PWD/packages/spark_ds41/tests:/tests:ro" --entrypoint python3 spark-ds41f:1209-o5 \
  -m pytest /tests/v1/worker/test_blast_radius.py -k isolates_corrupted -q -p no:cacheprovider   # EXPECT PASS
```

A belt-and-braces check that needs no pytest:

```bash
for tag in spark-ds41f:1209 spark-ds41f:1209-o5; do
  docker run --rm --entrypoint python3 "$tag" -c "import inspect, spark_ds41.scheduler.mixin as m; \
print('$tag', 'RequestError' in inspect.getsource(m.SparkSchedulerMixin._quarantine_corrupted_sink_outputs))"
done   # expect False, then True
```

Then bring the lane onto it (this is the only lane-down part, ~5 min warm):

```bash
cd ~/code/spark-recipes/deepseek-v41-flash-christopherowen
./bin/stop.sh                                  # captures logs, removes containers
cd upstream && python3 bin/spark --cluster-config config/cluster.json cluster sync --apply
cd .. && ./bin/start.sh
docker logs spark-ds41f 2>&1 | grep "GPU KV cache size" | tail -1    # expect 12,032,860 / 11.48x
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8000/v1/models   # 200
```

Spot gates on the new image (the full A1–A11 set was run on the same code, and O5 touches only the
quarantine path): identity + `max_model_len`, one prose chat, one forced tool call, one ~200-token
emoji/CJK probe, and the four-node error sweep (`Traceback|EngineDeadError|msgspec.ValidationError`,
`journalctl -k | grep -Ei "xid (13|43|79|119)"`) — all must be 0.

## Phase 4 — report

`dev-tools/handoffs/REPORT-ds41f-1209-o5-20261210.md` on `dev`: the patch applied and its commit, the
derived tree value, the A/B test output for both images (fail then pass), the six labels, the restart
(ready time, KV line, health), the spot-gate results, and anything that did not match this handoff.
State explicitly that the lane is serving `spark-ds41f:1209-o5` on `dev` and that nothing was
promoted.

## Rollback (any point)

The old image was never overwritten. On the workstation, `git revert` the two O5 commits (patch +
pin) and push; on the nodes `git pull`, `./bin/stop.sh`, `cluster sync --apply`, `./bin/start.sh` —
the config points back at `spark-ds41f:1209`. Do it on all four nodes; mixed image state is invalid.

## Failure table

| symptom | action |
|---|---|
| the old image's test **passes** | the mount or the selection is wrong (`-k isolates_corrupted`, tests mounted, `--entrypoint python3`); the unpatched code must fail that assertion |
| `build prepare` rewrites `upstreams.lock.json` | the derived `expected_tree` does not match the tree — re-derive (Phase 1) on the *pulled* tree and re-pin; do not commit a rewritten lock |
| `build check`/`build image` reports a `spark_ds41.tree` label mismatch | the config label and the built tree disagree — compare `docker image inspect` against the gate value |
| `cluster sync` refuses | the tree is dirty on a node or the commit is not on `origin/dev`; `git status`, `git log -1` |
| restart's KV line is not 12,032,860 / 11.48× | stop; the new image changed serving behaviour it should not have — roll back and report with the log |
| a request returns `numerical_corruption` | **that is the fix working**: the corrupted request failed instead of the engine. Record the client/request and retry it; the engine stays up |
| `msgspec.ValidationError … got str` still appears in the head log | the patch is not in the running image — check the image tag the container runs (`docker ps`) and the `RequestError` probe above |
