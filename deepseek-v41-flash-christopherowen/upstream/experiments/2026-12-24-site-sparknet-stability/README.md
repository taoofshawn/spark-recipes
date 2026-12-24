# Site SparkNet stability patches (temporary, on spark-ds41f-1221)

Temporary site adoption of the three SparkNet fixes that upstream closed issue
[#1490](https://github.com/christopherowen/spark-ds41f/issues/1490) with and shipped in the
`candidate-89` pre-release. They apply on the pinned `spark-ds41f-1221` SparkNet series
(`v0.9.4` + 0001..0005, `experiments/2026-12-18-tilelang-prefill/sparknet/`) and leave the rest
of the 1221 release untouched.

| patch | origin | why |
|---|---|---|
| 0006 | candidate-89 SparkNet 0006 (`a82b5c9e`) | `DirectMesh` ignored `SPARKNET_ROCE_TIMEOUT_MS` and used 10 s although our config says 60 s (dgx-spark-networking#15) |
| 0007 | candidate-89 SparkNet 0007 (`5d3e0bfe`) | with `SPARKNET_ROCE_HOST_WAKE=1` the ring4 relay slept on an untimed futex; a late rank's data was never forwarded to the opposite rank and the allgather timed out (dgx-spark-networking#16) |
| 0010 | candidate-89 SparkNet 0010 (`719f2734`) | after a DirectMesh operation failed, queued GPU waits never ended, so the step hung until EngineCore's shm_broadcast timeout instead of raising |

`0010` keeps upstream's C hunk and commit message; its two test hunks are omitted because they
depend on the skipped 0008/0009 tests. Upstream's 0008/0009/0011/0012 (split-gather overlap,
sliced send, routing-setting vote, switch cleanup) are not taken here.

This is a site-temporary adoption until a promoted upstream release carries the fixes. Remove
this folder and point the manifest back at `experiments/2026-12-18-tilelang-prefill/sparknet/series`
when re-vendoring to that release.
