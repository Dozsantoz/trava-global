# trava-global

Kit pequeno para manter um servidor Linux de pé quando vários programas disputam CPU, disco e memória:

- **`trava-global`**: fila com `flock` que deixa rodar um job pesado por vez, com `nice`/`ionice`, tempo máximo de
  espera e log de quanto cada um esperou. Pode ser instalado **no lugar de um binário**: quem chama não muda nada.
- **Faixas do systemd (cgroups v2)**: `lote.slice` para o que é pesado e pode esperar, `prioridade.slice` para o
  que precisa responder na hora, mais drop-ins de limite por serviço (`CPUWeight`, `IOWeight`, `MemoryHigh`, `MemoryMax`).
- **`medir.sh`**: coleta load, PSI, memória, swap, temperatura e o processo no topo, e compara antes e depois.

Sem daemon, sem dependência além de `bash`, `util-linux` (`flock`, `ionice`) e `systemd`.

## O problema que isso resolveu

Um servidor de produção com 8 threads e dezenas de serviços 24/7 (robôs de mensagem em tempo real, filas, Postgres,
Redis, render de vídeo e transcrição) caía sem deixar log. Com telemetria por minuto enviada para fora da máquina, a
última linha antes de uma queda mostrou:

| | antes da queda | 3 minutos depois |
|---|---|---|
| load (1 min) | 4 | **35** |
| swap | — | **7,8 GB** |
| processo no topo | — | transcrição (Whisper) |

Uma dúzia de programas chamava o mesmo binário de transcrição, cada um por conta própria e com 4 a 6 threads. Quando
três coincidiam, as 8 threads sumiam, a memória ia para o swap e todos os serviços paravam de responder juntos.

A correção foi feita **sem desligar nenhum serviço** e sem mudar uma linha dos programas que chamavam o binário:

1. `trava-global` no lugar do binário: um por vez na máquina, no máximo 3 threads, `nice 15` e disco em `idle`.
2. O serviço que mais disparava o job ganhou `CPUWeight=40 IOWeight=40 MemoryHigh=2G`.
3. O trabalho de lote foi para `lote.slice` (no máximo 4 das 8 threads, perde toda disputa) e o atendimento em tempo
   real para `prioridade.slice` (ganha toda disputa).
4. Health checks de containers de 5 s para 60 s, com 5 s só durante a subida.

O efeito colateral é aceito e explícito: numa rajada, o job pesado demora mais porque espera a vez. O resto da
máquina, que é o que o usuário sente, continua respondendo.

## Por que flock + cgroups

- **`flock` é do kernel**: a trava some quando o processo morre, inclusive por `kill -9` ou queda. Não existe arquivo
  de lock "preso" nem limpeza para fazer, e não precisa de serviço rodando para gerenciar a fila.
- O descritor da trava é **herdado pelo comando** (`exec` com o fd 9 aberto): a trava dura exatamente o tempo do job,
  e o PID, os sinais e o código de saída são os do próprio programa.
- **Peso não é teto.** `CPUWeight`/`IOWeight` só valem quando há disputa: com a máquina ociosa, o lote usa tudo. O teto
  (`CPUQuota`) fica só no lote, para garantir sobra para o resto.
- **`MemoryHigh` antes de `MemoryMax`.** Passando do `MemoryHigh`, o kernel aperta o grupo (fica lento, mas vivo).
  O `MemoryMax` é a última linha: o OOM mata só aquele serviço, nunca a máquina inteira.
- **PSI** (`/proc/pressure/*`) mede o que load não mede: a fração do tempo em que tarefas ficaram esperando CPU,
  memória ou IO. É a métrica certa para provar que a disputa diminuiu.

## Uso

### Direto

```bash
trava-global -f render -- ffmpeg -i entrada.mov saida.mp4
trava-global -f render -w 600 -- ./relatorio-pesado.sh   # desiste depois de 10 min na fila (sai com 75)
trava-global -f render -p -- ./resposta-urgente.sh        # fila própria, sem nice: não espera o lote
```

| opção | variável | padrão | |
|---|---|---|---|
| `-f` | `TRAVA_FILA` | `global` | jobs na mesma fila rodam um por vez |
| `-w` | `TRAVA_ESPERA` | sem limite | segundos máximos esperando a vez; estourou, sai com 75 (`EX_TEMPFAIL`) |
| `-n` | `TRAVA_NICE` | `15` | prioridade de CPU |
| `-i` | `TRAVA_IONICE` | `3` (idle) | classe de IO |
| `-p` | `TRAVA_PRIORIDADE=1` | — | fila `<fila>-prioridade`, sem nice e sem ionice |
| | `TRAVA_ARGS_FIM` | — | argumentos acrescentados no fim (ex.: `-t 3` para limitar threads) |
| | `TRAVA_LOG` | — | uma linha por execução: fila, espera, duração e saída |
| | `TRAVA_DIR` | `/run/lock` ou `/tmp` | pasta das travas (todos os usuários da fila precisam enxergar a mesma) |

### No lugar de um binário

```bash
./instalar.sh /usr/local/bin/whisper-cli --fila transcricao --args-fim "-t 3" --log /var/log/trava-global.log
```

O binário vira `whisper-cli.real` e o wrapper fica no lugar dele, com a configuração em `whisper-cli.trava.conf`.
Todo programa que já chamava `whisper-cli` passa a entrar na fila sem saber. Recompilou e o build sobrescreveu o
wrapper? Rode o `instalar.sh` de novo: ele detecta o binário novo, move para `.real` e mantém a configuração.
`--desfazer` devolve o original.

### Faixas do systemd

```bash
cp systemd/lote.slice systemd/prioridade.slice ~/.config/systemd/user/
mkdir -p ~/.config/systemd/user/meu-job.service.d
cp systemd/exemplos/lote.conf ~/.config/systemd/user/meu-job.service.d/
systemctl --user daemon-reload && systemctl --user restart meu-job

# limite pontual, aplicado na hora e persistente
sudo systemctl set-property servico-guloso.service CPUWeight=40 IOWeight=40 MemoryHigh=2G
```

Confira com `systemd-cgls` e `systemctl show meu-job -p Slice -p CPUWeight -p MemoryHigh`.

## Como provar o ganho

Mesma carga e mesma janela de tempo, antes e depois:

```bash
./medir.sh coletar -s 600 -i 5 > antes.csv
# aplica a mudança
./medir.sh coletar -s 600 -i 5 > depois.csv
./medir.sh resumo antes.csv depois.csv
```

O resumo mostra média e máximo de cada métrica nos dois arquivos e a variação percentual das médias.

Para queda sem log, rode o `coletar` mandando cada linha para **outra máquina** (por exemplo, `| ssh outra 'cat >> caixa-preta.csv'`):
a última linha antes do corte diz se foi carga (load e PSI no talo), memória (swap subindo) ou calor (temperatura
alta com a máquina parada).

## Testes

```bash
./testes/demo-concorrencia.sh
```

Dispara três jobs juntos na mesma fila e confere que rodam um de cada vez, que a prioridade não espera o lote e que
quem passa do tempo de espera sai com 75. O CI roda `shellcheck`, `systemd-analyze verify` e esse teste a cada push.

## Licença

MIT
