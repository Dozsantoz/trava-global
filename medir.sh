#!/usr/bin/env bash
# medir.sh: prova com número se uma mudança aliviou a máquina. Mede antes, aplica, mede depois, compara.
#
#   ./medir.sh coletar [-s segundos] [-i intervalo] > antes.csv
#   ./medir.sh resumo antes.csv [depois.csv]
#
# Colunas: hora, load de 1 min, PSI de CPU/memória/IO (some avg10, % do tempo com tarefa esperando),
# memória disponível (MB), swap usado (MB), temperatura da CPU (°C, se houver sensor) e o processo no topo.
# Mesma carga, mesma janela de tempo: senão a comparação não vale.
set -euo pipefail

psi() { # psi cpu|memory|io -> "some avg10"
  local f="/proc/pressure/$1"
  [ -r "$f" ] || { echo ""; return; }
  awk '/^some/{for(i=1;i<=NF;i++) if($i ~ /^avg10=/){sub("avg10=","",$i); print $i}}' "$f"
}

temp_cpu() {
  local z t max=""
  for z in /sys/class/thermal/thermal_zone*; do
    [ -r "$z/type" ] || continue
    case "$(cat "$z/type")" in x86_pkg_temp|cpu*|k10temp|coretemp|acpitz) ;; *) continue ;; esac
    t=$(cat "$z/temp" 2>/dev/null) || continue
    t=$((t / 1000))
    if [ -z "$max" ] || [ "$t" -gt "$max" ]; then max=$t; fi
  done
  echo "$max"
}

coletar() {
  local seg=300 int=5
  while [ $# -gt 0 ]; do
    case "$1" in
      -s) seg="$2"; shift 2 ;;
      -i) int="$2"; shift 2 ;;
      *) echo "opção desconhecida: $1" >&2; exit 2 ;;
    esac
  done
  echo "hora,load1,psi_cpu,psi_mem,psi_io,mem_disp_mb,swap_mb,temp_cpu,topo"
  local fim=$((SECONDS + seg))
  while [ "$SECONDS" -lt "$fim" ]; do
    local load mem swap topo
    load=$(cut -d' ' -f1 /proc/loadavg)
    mem=$(awk '/^MemAvailable/{printf "%d", $2/1024}' /proc/meminfo)
    swap=$(awk '/^SwapTotal/{t=$2} /^SwapFree/{f=$2} END{printf "%d", (t-f)/1024}' /proc/meminfo)
    topo=$(ps -eo comm,%cpu --sort=-%cpu --no-headers | head -1 | awk '{print $1}')
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$(date +%T)" "$load" "$(psi cpu)" "$(psi memory)" "$(psi io)" \
      "$mem" "$swap" "$(temp_cpu)" "$topo"
    sleep "$int"
  done
}

resumo_um() { # arquivo -> linha com média e máximo de cada métrica
  awk -F, 'NR>1{
      n++; for(c=2;c<=8;c++){ if($c=="") continue; s[c]+=$c; if(!(c in m) || $c>m[c]) m[c]=$c; k[c]++ }
      t[$9]++
    }
    END{
      split("load1 psi_cpu psi_mem psi_io mem_disp_mb swap_mb temp_cpu", nome, " ")
      printf "amostras=%d\n", n
      for(c=2;c<=8;c++){ if(!k[c]) continue; printf "  %-12s media=%8.2f  max=%8.2f\n", nome[c-1], s[c]/k[c], m[c] }
      best=""; for(p in t) if(best=="" || t[p]>t[best]) best=p
      if(best!="") printf "  %-12s %s (%d de %d amostras)\n", "mais_no_topo", best, t[best], n
    }' "$1"
}

resumo() {
  [ $# -ge 1 ] || { echo "uso: $0 resumo antes.csv [depois.csv]" >&2; exit 2; }
  echo "== $1"; resumo_um "$1"
  if [ $# -ge 2 ]; then
    echo "== $2"; resumo_um "$2"
    echo "== diferença (depois - antes, nas médias)"
    medias() { resumo_um "$1" | awk '/media=/{n=$1; v=$0; sub(/.*media= */, "", v); sub(/ .*/, "", v); print n, v}'; }
    paste -d' ' <(medias "$1") <(medias "$2") |
      awk '{antes=$2+0; depois=$4+0; d=depois-antes; pct=(antes!=0)?100*d/antes:0
            printf "  %-12s %9.2f -> %9.2f  (%+.0f%%)\n", $1, antes, depois, pct}'
  fi
}

case "${1:-}" in
  coletar) shift; coletar "$@" ;;
  resumo) shift; resumo "$@" ;;
  *) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
