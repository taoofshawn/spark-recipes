"""Rewrite the vendored recipe's site layer: `config/cluster.json` and `config/site.json`.

Run from the tree root (`upstream/`) after `extract.py` and before the two scope appliers.

The recipe's own values stay as the pin ships them. What is rewritten here is only what is
true of *this* site: where the checkout lives and which branch is deployed, the head's
control address, the management interface the control sockets bind to, the ring map's filename,
the 4 KiB serving shape this host can actually boot, the served name the proxy expects, and the
host switches (no fan-control module, no steered GLP variant).
"""
import json
import os
import pathlib
import sys


def _write_lf(path, text):
    """Write with LF only: the vendored tree runs on Linux, and a CRLF checkout on this
    Windows workstation would break `git diff` against the pin and every shell script."""
    import io
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


REPO_SLUG = "https://github.com/taoofshawn/spark-recipes"
SUB = "deepseek-v41-flash-christopherowen"
# `main` at rest. A validation window runs the nodes off `dev` before promotion, which needs
# both this value and `site/lane.env`'s DEPLOY_BRANCH flipped; reproduce such a tree with
#   RECIPE_DEPLOY_BRANCH=dev python3 site-values.py config/cluster.json
# and flip back (the default) in the commit that precedes the promotion.
BRANCH = os.environ.get("RECIPE_DEPLOY_BRANCH", "main")
SOCKETS = "wlP9s9"
# Shape this site is cabled as: upstream's qualified four-node switchless ring shape. The 4 KiB
# variant is retained as the rollback (owner, 2026-12-11) and re-pointed at the retained fallback
# kernel, so a rollback needs no package change. Open item F1 removes it once 64 KiB is validated
# and healthy. Reproduce the parked (MOK-enrollment-pending) tree with
#   RECIPE_SHAPE=tp4-ring-4k RECIPE_COPY_DRAFTS=30 python3 site-values.py config/cluster.json
SITE_SHAPE = os.environ.get("RECIPE_SHAPE", "tp4-ring")
# The #1391 mitigation for the site shape: `copy_drafts_max_drafts` caps the draft-copy padding,
# which is what costs the KV pool its capacity at this pin (10,394,503 tokens instead of the
# 12,033,690 the same 10.5 GiB pool measured on 1120/1126). Default unset; when set it adds the
# site shape's `speculative` block. Per D7 the mitigation is NOT applied to `tp4-ring` — the
# switch exists for the rollback shape only.
COPY_DRAFTS = os.environ.get("RECIPE_COPY_DRAFTS")

p = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "config/cluster.json")
d = json.loads(p.read_text(encoding="utf-8"))

# The lane serves the stock checkpoint only: no steered (GLP) second name and no vector file
# to download on every node.
d.pop("glp", None)

# Host switches. `fan_control` is true upstream (its units install the fan-floor module);
# these nodes have no such module, and 1209's doctor respects the setting for sites that run
# without fans. `home` stays `$HOME`: it resolves per node from the map's `ssh_user`.
d["host"]["home"] = "$HOME"
d["host"]["fan_control"] = False

# Where a node keeps the checkout and what it pulls: this repository, with the vendored app one
# level down. `cluster sync` refuses a commit that is not published on `branch`.
d["deployment"] = {
    "launch_enabled": True,
    "repository": REPO_SLUG,
    "branch": BRANCH,
    "path": "{home}/code/spark-recipes/" + SUB + "/upstream",
    "ready_url": "http://127.0.0.1:8000/v1/models",
    "ready_timeout_seconds": 3600,
}

# The head's control address on this cluster's management network, and a port below the head's
# ephemeral range (sysctl net.ipv4.ip_local_port_range).
d["distributed"] = {"master_addr": "10.69.43.170", "master_port": "29520"}

# This cluster is managed over Wi-Fi: the wired management port is physically down. These
# choose the control-plane sockets only; the GPUDirect/RoCE traffic uses the ConnectX-7 ports
# named in the node map.
for key in ("GLOO_SOCKET_IFNAME", "TP_SOCKET_IFNAME"):
    d["environment"][key] = SOCKETS

ring = d["shapes"]["tp4-ring"]
ring["environment"]["NCCL_SOCKET_IFNAME"] = SOCKETS
# The map cannot be named `*.local.json` (a tracked one trips the secret scan) and must not be
# `config/nodes.json` (the three-node default `cluster sync` rewrites).
ring["nodes_config"] = "config/nodes-ring4.json"
ring["environment"].pop("NCCL_IB_GID_INDEX", None)
# Idempotent: re-running the applier on an already-applied tree must not append the note twice.
SITE_NOTE = (" Site: 2-PF subset (rocep1s0f0/f1, one HCA per neighbour), control sockets on "
             + SOCKETS + ".")
if not ring["notes"].endswith(SITE_NOTE):
    ring["notes"] += SITE_NOTE

# The shape this host boots — built ONLY when the site shape is not `tp4-ring` itself: assigning
# into `d["shapes"]` unconditionally would overwrite the pin's own qualified shape. The 4 KiB
# block is the rollback: the 2026-10-17 four-node 4 KiB receipt's sizing on the retained
# `7.0.0-1019-nvidia` 4 KiB kernel without the memory saver (a rollback needs no package change).
# It has no benchmark of its own, so `cluster start` needs `--unqualified-shape`.
if SITE_SHAPE != "tp4-ring":          # never overwrite the pin's own qualified shape
    d["shapes"][SITE_SHAPE] = site_shape = {
        "extends": "tp4-ring",
        "nodes_config": "config/nodes-ring4.json",
        "host": {"kernel": {"release": "7.0.0-1019-nvidia",   # upstream's retained 4 KiB fallback
                            "page_size": 4096,
                            "memory_saver_required": False}},
        "sizing": {
            "max_model_len": 1048576,
            "max_num_seqs": 16,
            "max_num_batched_tokens": 8192,
            "kv_cache_memory_bytes": 11274289152,
            "prefix_cache_retention_interval": 8192,
        },
    }
    if COPY_DRAFTS:
        site_shape["speculative"] = {"copy_drafts_max_drafts": int(COPY_DRAFTS)}
    site_shape["notes"] = ("site-shawndo rollback: the 2026-10-17 four-node 4 KiB receipt's sizing on the "
                           "retained 7.0.0-1019-nvidia 4 KiB kernel without the memory saver. Unqualified: "
                           "no release benchmark covers it. 6.17.0-1032-nvidia retired 2026-12-11 "
                           "(KHO root cause; kho=off is upstream's fix).")
d["default_shape"] = SITE_SHAPE

# The name the model-name proxy forwards to. Upstream serves `deepseek-v4.1-flash`; clients are
# configured against the proxy's stable name, so the backend name is this site's.
d["serve_args"] = ["deepseek-v41-flash" if a == "deepseek-v4.1-flash" else a
                   for a in d["serve_args"]]

_write_lf(p, json.dumps(d, indent=2) + "\n")
print("cluster.json rewritten for the in-repo layout")

# The shape this site is cabled as. Upstream git-ignores the file, expecting each operator to
# create it; our nodes deploy from a git checkout, so it is committed (`git add -f`) or every
# node would fall back to `default_shape`. 1209 can also hold per-site `set{}` values; this site
# keeps those in cluster.json (see VENDORED-AT.md, O4).
site = pathlib.Path("config/site.json")
_write_lf(site, json.dumps({"shape": SITE_SHAPE}, indent=2) + "\n")
print(f"wrote {site} (shape {SITE_SHAPE})")
