import os, subprocess, json, sys, datetime as dt
TOK = os.environ.get("GRAFANA_TOKEN") or sys.exit("set GRAFANA_TOKEN (read-only Grafana service-account token)")
P='http://grafana.shawndo.intra/api/datasources/proxy/uid/prometheus'
NODES=["spark-0f0b","spark-6d14","spark-6d90","spark-6d24"]

def epoch(iso):
    return int(dt.datetime.strptime(iso,"%Y-%m-%d %H:%M:%S").replace(tzinfo=dt.timezone.utc).timestamp())

def power(node,start,end):
    out=subprocess.run(["curl","-s","-m","30","-H",f"Authorization: Bearer {TOK}","--get",
        "--data-urlencode",f'query=kasa_power_watts{{alias="{node}"}}',
        "--data-urlencode",f"start={start}","--data-urlencode",f"end={end}",
        "--data-urlencode","step=10s",f"{P}/api/v1/query_range"],capture_output=True,text=True).stdout
    d=json.loads(out)
    r=d.get("data",{}).get("result",[])
    if not r: return []
    return [float(v[1]) for v in r[0]["values"]]

ARMS=[("1-control","2026-11-29 03:39:10","2026-11-29 03:46:43"),
      ("2-3a","2026-11-29 04:34:41","2026-11-29 04:41:58"),
      ("3-control","2026-11-29 05:16:35","2026-11-29 05:24:14"),
      ("4-3b","2026-11-29 06:01:05","2026-11-29 06:11:48"),
      ("5-control","2026-11-29 06:46:21","2026-11-29 06:53:52"),
      ("6-3a3b","2026-11-29 07:30:56","2026-11-29 07:38:07")]

res={}
for lbl,s,e in ARMS:
    for n in NODES:
        v=[x for x in power(n,epoch(s),epoch(e)) if x>80]
        res[(lbl,n)]=v

def mean(x): return sum(x)/len(x) if x else float('nan')

print("Per-node active-load power (W, >80 W samples), and delta vs the mean of flanking controls")
print(f"{'node':<11}{'arm':<12}{'n':>4}{'mean':>8}{'ctrlmean':>10}{'delta':>8}{'delta%':>8}")
for n in NODES:
    flank={"2-3a":["1-control","3-control"],
           "4-3b":["3-control","5-control"],
           "6-3a3b":["5-control","1-control"]}
    ctrl_means={a:mean(res[(a,n)]) for a in ["1-control","3-control","5-control"]}
    for a in ["1-control","3-control","5-control"]:
        print(f"{n:<11}{a:<12}{len(res[(a,n)]):>4}{ctrl_means[a]:>8.2f}{'':>10}{'':>8}{'':>8}")
    for a in ["2-3a","4-3b","6-3a3b"]:
        m=mean(res[(a,n)])
        cm=mean([ctrl_means[c] for c in flank[a]])
        print(f"{n:<11}{a:<12}{len(res[(a,n)]):>4}{m:>8.2f}{cm:>10.2f}{m-cm:>8.2f}{(m-cm)/cm*100:>7.1f}%")
    print()

print("Four-node SUM of active-load means")
tot={}
for lbl,_,_ in ARMS:
    tot[lbl]=sum(mean(res[(lbl,n)]) for n in NODES)
for lbl,_,_ in ARMS:
    print(f"  {lbl:<12}{tot[lbl]:>9.2f}")
print()
flank={"2-3a":["1-control","3-control"],"4-3b":["3-control","5-control"],"6-3a3b":["5-control","1-control"]}
for a in ["2-3a","4-3b","6-3a3b"]:
    cm=sum(tot[c] for c in flank[a])/2
    print(f"  {a:<12}{tot[a]:>9.2f}  vs flanking ctrl {cm:>8.2f}  delta {tot[a]-cm:>+7.2f} W  ({(tot[a]-cm)/cm*100:>+5.1f}%)")
ctrlspread=[tot[c] for c in ["1-control","3-control","5-control"]]
print(f"\n  control-to-control spread: {min(ctrlspread):.2f} .. {max(ctrlspread):.2f} W "
      f"({max(ctrlspread)-min(ctrlspread):.2f} W, {(max(ctrlspread)-min(ctrlspread))/mean(ctrlspread)*100:.1f}%)")
