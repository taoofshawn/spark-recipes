---
name: update-recipe
description: >-
  Use when reviewing a recipe in the spark-recipes repo against its upstream sources for
  updates, fixes, or improvements — checking the NVIDIA forum, upstream GitHub repos, HF
  model revisions, and other sources — then committing and pushing on the working branch.
  Triggers: "review recipe <name> for updates", "check <recipe> upstream", "is there a
  new fix for <model>", "update <recipe> from upstream", "latest commits for <recipe>".
  Does NOT bring the recipe up on the sparks (that is bring-up-spark-recipe).
---

# Recipe Update (4x-switchless lanes)

Research pass → evaluate → commit → push for the target recipe(s) on the 4-node
switchless ring. Find anything new in the upstream sources, decide what's worth adopting
on THIS cluster, and land it on the working branch — while NEVER touching the running
cluster.

## Target selection

Resolve targets before researching:

- **A recipe is mentioned** → update only that recipe. Match the mentioned name against
  the non-archived recipe directories. If the name does not exist or is archived, stop
  and report it; never silently substitute another recipe.
- **No recipe is mentioned** → update **all non-archived recipes**.

A recipe is a top-level directory containing `upstream/VENDORED-AT.md`. Anything under
`.archived/` is archived and never a target; support directories (`.agents/`,
`.research/`, `dev-tools/`, `model-name-proxy/`) are not recipes. Re-derive the set from
the current tree on every run rather than relying on a hard-coded count.

Currently only `deepseek-v41-flash-christopherowen` is non-archived. The other three 4x
lanes are archived under `.archived/2026-12-archive/` on `dev`; do not update them.

## Scope boundary

This skill researches, evaluates, commits, and PUSHES recipe changes on `dev`. It does
NOT bring the recipe up on the sparks, restart containers, or verify a live endpoint —
that is `bring-up-spark-recipe`. Do not cross over: stop at "pushed" on the working
branch. Promotion to `main` is separate (`dev-tools/promote-to-prod.sh`, owner-run).

## Active recipe and upstream

| recipe | upstream | pin (verify at review time) |
|---|---|---|
| `deepseek-v41-flash-christopherowen` | `github.com/christopherowen/spark-ds41f` (vendored — read its `upstream/VENDORED-AT.md` for the pin and site edits to re-apply) | `spark-ds41f-1221` |

Checkpoint: `deepseek-ai/DeepSeek-V4.1-Flash-1214` (pinned `8108c1f4`). Check HF
`lastModified`/siblings for new revisions. When another recipe is un-archived, add its
row from its own `VENDORED-AT.md`; target selection still comes from the live tree.

## Review loop

Do this for every target selected above.

1. **Snapshot current state:** `git log --oneline -8` on `dev`; the recipe's
   `upstream/VENDORED-AT.md` (pin + site-mods list); the latest entries and live open
   items in its `research.md` (tracked sources, last-review date, pending receipts).
2. **Forum pass:** read the tracked threads named in the recipe's `research.md` until
   posts are older than its last review, and run the recipe-relevant general sweep for
   new topics and searches since that review. Recipe-relevant info routinely lands in
   threads whose titles never mention the model.
3. **GitHub pass:** `git ls-remote` + tags, releases, and commit lists for the upstream;
   open PRs/issues via the API. Diff anything touching transport, scheduler, launcher,
   or the serving profile. Classify changes against the recipe's `VENDORED-AT.md`
   site-mods list (site paths, SHA re-pins, gid checker, netplan — re-apply on refresh).
4. **Image/checkpoint pass:** every lane builds locally — no Docker Hub tracking. Check
   the image names in the recipe's `README.md`/`research.md`, the upstream pin, and the
   HF checkpoint revision from its live state.
5. **Evaluate before adopting.** Every candidate must (a) apply to our pinned
   image/revision, (b) not contradict the lane's validated invariants (read its
   `README.md`/`research.md`: start order, port 8000, offline serving, KV pins, fabric
   contract), (c) be backed by a measured claim, not "in theory". Reject casual changes
   to fragile knobs (KV_BYTES/GPU_UTIL/max_num_seqs/batched-tokens and similar are
   per-lane, tuned, and not transferable). Record rejections with reasons in
   `research.md` — rejections are knowledge.
6. **Adopt surgically:** recipe-level changes go in the recipe dir / its site layer
   (never inside vendored `upstream/` except as documented VENDORED-AT site mods).
7. **Document:** dated changelog entry in the target recipe's `research.md` (what
   changed, measured before/after, gotchas). README = active ops content only.

## Branch conventions

Work lands on `dev` (via a topic branch when following the repo's branch rules). Never
commit to `main` directly; `main` is prod and advances only through the owner-run
filtered promotion. Skills, research, receipts, and the rest of the dev-only tree are
never promoted. Changes reach the nodes only after promotion and git pull.
