# ADR-H-05: KEDA escalando o Processador pela fila

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16)
- **Escopo:** `fiapx-processador`, `fiapx-infra` (cluster)
- **Origem:** decisão #6 do plano, anti-padrão 7 do [projeto base](../discovery/projeto-base.md), RNF01, RNF02 e RNF08

## Contexto

O processamento usa CPU e disco de forma intensa e demora minutos; o pico é de 50 vídeos em 1 minuto num cluster de 3× t3.medium. O sinal de carga é **a fila**, não o tráfego HTTP: um worker com a CPU em 100% pode estar processando um vídeo só, e uma fila com 50 mensagens não aparece na CPU. Um pod morto no meio do job não pode perder o vídeo.

## Decisão

- **KEDA** com o scaler `aws-sqs-queue` sobre a fila `fiapx-processamento`: `minReplicaCount` 1, `maxReplicaCount` definido pela RFC-H-01 (estimativa de 4 a 5), meta de 1 mensagem visível por réplica.
- **1 vídeo por pod**: o consumidor recebe 1 mensagem por vez; requests e limits (CPU, memória e `ephemeral-storage`) dimensionados para o pior caso (5 min em 1080p).
- **Heartbeat** (`ChangeMessageVisibility`) mantém a mensagem invisível enquanto o job roda (visibilidade de 5 min); um pod morto devolve a mensagem em até 5 min.
- **Graceful shutdown:** no SIGTERM, o pod termina o vídeo atual ou devolve a mensagem (visibilidade 0); `terminationGracePeriodSeconds` alinhado ao timeout do job.
- Pods que não cabem no cluster ficam `Pending`, e as mensagens esperam na fila (retenção de 14 dias, prazo de fila de 2 h).
- O Vídeos escala por HPA de CPU (2 a 3 réplicas): é HTTP leve.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| HPA por CPU no worker | A CPU não mede a fila: com 1 vídeo por pod, cada pod fica a 100% e o HPA não sabe quantos faltam. Fica como plano B se o KEDA não tiver credencial (T3.02) |
| HPA com métrica externa (CloudWatch via adapter) | Exige o adapter de métricas e uma role para o CloudWatch, que o Academy limita; o KEDA faz o mesmo com um componente só |
| Threads no mesmo pod (vários ffmpeg por processo) | Um vídeo ruim (OOM, disco) derruba os outros; o limite fica preso ao tamanho de um nó; a escala não acompanha a fila |

## Consequências

- **Positivas:** a capacidade acompanha a fila (RNF01, RNF08); isolamento de falha por vídeo; nada se perde quando um pod morre (RNF04).
- **Negativas e riscos:** o KEDA precisa de credencial para ler a fila (a LabRole do nó ou, no plano B, um Secret renovado pelo `atualizar-credenciais.sh`); o teto de réplicas é o cluster; mais um componente no cluster.
- **Validação:** PoC da credencial (T3.02); números de CPU, memória e disco (T3.10, RFC-H-01); KEDA escalando na janela da F5 e no pico da F8.
