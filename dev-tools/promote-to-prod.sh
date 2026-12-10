#!/usr/bin/env bash
# promote-to-prod.sh — filtered export of `dev` onto `main` (prod), git plumbing only.
#
# The whitelist is handoff §3. The tree is built in a TEMPORARY INDEX with
# `git read-tree` + index removals + `git write-tree`, so every byte and every mode comes
# from the object store. There is no filesystem copy anywhere in this script: `upstream/`
# carries `.gitattributes` `* -text` because a CRLF rewrite silently breaks `git am` of the
# 761-patch closure in `build prepare` (VENDORED-AT.md, "Byte identity and line endings").
#
# A promotion is a normal commit whose parent is `main`'s tip and whose tree is `dev`'s tree
# filtered through the whitelist. It is not a merge. `main` is never force-pushed.
#
# The script does not push. Pushing `main` is the owner's action.
#
# Usage:
#   dev-tools/promote-to-prod.sh [--dry-run] [--from <rev>] [--staging <branch>]
#   dev-tools/promote-to-prod.sh --check <rev>
#
#   --dry-run        build the commit, print everything, do NOT move the staging ref
#   --from <rev>     source revision (default: dev)
#   --staging <ref>  local branch that receives the commit (default: prod-staging)
#   --check <rev>    validate an existing prod revision: whitelist, modes, forbidden paths
#   --expect-modes N fail unless N files under upstream/{bin,scripts,host} are 100755
#                    (default 33 at the 1209 pin; 0 disables the assertion)
#
# Preconditions in build mode:
#   * tracked worktree/index clean (`git status --porcelain` empty)
#   * `main` == `origin/main` (fetch first; the script does not touch the network)
#   * `dev` == `origin/dev` unless --dry-run (a dry run is the pre-push review step)
#   * `main`'s tip is either the bootstrap base (first promotion) or a commit carrying a
#     `Promotion-Base:` trailer — i.e. main has not moved except by a previous promotion.
set -euo pipefail

cd "$(git rev-parse --show-toplevel)"

RECIPE=deepseek-v41-flash-christopherowen
BOOTSTRAP_BASE=8ddf90a            # origin/main before the dev/prod split (2026-12-06)

# --- whitelist (handoff §3 + the root .gitignore) -----------------------------------------
# Exact files, then whole directories. The root .gitignore is the one owner-approved
# addition to §3 (2026-12-06): prod is what the nodes pull into, and without it every node
# worktree shows untracked logs/, __pycache__/ and leftover retired-lane debris after the
# first pull. It is shipped verbatim from dev so later promotions do not churn it.
KEEP_EXACT=(
  ".gitignore"
  "AGENTS.md"
  "README.md"
  "$RECIPE/.gitattributes"
  "$RECIPE/README.md"
  "$RECIPE/site/FROM-ZERO.md"
  "$RECIPE/site/gate-gid-slot.sh"
  "$RECIPE/site/lane.env"
)
KEEP_DIRS=(
  "model-name-proxy"
  "$RECIPE/bin"
  "$RECIPE/site/fabric"
  "$RECIPE/upstream"
)
# Prod must never carry these. They are already outside the whitelist; this is a tripwire.
FORBIDDEN=(
  ".agents/*"
  ".archived/*"
  ".research/*"
  "$RECIPE/research.md"
  "$RECIPE/site/bench/*"
  "$RECIPE/dev-tools/*"
)

DRY_RUN=0
FROM_REV=dev
STAGING=prod-staging
CHECK_REV=
EXPECT_MODES=33

while (($#)); do
  case $1 in
    --dry-run) DRY_RUN=1 ;;
    --from) shift; FROM_REV=${1:?--from needs a revision} ;;
    --staging) shift; STAGING=${1:?--staging needs a ref} ;;
    --check) shift; CHECK_REV=${1:?--check needs a revision} ;;
    --expect-modes) shift; EXPECT_MODES=${1:?--expect-modes needs a number} ;;
    -h|--help) sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "promote-to-prod: unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

die() { echo "promote-to-prod: $*" >&2; exit 1; }

is_kept() {
  local p=$1 d f
  for d in "${KEEP_DIRS[@]}"; do [[ $p == "$d"/* ]] && return 0; done
  for f in "${KEEP_EXACT[@]}"; do [[ $p == "$f" ]] && return 0; done
  return 1
}

is_forbidden() {
  local p=$1 f
  for f in "${FORBIDDEN[@]}"; do [[ $p == $f ]] && return 0; done
  return 1
}

tree_files() { git ls-tree -r --name-only -z "$1" | tr '\0' '\n'; }

report() { # $1 = commit or tree
  local rev=$1 tree sha files bytes modes_r modes_up forbidden outside top
  tree=$(git rev-parse "$rev^{tree}")
  sha=$(git rev-parse "$rev")
  files=$(tree_files "$tree" | wc -l)
  bytes=$(git ls-tree -r -l "$tree" | awk '{s+=$4} END {printf "%d", s}')
  modes_up=$(git ls-tree -r "$tree" -- "$RECIPE/upstream/bin" "$RECIPE/upstream/scripts" "$RECIPE/upstream/host" | grep -c '^100755' || true)
  modes_r=$(git ls-tree -r "$tree" -- "$RECIPE" | grep -c '^100755' || true)
  forbidden=$(tree_files "$tree" | while IFS= read -r p; do is_forbidden "$p" && echo "$p"; done || true)
  outside=$(tree_files "$tree" | while IFS= read -r p; do is_kept "$p" || echo "$p"; done || true)
  top=$(tree_files "$tree" | cut -d/ -f1 | sort -u | tr '\n' ' ')

  echo "rev:              $sha"
  echo "tree:             $tree"
  echo "files:            $files   bytes: $bytes"
  echo "mode 100755:      upstream/{bin,scripts,host}=$modes_up  recipe-all=$modes_r"
  echo "top-level:        $top"
  echo "outside whitelist:"
  if [[ -n $outside ]]; then echo "$outside" | sed 's/^/  ! /'; else echo "  (none)"; fi
  echo "forbidden paths:"
  if [[ -n $forbidden ]]; then echo "$forbidden" | sed 's/^/  ! /'; else echo "  (none)"; fi
  [[ -z $outside && -z $forbidden ]]
}

if [[ -n $CHECK_REV ]]; then
  echo "== check $CHECK_REV against handoff §3 =="
  report "$CHECK_REV" || die "check failed: tree contains paths outside the whitelist or forbidden paths"
  echo "check: OK"
  exit 0
fi

# --- build-mode preconditions -------------------------------------------------------------
[[ -z $(git status --porcelain) ]] || die "worktree/index is not clean — commit or stash first"

base=$(git rev-parse main)
remote_base=$(git rev-parse origin/main)
[[ $base == "$remote_base" ]] || die "local main ($base) != origin/main ($remote_base) — fetch or reconcile first"

if [[ $base == "$BOOTSTRAP_BASE"* || $(git rev-parse --verify --quiet "$BOOTSTRAP_BASE^{commit}" || true) == "$base" ]]; then
  :
elif git log -1 --format=%B "$base" | grep -q '^Promotion-Base: '; then
  prev_dev=$(git log -1 --format=%B "$base" | sed -n 's/^Promotion-Dev: //p')
  :
else
  die "main moved since the last promotion: $base is not a promotion commit — investigate before promoting"
fi

src=$(git rev-parse --verify "$FROM_REV^{commit}")
src_tree=$(git rev-parse "$src^{tree}")

dev_local=$(git rev-parse --verify refs/heads/dev 2>/dev/null || true)
dev_remote=$(git rev-parse --verify refs/remotes/origin/dev 2>/dev/null || true)
if [[ $FROM_REV == dev && -n $dev_remote && $dev_local != "$dev_remote" ]]; then
  if ((DRY_RUN)); then
    echo "note: dev ($dev_local) != origin/dev ($dev_remote) — allowed for --dry-run only" >&2
  else
    die "dev ($dev_local) != origin/dev ($dev_remote) — push dev first"
  fi
fi

# --- build the filtered tree in a temporary index -----------------------------------------
tmpidx=$(mktemp -u "${TMPDIR:-/tmp}/promote-index.XXXXXX")
msgfile=$(mktemp -u "${TMPDIR:-/tmp}/promote-msg.XXXXXX")
cleanup() { rm -f "$tmpidx" "$msgfile"; }
trap cleanup EXIT

GIT_INDEX_FILE=$tmpidx git read-tree "$src_tree"
kept=0 dropped=0
: >"${TMPDIR:-/tmp}/promote-drops.$$"
while IFS= read -r -d '' p; do
  if is_kept "$p"; then
    kept=$((kept + 1))
  else
    printf '0 0000000000000000000000000000000000000000\t%s\0' "$p" >>"${TMPDIR:-/tmp}/promote-drops.$$"
    dropped=$((dropped + 1))
  fi
done < <(GIT_INDEX_FILE=$tmpidx git ls-files -z)
GIT_INDEX_FILE=$tmpidx git update-index -z --index-info <"${TMPDIR:-/tmp}/promote-drops.$$"
rm -f "${TMPDIR:-/tmp}/promote-drops.$$"
new_tree=$(GIT_INDEX_FILE=$tmpidx git write-tree)

[[ $kept -gt 0 ]] || die "filter kept no files — whitelist or source revision is wrong"

{
  echo "prod: filtered export of ${FROM_REV} (${kept} files, ${dropped} non-prod paths removed)"
  echo
  echo "Tree is ${FROM_REV}@${src:0:7} filtered through the promotion whitelist"
  echo "(handoff 2026-12-06 §3). No recipe content is changed by the promotion itself;"
  echo "byte and mode fidelity come from git read-tree/update-index, not a filesystem copy."
  echo
  echo "Promotion-Base: $base"
  echo "Promotion-Source: $FROM_REV"
  echo "Promotion-Source-Sha: $src"
  echo "Promotion-Dev: ${dev_local:-$src}"
} >"$msgfile"

new_commit=$(git commit-tree "$new_tree" -p "$base" -F "$msgfile")

echo "== promotion built (not pushed) =="
echo "parent:    $base"
echo "source:    $FROM_REV @ $src"
echo "kept/dropped: $kept / $dropped"
echo
report "$new_commit" || die "built tree violates the whitelist — refusing (this is a bug)"

echo
if ((EXPECT_MODES > 0)); then
  got=$(git ls-tree -r "$new_commit" -- "$RECIPE/upstream/bin" "$RECIPE/upstream/scripts" "$RECIPE/upstream/host" | grep -c '^100755' || true)
  if [[ $got -ne $EXPECT_MODES ]]; then
    die "mode check: expected $EXPECT_MODES files 100755 under $RECIPE/upstream/{bin,scripts,host}, found $got"
  fi
  echo "mode check: OK ($got x 100755)"
fi

# The deployment branch is `main` in prod. A validation window runs the nodes off `dev`
# (both `deployment.branch` and `DEPLOY_BRANCH` flipped); promoting that tree would leave every
# node requiring a `dev` checkout on `main`. Flip back before promoting.
if git show "$new_commit:$RECIPE/site/lane.env" | grep -qE '^DEPLOY_BRANCH="?dev"?$' \
   || git show "$new_commit:$RECIPE/upstream/config/cluster.json" | grep -qE '"branch": *"dev"'; then
  die "the tree deploys from 'dev' — commit the flip-back to main (site/lane.env DEPLOY_BRANCH and upstream/config/cluster.json deployment.branch) before promoting"
fi
echo "deployment branch: OK (main)"

echo
echo "== content delta vs source (whitelisted paths only; doc edits expected, recipe payload must be empty) =="
git diff --stat "$src" "$new_commit" -- "${KEEP_EXACT[@]}" "${KEEP_DIRS[@]}"
echo
echo "== diff --stat vs $base =="
git diff --stat "$base" "$new_commit" | tail -n 5
echo
if ((DRY_RUN)); then
  echo "dry run: nothing pushed, staging ref not moved. commit=$new_commit"
else
  git update-ref "refs/heads/$STAGING" "$new_commit"
  echo "staging ref $STAGING -> $new_commit"
  echo "next (owner): git push origin $new_commit:main"
fi
