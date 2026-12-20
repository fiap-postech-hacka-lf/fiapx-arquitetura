# RFC-H-01: Capacidade e custo do ambiente no AWS Academy

- **Status:** Aprovada (F3, 2026-12-06); o custo medido por saldo está pendente
- **Data:** 2026-12-06 (F3, T3.12)
- **Escopo:** `fiapx-infra` (cluster e scripts do ambiente), dimensionamento dos serviços e janelas F4–F10
- **Base:** B4 do plano, RNF01, RNF05 e RNF10 dos [requisitos](../discovery/requisitos.md), [ADR-H-05](../adr/ADR-H-05-escala-do-worker-keda.md) e as PoCs do [`fiapx-infra/poc`](https://github.com/fiap-postech-hacka-lf/fiapx-infra/tree/main/poc)

## Resumo

O ambiente não fica ligado: cada janela sobe tudo com `subir-ambiente.sh` e destrói com `destruir-ambiente.sh`. Em **3 × t3.medium** cabem **4 workers** do Processador junto com o sistema e os demais serviços, com **500m de CPU** de request e 1 vídeo por pod. O pior vídeo permitido (5 min em 1080p) levou 57 s para ter os frames extraídos num nó livre e 119 s dividindo o nó com outro. O teto de custo é de cerca de US$ 0,30 por hora ligada.

## Ambiente

| Componente | Configuração |
|---|---|
| EKS | Kubernetes 1.37 |
| Node group | 3 × `t3.medium` (2 vCPU, 4 GiB), 50 GB gp3, desired 3 / min 1 / max 3, IMDSv2 com hop limit 2 |
| Add-ons | Traefik 43.1.0, KEDA 2.21.1, CoreDNS, metrics-server, `whoami` de diagnóstico |
| Borda | NLB público e HTTP API com JWT authorizer (a API é persistente) |
| Fora desta fase | Observabilidade (F9) e os serviços (F4–F7) |

## Tempo de subida e destruição

| Etapa | 1ª janela | 2ª janela (um comando, sem correção) |
|---|---|---|
| `cluster.yml` (EKS, nodes, Traefik, KEDA, NLB, mensageria) | 12m38s | 13m43s |
| Borda (`persistente.yml`) | 0m52s | 0m53s |
| `smoke-borda.sh` (7 verificações) | 0m23s | 0m26s |
| **Total do `subir-ambiente.sh`** | **14m23s** | **15m32s** |
| `destruir-ambiente.sh`, sem órfãos | 12m13s | 12m09s |

Com os serviços, a subida cresce: o RDS do Vídeos custou cerca de 10 min na Fase 4 e cada CD sem banco cerca de 5 min. A projeção é de **35 a 40 min** com os 4 serviços, dentro das 4 h da credencial.

## Capacidade medida

Alocável por nó: 1930m de CPU, cerca de 3,3 GiB e 17 pods.

| Consumo do sistema (requests) | CPU | Memória |
|---|---|---|
| CoreDNS (2) | 200m | 140Mi |
| kube-proxy e aws-node (um por nó) | 450m | 0 |
| metrics-server (2) | 200m | 400Mi |
| KEDA (operador, métricas e webhooks) | 120m | 224Mi |
| `whoami` | 10m | 16Mi |
| Traefik (sem requests) | 0 | 0 |
| **Total** | **980m** de 5790m | **780Mi** de ~9,6 GiB |

São 15 pods de 51. O uso real em repouso foi de 2–3% de CPU e 13–14% de memória.

## Processamento medido (ffmpeg)

1 frame por segundo, lado menor limitado a 1080 px, num `t3.medium`, com limite de 2 CPUs.

| Vídeo | Extração | CPU média | Memória (RSS) | Disco de trabalho | Zip |
|---|---|---|---|---|---|
| 1 min 720p | 4,5 s | 192% | 83 MiB | 81 MiB | 22 MiB |
| 1 min 1080p | 10,2 s | 193% | 114 MiB | 167 MiB | 47 MiB |
| 5 min 1080p | 56,6 s | 194% | 116 MiB | 969 MiB | 269 MiB |
| 5 min 4K (reduzido a 1080p) | 103,6 s | 192% | 175 MiB | 820 MiB | 195 MiB |
| 2 × 5 min 1080p no mesmo nó | 118,7 s cada | 95% cada | 115 MiB | 969 MiB cada | 269 MiB |

A compressão `DEFLATED` reduziu o zip em só 1 a 2% e gastou até 11 s a mais: o zip será **`STORED`**.

**Limites da medição:**

- Os frames sintéticos ficaram com cerca de 0,9 MB, abaixo dos 3 MB estimados na QD-01. O disco medido **não é o pior caso**, e o limite segue a estimativa de 2,3 GB.
- A memória da JVM do Processador não foi medida na F3. **Medida na F5:** ver "Medido na janela da F5" abaixo.
- Os tempos não incluem baixar o original nem enviar o zip.
- O teste foi curto e não mostra o efeito de esgotar os créditos de CPU do `t3.medium`.

## Dimensionamento

| Pod | Réplicas | CPU (request / limit) | Memória (request / limit) | `ephemeral-storage` |
|---|---|---|---|---|
| Processador | 1 a **4** (KEDA) | **500m / 2** | **768Mi / 1536Mi** | **2Gi / 4Gi** |
| Vídeos | 2 a 3 (HPA) | 250m / 500m | 384Mi / 768Mi | — |
| Notificação | 1 | 250m / 500m | 384Mi / 768Mi | — |
| Frontend (nginx) | 1 | 50m | 64Mi | — |

Os valores dos 3 últimos são estimativas, revisadas na fase de cada serviço.

**Por que 500m:** o scheduler pode espalhar os outros pods pelos 3 nós, e o que conta é a sobra de cada nó, não a soma. Com os serviços no máximo da tabela, sobram 3760m no cluster. Com 500m, cabem pelo menos 4 workers em qualquer distribuição, inclusive depois de descontar os 300m do coletor de observabilidade (100m por nó, medido na Fase 4). Com 700m, a garantia cairia para 3.

**Ocupação com 4 workers e o coletor:** cerca de 75% da CPU alocável, 63% da memória e 27 dos 51 pods.

### Requisitos

| Requisito | Resultado |
|---|---|
| RNF01 (≥ 4 em paralelo) | **N = 4**, por dimensionamento. **Medido na F5:** o KEDA levou o Processador a 4 réplicas sem nenhum pod `Pending`; 3 vídeos de 1 min em 1080p enviados juntos terminaram em ~15 s, em 2 pods, com intervalos sobrepostos. A demonstração com os 4 sob carga contínua fica para a F8 |
| RNF05 (1 min 720p < 60 s; 5 min 1080p < 5 min) | Extração em 4,5 s e 57 s (119 s com o nó dividido). **Medido de ponta a ponta na F5** (de `PROCESSANDO` a `CONCLUIDO`, com download e upload): 7,6 s para 1 min em 720p e 80,4 s para 5 min em 1080p |
| Prazos da reconciliação (QD-07) | **Mantidos** (1 h / 2 h / 1 h e timeout do job de 10 min). No pico de 50 vídeos do pior caso, 4 workers drenam a fila em cerca de 25 min |

## Custo

Estimativa por hora ligada (on-demand, `us-east-1`):

| Recurso | US$/h |
|---|---|
| EKS | 0,10 |
| 3 × `t3.medium` | 0,125 |
| NLB | ~0,03 |
| EBS e IPs públicos | ~0,04 |
| **Sem RDS** | **≈ 0,30** |
| Com o RDS do Vídeos (F4 em diante) | ≈ 0,32 |

Persistentes entre janelas: 2 secrets (cerca de US$ 0,80 por mês), Cognito na cota gratuita, HTTP API sem tráfego e o bucket de state (centavos).

| Janela | Horas ligadas | US$ estimado |
|---|---|---|
| F3, 1ª | ≈ 0,6 | ≈ 0,20 |
| F3, 2ª | ≈ 0,8 | ≈ 0,25 |
| F4 a F10 | até ≈ 24 | até ≈ 8 |

O custo **medido** pela diferença de saldo ainda não está disponível: o painel do Learner Lab atualiza com atraso. Com 50% de margem, o projeto fica em até US$ 12, dentro do RNF10 (US$ 15) e do crédito de US$ 50. O risco real é esquecer o ambiente ligado (cerca de US$ 7 por dia).

## Decisão

- **Ambiente efêmero por janela**, destruído no fim de toda janela.
- **3 nós.** A cota de instâncias e vCPUs do Academy não pôde ser consultada (a API de cotas é negada), então um 4º nó não é opção garantida.
- **Processador:** valores da tabela de dimensionamento, `maxReplicaCount` 4, zip `STORED`.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| 4 nós | Cerca de US$ 0,04/h a mais e cota não confirmada; o RNF01 já cabe em 3 |
| Request de 700m ou 1 CPU por worker | Não garante os 4 workers do RNF01 |
| Zip `DEFLATED` | Ganho de 1 a 2% com mais tempo de CPU |
| Ambiente ligado de forma contínua | Cerca de US$ 7 por dia, e o crédito acabaria antes da entrega |

## Medido na janela da F5 (2026-12-19)

Processador real no EKS (3 × t3.medium), imagem Alpine com o ffmpeg 8.1.4, pelo fluxo completo da API (POST, PUT, processamento, download). O tempo é o do histórico do vídeo, de `PROCESSANDO` a `CONCLUIDO`.

| Cenário | Resultado |
|---|---|
| 1 min em 720p | 7,6 s (60 frames, zip de 25 MB); RNF05: meta de 60 s |
| 3 × 1 min em 1080p enviados juntos | 14,5 a 15,3 s cada, em 2 pods |
| 5 min em 1080p | 80,4 s (300 frames, zip de 299 MB); RNF05: meta de 5 min. Mais lento que os 56,6 s só de extração da PoC, porque inclui o download, o zip e o upload |
| 8 × 1 min em 1080p de uma vez | HPA de 1 a 4 réplicas em ~88 s; os 8 `CONCLUIDO` em 93 s desde o primeiro PUT; volta a 1 réplica em 274 s |
| Memória e CPU do pod (pico com 4 réplicas) | 334 Mi (limite 1536 Mi) e 1774m (limite 2); sem `OOMKilled`, `Evicted` nem reinício |
| Ffmpeg 8.1 contra a PoC (QF5-06) | Não houve medida isolada do ffmpeg: os tempos de ponta a ponta ficaram bem abaixo das metas, e o 1 min em 1080p (~15 s com 3 jobs juntos) é compatível com os 10,2 s da PoC mais download, zip e upload |

**Ocupação por nó** (`kubectl describe nodes`, depois do scale-down, com 1 réplica do Processador): requests de CPU de 23% a 54% e de memória de 6% a 44% por nó. O pico com 4 réplicas não foi capturado nos requests, mas nenhum pod ficou `Pending`.

## Riscos e pontos abertos

| Risco | Mitigação | Onde se resolve |
|---|---|---|
| Traefik sem requests disputando CPU com 4 workers no máximo | Definir requests no chart (100m ainda mantém os 4 workers) | **Feito na F5** (`fiapx-infra` #20: 100m / 64Mi, sem limite de CPU) |
| Disco real maior que o medido | Limite de 4Gi; zip em streaming | **Feito na F5:** o zip do pior caso (5 min em 1080p) tem 299 MB e é gravado em partes de 8 MiB, sem passar pelo disco; sem `Evicted` na janela |
| Memória da JVM + ffmpeg acima de 1536Mi | Medir com o serviço real | **Feito na F5** (QF5-04): pico de **334 Mi** com 4 réplicas em 1080p; `MaxRAMPercentage=40` mantido |
| Notificação escalando até 3 réplicas junto com o coletor | A garantia cairia para 3 workers: manter 1 réplica | F6 |
| Créditos de CPU no teste de pico | Modo `unlimited` do T3 (padrão); medir | F8 |
