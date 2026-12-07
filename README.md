# recipes for serving large models on a 4-node dgx spark switchless ring

One **active lane**, self-contained: its own fabric facts, netplan + committed netplan, host
bootstrap, `/etc` set, kernel/driver pins, preflight, from-zero runbook and
`bin/start.sh`/`bin/stop.sh`.

- `deepseek-v41-flash-christopherowen` — DeepSeek-V4.1-Flash-1017 (stock weights, zero weight
  modification) on vLLM `spark-ds41f`, TP4 across all four nodes, `tp4-ring-4k`, 1M context.
  Start/stop: `cd deepseek-v41-flash-christopherowen && ./bin/start.sh` (refuses while
  anything else serves — one lane at a time) and `./bin/stop.sh` (captures logs, then removes
  the lane's containers).

The three other 4x lanes (GLM-5.3-Flash FP8, GLM-5.3-Flash NVFP4, DeepSeek-V4.1-Flash
SGLang) are **archived** under `.archived/2026-12-archive/`, and the 2-node era under
`.archived/`. Their research, receipts and provenance stay on the `dev` branch; prod carries
none of it.

## branches

- `main` is **prod**: exactly what the four nodes pull and serve — the lane, its vendored
  `upstream/`, its ops docs and `model-name-proxy/`. It is produced only by a filtered
  promotion of `dev` (`dev-tools/promote-to-prod.sh`, dry-run first), never a merge and never
  a force-push; each prod commit names the `dev` commit it was cut from.
- `dev` is the working branch and the only place research, dated changelogs, gate receipts,
  handoffs, archived lanes and skills live. Everything lands here first, via a topic branch
  the owner merges.
- `deployment.branch` (recipe `upstream/config/cluster.json`) and `DEPLOY_BRANCH`
  (`site/lane.env`) are `main`. Do not change them: `cluster sync` requires the deployed
  commit to be published on `origin/main`.
- The **authoritative content contract** — the exact prod whitelist, what stays `dev`-only, and
  how a new path is added — is the `Branches` section of [`AGENTS.md`](AGENTS.md). It and the
  promotion tool's whitelist (`dev-tools/promote-to-prod.sh`, a `dev`-only path) must stay in
  sync; a promotion refuses any path outside the whitelist.

# links:
- [model-name proxy](model-name-proxy/README.md): one stable client-facing name (`spark-llm`)
  across engine changes — a deliberate repo-root exception.
- lane ops doc: [deepseek-v41-flash-christopherowen/README.md](deepseek-v41-flash-christopherowen/README.md)
  (start/stop, invariants, gates, and **the complete upstream-divergence table with keep/revert
  recommendations**, §"How this recipe differs from upstream") and
  [site/FROM-ZERO.md](deepseek-v41-flash-christopherowen/site/FROM-ZERO.md)
  (rebuild the lane from wiped nodes).
- [discussion forum](https://forums.developer.nvidia.com/c/accelerated-computing/dgx-spark-gb10/719): the source for most/all of this information
- [dgx spark hardware](https://marketplace.nvidia.com/en-us/developer/dgx-spark/)
- [connectx-7 cable](https://docs.nvidia.com/sync/latest/cluster-assistant.html#check-network-performance) : model `NJAAKK-N911`- interconnect 2 sparks

# tips

### copy large stuff between sparks
```bash
# get model dir
ls -al ~/.cache/huggingface/hub/ # get model dir
MODEL=models--Intel--GLM-5.3-Flash-W4A16-AutoRound

# rclone for fast data transfer (use cx7 link for transfer)
rclone sync  ~/.cache/huggingface/hub/$MODEL/ spark-6d14:.cache/huggingface/hub/$MODEL/ \
  --copy-links \
  --multi-thread-streams=64 \
  --transfers=32 \
  --checkers=32 \
  --progress \
  --exclude "*.incomplete"

# rsync to fix permissions
rsync -av --delete --exclude '*.incomplete' ~/.cache/huggingface/hub/$MODEL/ spark-6d14:~/.cache/huggingface/hub/$MODEL/
