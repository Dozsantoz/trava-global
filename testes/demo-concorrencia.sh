#!/usr/bin/env bash
# Demonstração e teste: 3 jobs "pesados" disparados juntos na mesma fila rodam um de cada vez,
# um job com prioridade não espera o lote, e quem passa do tempo máximo de espera desiste com 75.
set -euo pipefail
cd "$(dirname "$0")/.."
D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
export TRAVA_DIR="$D" TRAVA_LOG="$D/log"

job() { ./trava-global -f demo -- sh -c "echo \"\$(date +%T.%N | cut -c1-11) $1 começou\"; sleep 1"; }

echo "--- 3 jobs ao mesmo tempo na fila 'demo' (cada um leva 1 s)"
t0=$SECONDS
job A & job B & job C & wait
total=$((SECONDS - t0))
echo "total: ${total}s (sem a trava seriam ~1 s, os 3 brigando pela CPU)"
[ "$total" -ge 3 ] || { echo "FALHOU: os jobs rodaram juntos"; exit 1; }

echo "--- prioridade não espera o lote"
job D &
sleep 0.2
t0=$SECONDS
./trava-global -f demo -p -- echo "prioridade passou na frente"
[ $((SECONDS - t0)) -lt 1 ] || { echo "FALHOU: prioridade esperou"; exit 1; }
wait

echo "--- tempo máximo de espera"
./trava-global -f demo -- sleep 3 &
sleep 0.2
set +e; ./trava-global -f demo -w 1 -- true; rc=$?; set -e
wait
[ "$rc" = 75 ] || { echo "FALHOU: esperava saída 75, veio $rc"; exit 1; }
echo "desistiu com 75, como esperado"

echo "--- log de espera"
cat "$TRAVA_LOG"
echo "OK: todos os testes passaram"
