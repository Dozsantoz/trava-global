#!/usr/bin/env bash
# instalar.sh: põe o trava-global no lugar de um binário pesado, sem mudar quem chama.
#
#   ./instalar.sh /caminho/do/binario [--fila nome] [--args-fim "-t 3"] [--log arquivo]
#   ./instalar.sh /caminho/do/binario --desfazer
#
# O binário original vira <binario>.real e o wrapper fica no lugar dele. Idempotente: rodar de novo
# só atualiza o wrapper (útil depois de recompilar o programa, que sobrescreve o wrapper com o binário novo).
set -euo pipefail

aqui="$(cd "$(dirname "$0")" && pwd)"
[ $# -ge 1 ] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
alvo="$1"; shift
fila=""; args_fim=""; log=""; desfazer=0
while [ $# -gt 0 ]; do
  case "$1" in
    --fila) fila="$2"; shift 2 ;;
    --args-fim) args_fim="$2"; shift 2 ;;
    --log) log="$2"; shift 2 ;;
    --desfazer) desfazer=1; shift ;;
    *) echo "opção desconhecida: $1" >&2; exit 2 ;;
  esac
done

e_wrapper() { [ -f "$1" ] && head -c 2 "$1" | grep -q '#!' && grep -q 'trava-global' "$1"; }

if [ "$desfazer" = 1 ]; then
  [ -x "$alvo.real" ] || { echo "nada a desfazer: $alvo.real não existe" >&2; exit 1; }
  mv -f "$alvo.real" "$alvo"
  rm -f "$alvo.trava.conf"
  echo "restaurado: $alvo"
  exit 0
fi

[ -e "$alvo" ] || { echo "não existe: $alvo" >&2; exit 1; }

if e_wrapper "$alvo"; then
  echo "wrapper já instalado em $alvo; atualizando"
elif [ -e "$alvo.real" ]; then
  # o programa foi recompilado: o binário novo sobrescreveu o wrapper
  echo "binário novo em $alvo (recompilado?); movendo para $alvo.real"
  mv -f "$alvo" "$alvo.real"
else
  mv "$alvo" "$alvo.real"
fi

install -m 755 "$aqui/trava-global" "$alvo"

if [ -z "$fila$args_fim$log" ] && [ -f "$alvo.trava.conf" ]; then
  echo "mantida a configuração de $alvo.trava.conf"
else
{
  echo "# gerado por instalar.sh em $(date '+%F %T')"
  [ -n "$fila" ] && printf 'TRAVA_FILA=%q\n' "$fila"
  [ -n "$args_fim" ] && printf 'TRAVA_ARGS_FIM=%q\n' "$args_fim"
  [ -n "$log" ] && printf 'TRAVA_LOG=%q\n' "$log"
  true
} >"$alvo.trava.conf"
fi

echo "instalado: $alvo (original em $alvo.real)"; cat "$alvo.trava.conf"
