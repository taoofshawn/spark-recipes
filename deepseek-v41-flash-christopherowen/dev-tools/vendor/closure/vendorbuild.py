"""Build the closure-only 1126 tree exactly as vendor.sh would, on this workstation."""
import json, posixpath, subprocess, sys, os, shutil
from pathlib import Path

REPO = Path("upstream.git")
OUT = Path("vendor-1126")
REV = "890f8654bb484cb4b5006f7e9c26d50cb60c3610"
LOCK = "releases/spark-ds41f-1126/upstreams.lock.json"

def git(*args, **kw):
    return subprocess.run(["git", *args], cwd=REPO, check=True, **kw)

def show(p):
    r = subprocess.run(["git", "show", f"{REV}:{p}"], cwd=REPO, capture_output=True)
    return None if r.returncode else r.stdout

# 1. closure
lock = json.loads(show(LOCK))
seeds = [s["patch_series"] for s in lock["sources"].values()
         if isinstance(s, dict) and s.get("patch_series")]
seen, files = set(), []
def walk(rel):
    if rel in seen: return
    seen.add(rel)
    text = show(rel)
    if text is None: sys.exit(f"missing series {rel}")
    files.append(rel)
    base = posixpath.dirname(rel)
    for line in text.decode().splitlines():
        e = line.strip()
        if not e or e.startswith("#"): continue
        if e.startswith("include "):
            walk(posixpath.normpath(posixpath.join(base, e.split(None,1)[1])))
        elif e.endswith(".patch"):
            p = posixpath.normpath(posixpath.join(base, e))
            if show(p) is None: sys.exit(f"missing patch {p}")
            files.append(p)
for s in seeds: walk(s)
closure = sorted(set(files))

# 2. whole trees
trees = ["config","docker","scripts","spark_ds41f","bin","releases","requirements","patches",
         "host/recovery","docs","experiments/2026-09-29-determinism",
         "manifests/sources","manifests/suites/2026-11-26-spark-ds41f-1126-tp4"]
# 3. root files
roots = ["upstreams.lock.json","pyproject.toml","LICENSE",".gitignore",".gitattributes",".dockerignore"]

wanted = set(closure) | set(roots)
for t in trees:
    out = subprocess.run(["git","ls-tree","-r","--name-only",f"{REV}:{t}"], cwd=REPO,
                         capture_output=True, check=True, text=True).stdout.split("\n")
    wanted |= {p for p in out if p}
for md in subprocess.run(["git","ls-tree","--name-only",f"{REV}:"], cwd=REPO,
                         capture_output=True, check=True, text=True).stdout.split("\n"):
    if md.endswith(".md"): wanted.add(md)

if OUT.exists(): shutil.rmtree(OUT)
OUT.mkdir(parents=True)
# 4. extract exact bytes via git archive of the wanted paths (single process per batch)
wanted = sorted(w for w in wanted if w)
missing = 0
manifest = subprocess.run(["git","ls-tree","-r","--name-only",REV], cwd=REPO,
                          capture_output=True, check=True, text=True).stdout.split("\n")
present = set(p for p in manifest if p)
wanted = [w for w in wanted if w in present or (missing := missing + 1) is None]
print("wanted", len(wanted), "missing-from-tree", missing)
