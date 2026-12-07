"""Materialise the 1126 vendored tree: exact upstream bytes + closure, no site layer yet."""
import json, posixpath, subprocess, shutil, sys
from pathlib import Path

REPO = Path("upstream.git"); OUT = Path("vendor-1126")
REV = "890f8654"
LOCK = "releases/spark-ds41f-1126/upstreams.lock.json"

def run(*a, **kw): return subprocess.run(list(a), cwd=REPO, check=True, capture_output=True, **kw)
def show(p):
    r = subprocess.run(["git","show",f"{REV}:{p}"], cwd=REPO, capture_output=True)
    return None if r.returncode else r.stdout

lock = json.loads(show(LOCK))
seeds = [s["patch_series"] for s in lock["sources"].values() if isinstance(s, dict) and s.get("patch_series")]
seen, files = set(), []
def walk(rel):
    if rel in seen: return
    seen.add(rel); t = show(rel)
    if t is None: sys.exit(f"missing series {rel}")
    files.append(rel); base = posixpath.dirname(rel)
    for line in t.decode().splitlines():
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

TREES = ["config","docker","scripts","spark_ds41f","bin","releases","requirements","patches",
         "host/recovery","docs","experiments/2026-09-29-determinism",
         "manifests/sources","manifests/suites/2026-11-26-spark-ds41f-1126-tp4"]
ROOTS = ["upstreams.lock.json","pyproject.toml","LICENSE",".gitignore",".gitattributes",".dockerignore"]

every = set(p for p in subprocess.run(["git","ls-tree","-r","--name-only",REV],cwd=REPO,
             capture_output=True,check=True,text=True).stdout.split("\n") if p)
wanted = set(closure) | set(ROOTS)
for t in TREES:
    for p in subprocess.run(["git","ls-tree","-r","--name-only",f"{REV}:{t}"],cwd=REPO,
               capture_output=True,check=True,text=True).stdout.split("\n"):
        if p: wanted.add(f"{t}/{p}")
wanted |= {p for p in every if "/" not in p and p.endswith(".md")}
wanted = sorted(p for p in wanted if p in every)

if OUT.exists(): shutil.rmtree(OUT)
OUT.mkdir(parents=True)
# one batched archive: git archive cannot filter by list on Windows, so stream blobs
process = subprocess.Popen(["git","-C",str(REPO),"cat-file","--batch"], stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE)
ok = 0
for p in wanted:
    process.stdin.write((f"{REV}:{p}\n").encode())
    process.stdin.flush()
    header = process.stdout.readline().split()
    size = int(header[2])
    data = process.stdout.read(size)
    process.stdout.read(1)  # trailing newline
    dest = OUT / p
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(data)
    ok += 1
process.stdin.close(); process.wait()
print(f"extracted {ok} files, {sum(f.stat().st_size for f in OUT.rglob('*') if f.is_file())/1e6:.1f} MB")
# modes
modes = subprocess.run(["git","ls-tree","-r",REV],cwd=REPO,capture_output=True,text=True,check=True).stdout
import re
for line in modes.splitlines():
    meta, _, path = line.partition("\t")
    if path in wanted and meta.startswith("100755"):
        print("exec:", path)
