"""Write the site's ring node map (committed name: no .local suffix)."""
import json, pathlib, sys

def _write_lf(path, text):
    """Write with LF only: the vendored tree runs on Linux, and a CRLF checkout on this
    Windows workstation would break `git diff` against the pin and every shell script."""
    import io
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)

names = ["spark-0f0b", "spark-6d14", "spark-6d90", "spark-6d24"]
mgmt = ["10.69.43.170", "10.69.43.171", "10.69.43.172", "10.69.43.173"]

# Bulk copies (image save/load, lab bundles) for the two ranks the head is directly
# cabled to go over their CX7 link instead of the wireless mgmt LAN: measured 2026-12-10,
# 1 GiB from the head 21.9 s / 19.0 s over the LAN against 2.71 s / 2.69 s on the fabric
# (8.1x / 7.0x). Rank 2 has no direct cable to the head, so it keeps its name. Control SSH
# still uses `name`, so this cannot change a start, a sync's checks or doctor.
transfer = {1: "10.10.1.2", 3: "10.10.4.4"}


def net(link):
    return f"10.10.{link}.0/24"


nodes = []
for r in range(4):
    nxt, prev = (r + 1) % 4, (r - 1) % 4
    link_next = r + 1 if r < 3 else 4
    link_prev = r if r > 0 else 4
    if r % 2 == 0:
        routes = {str(nxt): ["rocep1s0f0"], str(prev): ["rocep1s0f1"]}
        subnets = {"rocep1s0f0": net(link_next), "rocep1s0f1": net(link_prev)}
    else:
        routes = {str(prev): ["rocep1s0f0"], str(nxt): ["rocep1s0f1"]}
        subnets = {"rocep1s0f0": net(link_prev), "rocep1s0f1": net(link_next)}
    node = {"name": names[r], "rank": r, "management_ip": mgmt[r]}
    if r in transfer:
        node["transfer_host"] = transfer[r]
    node.update({"head": r == 0,
                 "roce_peer_hcas": dict(sorted(routes.items(), key=lambda kv: int(kv[0]))),
                 "roce_subnets": subnets})
    nodes.append(node)

out = pathlib.Path(sys.argv[1])
_write_lf(out, json.dumps({"schema_version": 1, "ssh_user": "sdrew", "nodes": nodes}, indent=2) + "\n")
print("wrote", out)
