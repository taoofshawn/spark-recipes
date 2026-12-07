"""profile_committed(): resolve the profile path against the git top level, not ROOT.

In the fork layout ROOT *is* the repository, so `git cat-file -e REV:config/x.json`
resolves. Vendored inside spark-recipes, ROOT is a subdirectory and git resolves paths
from the top level, so the same probe looks for spark-recipes/config/x.json and reports
"not committed" - which turns the first `cluster sync` into
"the deployed commit does not carry it".
"""
import pathlib

def _write_lf(path, text):
    """Write with LF only: the vendored tree runs on Linux, and a CRLF checkout on this
    Windows workstation would break `git diff` against the pin and every shell script."""
    import io
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)

p = pathlib.Path("spark_ds41f/cluster.py")
t = p.read_text(encoding="utf-8")
old = '''def profile_committed(revision: str, cluster_config: str) -> bool:
    result = subprocess.run(["git", "cat-file", "-e", f"{revision}:{cluster_config}"], cwd=ROOT,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    return result.returncode == 0'''
new = '''def profile_committed(revision: str, cluster_config: str) -> bool:
    # git resolves a pathspec from the repository top level, and this checkout need not
    # be the top level (a recipe vendored inside the site\'s own repository).
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], cwd=ROOT, text=True,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False)
    prefix = ""
    if top.returncode == 0 and top.stdout.strip():
        try:
            relative = ROOT.resolve().relative_to(Path(top.stdout.strip()).resolve())
        except ValueError:
            relative = None
        if relative is not None and str(relative) != ".":
            prefix = f"{relative.as_posix()}/"
    result = subprocess.run(["git", "cat-file", "-e", f"{revision}:{prefix}{cluster_config}"],
                            cwd=ROOT, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
    return result.returncode == 0'''
assert old in t, "profile_committed() body did not match"
_write_lf(p, t.replace(old, new, 1))
print("profile_committed() scoped to the checkout's own path")
