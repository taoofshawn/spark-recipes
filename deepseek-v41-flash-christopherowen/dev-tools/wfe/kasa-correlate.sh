#!/usr/bin/env bash
# Correlate Kasa plug power with the WFE bench windows. Read-only against Grafana.
: "${GRAFANA_TOKEN:?set GRAFANA_TOKEN - a Grafana service-account token, read-only}"
TOK=$GRAFANA_TOKEN
P='http://grafana.shawndo.intra/api/datasources/proxy/uid/prometheus'
ts() { date -u -d "$1" +%s; }

fetch() { # $1=alias $2=start $3=end
  curl -s -m 30 -H "Authorization: Bearer $TOK" --get \
    --data-urlencode "query=kasa_power_watts{alias=\"$1\"}" \
    --data-urlencode "start=$2" --data-urlencode "end=$3" --data-urlencode 'step=10s' \
    "$P/api/v1/query_range"
}

# Active-load statistics: samples above $4 watts (idle is ~52-56 W).
active() { # $1=label $2=start $3=end $4=threshold
  local lbl="$1" s="$2" e="$3" thr="$4"
  for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
    fetch "$n" "$s" "$e" | jq -r --arg lbl "$lbl" --arg n "$n" --argjson thr "$thr" '
      (.data.result[0].values // []) as $raw
      | [$raw[][1] | tonumber] as $all
      | [$all[] | select(. > $thr)] as $v
      | if ($v|length)==0 then "\($lbl)\t\($n)\t0\t-\t-"
        else "\($lbl)\t\($n)\t\($v|length)\t\((($v|add/length)*100|round)/100)\t\((($v|max)*100|round)/100)" end'
  done
}

fournode() { # $1=label $2=start $3=end $4=threshold -> one row: sum of four node means
  local lbl="$1" s="$2" e="$3" thr="$4" tot=0 cnt=0
  for n in spark-0f0b spark-6d14 spark-6d90 spark-6d24; do
    local m
    m=$(fetch "$n" "$s" "$e" | jq -r --argjson thr "$thr" '
      [(.data.result[0].values // [])[][1] | tonumber] | map(select(. > $thr))
      | if length==0 then "0" else ((add/length)*100|round)/100 end')
    tot=$(awk -v a="$tot" -v b="$m" 'BEGIN{printf "%.2f", a+b}')
    cnt=$((cnt+1))
  done
  printf "%s\tfour-node SUM\t%s\n" "$lbl" "$tot"
}
