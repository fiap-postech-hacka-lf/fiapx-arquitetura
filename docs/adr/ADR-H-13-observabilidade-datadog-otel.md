# ADR-H-13: Observabilidade com Datadog e OpenTelemetry

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.17)
- **Escopo:** `fiapx-infra` (collector, dashboards e monitores) e os 3 serviços
- **Origem:** decisão #10 do plano, ADR-F4-10 (adaptada), anti-padrão 17 do [projeto base](../discovery/projeto-base.md), RNF11

## Contexto

O PRD pede monitoramento. O fluxo de um vídeo atravessa 3 serviços e 4 filas; sem correlação, uma falha no meio é invisível (o protótipo só tem `fmt.Println`). O trial do Datadog dura cerca de 14 dias e precisa cobrir a F9 e a gravação. O Academy não permite a role da integração com o CloudWatch.

## Decisão

- **Coleta:** agente Java do OpenTelemetry injetado pelo operador (`Instrumentation`) → collector em DaemonSet → exporter do Datadog. Tags `env`, `service` e `version`.
- **Traces através das filas:** o `traceparent` do envelope ([eventos](../contratos/eventos.md#3-envelope)) é restaurado na publicação pelo outbox, como na Fase 4.
- **Logs JSON** com `correlationId`, `videoId`, `messageId` e `usuarioId` (nunca e-mail nem URL assinada).
- **Métricas de negócio** (Micrometer): vídeos por status, `fiapx.processamento.duracao`, `fiapx.videos.resultado_tardio`, `fiapx.dlq.profundidade{fila}`, e-mails enviados e atraso das mensagens.
- **Dashboard "Fluxo de vídeos" e monitores** (DLQ > 0, falhas > 0, fila acima do limiar por 10 min) **como código**, aplicados por script.
- **Trial ativado no início da F9**, só se a gravação couber até ~12 dias depois. **Plano B:** Prometheus + Grafana.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Prometheus + Grafana no cluster | Mais pods num cluster pequeno; traces exigiriam também Tempo ou Jaeger; dashboards perdidos a cada janela sem armazenamento persistente. Fica como plano B |
| CloudWatch (Container Insights, X-Ray) | O agente e a integração precisam de roles que o Academy não permite criar; traces através do SNS/SQS ficariam parciais |

## Consequências

- **Positivas:** um trace mostra os 3 serviços; o código e os JSONs da Fase 4 são reaproveitados; o agente não exige código de instrumentação.
- **Negativas e riscos:** dependência do trial (janela de ~14 dias); o agente pesa no cluster (requests medidos na RFC-F4-03); nada do Datadog existe fora da F9 e da gravação.
- **Validação:** trace Vídeos → Processador → Vídeos → Notificação, dashboard e 3 monitores aplicados por script (F9).
