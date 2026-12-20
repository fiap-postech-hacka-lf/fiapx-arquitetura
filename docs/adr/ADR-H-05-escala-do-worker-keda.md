# ADR-H-05: KEDA escalando o Processador pela fila

- **Status:** Aceita
- **Data:** 2026-12-05 (F1, T1.16). Revisões: 2026-12-06 (F3, T3.02 e T3.10); 2026-12-19 (F5, T5.10 e T5.11: aceita com o Processador real)
- **Escopo:** `fiapx-processador`, `fiapx-infra` (cluster)
- **Origem:** decisão #6 do plano, anti-padrão 7 do [projeto base](../discovery/projeto-base.md), RNF01, RNF02 e RNF08

## Contexto

O processamento usa CPU e disco de forma intensa e demora minutos; o pico é de 50 vídeos em 1 minuto num cluster de 3× t3.medium. O sinal de carga é **a fila**, não o tráfego HTTP: um worker com a CPU em 100% pode estar processando um vídeo só, e uma fila com 50 mensagens não aparece na CPU. Um pod morto no meio do job não pode perder o vídeo.

## Decisão

- **KEDA** com o scaler `aws-sqs-queue` sobre a fila `fiapx-processamento`: `minReplicaCount` 1, `maxReplicaCount` **4** ([RFC-H-01](../rfc/RFC-H-01-capacidade-e-custo.md)), meta de 1 mensagem por réplica (`queueLength` 1) com **`scaleOnInFlight: true`**: as mensagens em processamento também contam, senão o KEDA reduziria réplicas com job rodando. `pollingInterval` de 10 s e estabilização de scale-down de 120 s.
- **Credencial:** `TriggerAuthentication` com `podIdentity.provider: aws`, sem `roleArn`. O operador usa a LabRole do nó, sem Secret a renovar.
- **1 vídeo por pod**: o consumidor recebe 1 mensagem por vez. CPU 500m / 2, memória 768Mi / 1536Mi e `ephemeral-storage` 2Gi / 4Gi; zip sem compressão.
- **A URL da fila vem por `queueURLFromEnv`** (a variável `FIAPX_PROCESSADOR_FILA` do ConfigMap do pod), porque o CD só substitui `NAMESPACE`, `SERVICO`, `IMAGE` e `VERSION`. O `TriggerAuthentication` e o `ScaledObject` ficam no mesmo `k8s/scaledobject.yaml`, e o `deployment.yaml` **não tem `spec.replicas`** (senão cada CD devolveria o deployment a 1 réplica).
- **Heartbeat** (`ChangeMessageVisibility` a cada 60 s) mantém a mensagem invisível enquanto o job roda (visibilidade de 5 min); um pod morto devolve a mensagem em até 5 min.
- **Graceful shutdown:** no SIGTERM, o pod para de buscar mensagens e **espera o vídeo atual por até 9 min**; se não terminar, mata o ffmpeg e devolve a mensagem com visibilidade 0. `terminationGracePeriodSeconds: 600`. Nenhum recebimento é gasto num scale-down.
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
- **Negativas e riscos:** qualquer pod do nó alcança a credencial da LabRole (hop limit 2); o teto de réplicas é o cluster; mais um componente no cluster; um rollout ou scale-down com job rodando pode demorar até 9 min (o job típico leva menos de 2 min; o CD deve rodar com a fila vazia).
- **Validação:** credencial do nó **confirmada** na F3 (0 → 3 réplicas em 9 s e de volta a 0 em 36 s, sem `AccessDenied`) e números do ffmpeg **medidos** ([RFC-H-01](../rfc/RFC-H-01-capacidade-e-custo.md)). **Na janela da F5 (2026-12-19)**, com o Processador real no EKS: o `ScaledObject` ficou `Ready` e resolveu o `queueURLFromEnv` pelo `envFrom` (sem PR no CD); 8 vídeos de 1 min em 1080p enviados de uma vez levaram o HPA de 1 a **4 réplicas em ~88 s**, todos `CONCLUIDO` em 93 s, sem pods `Pending`, `OOMKilled` nem `Evicted`, e a volta a 1 réplica levou 274 s (estabilização de 120 s mais a espera dos pods). O SIGTERM com um job de 5 min rodando fez o pod sair só 78 s depois, com o vídeo `CONCLUIDO` e a mensagem não redelivrada. Falta o pico de 50 vídeos (F8).
