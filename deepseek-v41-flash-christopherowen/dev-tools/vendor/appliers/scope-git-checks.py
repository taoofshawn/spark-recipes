"""Scope the two repo-wide git checks to the deployment tree (vendored layout only)."""
import pathlib

def _write_lf(path, text):
    """Write with LF only: the vendored tree runs on Linux, and a CRLF checkout on this
    Windows workstation would break `git diff` against the pin and every shell script."""
    import io
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)

p = pathlib.Path("spark_ds41f/config.py")
t = p.read_text(encoding="utf-8")
a = t.replace('["git", "status", "--porcelain", "--untracked-files=all"],',
              '["git", "status", "--porcelain", "--untracked-files=all", "--", "."],', 1)
assert a != t, "dirty-check patch did not apply"
b = a.replace('["git", "ls-files", "-z"],',
              '["git", "ls-files", "-z", "--", "."],', 1)
assert b != a, "secret-scan patch did not apply"
_write_lf(p, b)
print("both git checks scoped to '.'")
