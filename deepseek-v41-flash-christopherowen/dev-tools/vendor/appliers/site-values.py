"""Rewrite the vendored recipe's cluster.json to this site (D-layout: in-repo)."""
import json, pathlib, sys

def _write_lf(path, text):
    """Write with LF only: the vendored tree runs on Linux, and a CRLF checkout on this
    Windows workstation would break `git diff` against the pin and every shell script."""
    import io
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)

REPO_SLUG = "https://github.com/taoofshawn/spark-recipes"
SUB = "deepseek-v41-flash-christopherowen"
BRANCH = "adopt-ds41f-inrepo"
p = pathlib.Path(sys.argv[1])
d = json.loads(p.read_text(encoding="utf-8"))
d.pop("glp", None)
d["host"]["home"] = "/home/sdrew"
d["host"]["fan_control"] = False
d["deployment"] = {
    "launch_enabled": True,
    "repository": REPO_SLUG,
    # `cluster sync` refuses a commit that is not published on this branch. Until the
    # recipe is merged, the nodes run the adoption branch; flip this to "main" in the
    # merge commit (P2-8) or every later sync aborts with
    # "refusing to deploy <sha>: it is not published on origin/main".
    "branch": BRANCH,
    "path": "{home}/code/spark-recipes/" + SUB + "/upstream",
    "ready_url": "http://127.0.0.1:8000/v1/models",
    "ready_timeout_seconds": 3600,
}
d["distributed"] = {"master_addr": "10.69.43.170", "master_port": "29520"}
for k in ("GLOO_SOCKET_IFNAME", "TP_SOCKET_IFNAME"):
    d["environment"][k] = "wlP9s9"
ring = d["shapes"]["tp4-ring"]
ring["environment"]["NCCL_SOCKET_IFNAME"] = "wlP9s9"
ring["environment"].pop("NCCL_IB_GID_INDEX", None)
ring["nodes_config"] = "config/nodes-ring4.json"
ring["notes"] += " Site: 2-PF subset (rocep1s0f0/f1), sockets on wlP9s9."
d["shapes"]["tp4-ring-4k"] = {
    "extends": "tp4-ring",
    "host": {"kernel": {"release": "6.17.0-1032-nvidia", "page_size": 4096,
                        "memory_saver_required": False}},
    "sizing": {"max_model_len": 1048576, "max_num_seqs": 16, "max_num_batched_tokens": 8192,
               "kv_cache_memory_bytes": 11274289152, "prefix_cache_retention_interval": 8192},
    "notes": ("site-shawndo: the 2026-10-17 external receipt's sizing (1M ctx / 16 seqs / "
              "8,192 batched / KV 10.5 GiB) on the stock 4 KiB-page kernel without the memory saver; "
              "the qualified tp4-ring shape needs the 64 KiB kernel + memory-saver. Unqualified: no "
              "release benchmark covers this site shape."),
}
d["default_shape"] = "tp4-ring-4k"
d["serve_args"] = ["deepseek-v41-flash" if a == "deepseek-v4.1-flash" else a for a in d["serve_args"]]
_write_lf(p, json.dumps(d, indent=2) + "\n")
print("cluster.json rewritten for the in-repo layout")
