# ADR-H-02: Processamento assíncrono com SNS + SQS

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16)
- **Escopo:** transversal
- **Origem:** decisões #5 e #6 do plano, anti-padrões 1, 7 e 8 do [projeto base](../discovery/projeto-base.md), [RFC-H-02](../rfc/RFC-H-02-catalogo-de-eventos.md)

## Contexto

O protótipo roda o ffmpeg dentro da requisição: a conexão fica presa durante todo o processamento, e um erro faz o pedido sumir. O PRD pede processamento concorrente, nenhuma perda em picos e mensageria ("RabbitMQ, Kafka ou similar"). O ambiente é o AWS Academy, com EKS ligado só em janelas e 1 pessoa operando.

## Decisão

- A API **só registra o pedido**; o trabalho pesado vai para uma fila e é feito por workers que escalam por ela (ADR-H-05).
- **SNS + SQS** gerenciados: um tópico **por produtor** (`fiapx-video-eventos`, `fiapx-processamento-eventos`), uma fila **por consumidor** com DLQ, assinatura filtrada pelo atributo `type` e entrega raw ([catálogo de eventos](../contratos/eventos.md)).
- O `ObjectCreated` do S3 vai direto para a fila `fiapx-videos-uploads` (QD-04).
- Filas padrão (não FIFO), retenção de 14 dias, SSE-SQS; a ordem e as duplicatas são tratadas pela máquina de estados (ADR-H-09) e pela idempotência (ADR-H-08).
- Cliente AWS SDK v2 direto, com o consumidor e o publicador do template da Fase 4 (ADR-F4-03).

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| RabbitMQ no cluster | Mais um componente com estado para operar num EKS que é destruído a cada janela; a fila precisa sobreviver ao cluster (RNF04). Mais pods num cluster de 3× t3.medium |
| Kafka / Amazon MSK | Caro e lento de subir no Academy. A ordem por partição não é necessária, e o volume é pequeno |
| Chamada HTTP direta ao worker | Acopla a disponibilidade da API à do worker; um pico vira timeout e pedido perdido, que é o problema do protótipo. Não há buffer nem retry |
| EventBridge | Roteamento por regra não substitui a fila com DLQ e visibility timeout no consumo |

## Consequências

- **Positivas:** a fila absorve picos sem perder nada (RNF02); falhas são reentregues e terminam na DLQ, visíveis por alarme; o fan-out do `fiapx-video-eventos` (Processador e Notificação) não exige que o Vídeos conheça os consumidores; código e Terraform reaproveitados da Fase 4.
- **Negativas e riscos:** entrega pelo menos uma vez e sem ordem, o que obriga idempotência e guardas de estado em todo consumidor; código próprio de polling para manter; LocalStack necessário para testar localmente.
- **Validação:** tópicos no ar e filtro por `type` conferido na F3 (T3.03); fluxo real na F5; teste de pico com 0 perdas na F8.
