import json, posixpath, subprocess, sys

REPO = "upstream.git"

def show(rev, p):
    r = subprocess.run(["git", "-C", REPO, "show", f"{rev}:{p}"], capture_output=True)
    return None if r.returncode else r.stdout

def closure(rev, lockpath):
    lock = json.loads(show(rev, lockpath))
    seeds = [s["patch_series"] for s in lock["sources"].values()
             if isinstance(s, dict) and s.get("patch_series")]
    seen, files = set(), []
    def walk(rel):
        if rel in seen: return
        seen.add(rel)
        text = show(rev, rel)
        if text is None: sys.exit(f"missing series {rel} @ {rev}")
        files.append(rel)
        base = posixpath.dirname(rel)
        for line in text.decode().splitlines():
            e = line.strip()
            if not e or e.startswith("#"): continue
            if e.startswith("include "):
                walk(posixpath.normpath(posixpath.join(base, e.split(None,1)[1])))
            elif e.endswith(".patch"):
                p = posixpath.normpath(posixpath.join(base, e))
                if show(rev, p) is None: sys.exit(f"missing patch {p} @ {rev}")
                files.append(p)
    for s in seeds: walk(s)
    return sorted(set(files)), lock

rev, lockpath, out = sys.argv[1], sys.argv[2], sys.argv[3]
files, lock = closure(rev, lockpath)
open(out + ".closure", "w").write("\n".join(files) + "\n")
print(f"{len(files)} closure files for {rev}")
