# ADRs do FIAP X (Hackathon Fase 5)

Decisões de arquitetura transversais do FIAP X. As decisões específicas de um serviço ficam no `docs/adr/` do próprio repositório do serviço.

## Formato

- **Numeração:** `ADR-H-NN`, no arquivo `ADR-H-NN-titulo-curto.md`.
- **Seções:** Status · Data · Escopo · Origem · Contexto · Decisão · Alternativas consideradas · Consequências.
- **Tamanho:** na F1, no máximo 1 página. O detalhe entra na fase que implementa a decisão, como uma revisão da ADR.
- **Status:**
  - **Proposta:** escrita no discovery, ainda não validada;
  - **Aceita:** validada pela PoC, pelo teste ou pela evidência indicada em "Validação";
  - **Substituída por ADR-H-XX:** a decisão mudou; a ADR antiga fica no repositório com o link para a nova.

## Template

```markdown
# ADR-H-NN: <título>

- **Status:** Proposta | Aceita | Substituída por ADR-H-XX
- **Data:** AAAA-MM-DD (F1). Revisões: <data e fase>
- **Escopo:** transversal | <repositório>
- **Origem:** <decisão do plano, pergunta QD-NN, PoC>

## Contexto
<3–6 linhas: problema, forças, restrições do PRD e do Academy>

## Decisão
<o que foi decidido, em itens>

## Alternativas consideradas
| Alternativa | Por que não |
|---|---|

## Consequências
- Positivas: …
- Negativas e riscos: …
- Validação: <PoC, teste ou evidência que confirma, e em qual fase>
```

## Índice

As ADRs ficam como **Proposta** até a fase da coluna "Validação" confirmar a decisão. Aceitas até a F3: H-01 e H-14; na F4: H-03, H-04, H-08 (Vídeos) e H-09; na F5: H-05, H-15 e H-08 (Processador).

| ADR | Decisão | Status | Validação |
|---|---|---|---|
| [ADR-H-01](ADR-H-01-servicos-e-repositorios.md) | 3 serviços (Vídeos, Processador, Notificação) e 6 repositórios; Cognito e S3 comprados | Aceita | F4–F6 (serviços no ar) |
| [ADR-H-02](ADR-H-02-mensageria-sns-sqs.md) | Processamento assíncrono com SNS + SQS: tópico por produtor, fila e DLQ por consumidor, filtro por `type` | Proposta | F3 · F5 · F8 |
| [ADR-H-03](ADR-H-03-upload-e-download-pre-assinados.md) | Upload e download direto no S3 por URL pré-assinada (PUT, ≤ 15 min, tamanho e `If-None-Match` assinados, chave com UUID) | Aceita | T3.09 · F4 |
| [ADR-H-04](ADR-H-04-identidade-cognito.md) | Cognito + JWT authorizer nativo no lugar do Identity e do Lambda Authorizer da Fase 4; plano B documentado | Aceita | T3.05 · T3.08 · F4 |
| [ADR-H-05](ADR-H-05-escala-do-worker-keda.md) | KEDA escala o Processador pela fila; 1 vídeo por pod; heartbeat de visibilidade | Aceita | T3.02 · T3.10 · F5 · F8 |
| [ADR-H-06](ADR-H-06-banco-por-servico.md) | PostgreSQL no Vídeos, DynamoDB na Notificação, Processador sem banco | Proposta | F4 · F6 |
| [ADR-H-07](ADR-H-07-sem-redis.md) | Sem Redis: lista por índice no PostgreSQL, sem cache | Proposta | F8 (RNF03) |
| [ADR-H-08](ADR-H-08-outbox-e-idempotencia.md) | Outbox no Vídeos; Processador publica direto (QD-06); consumidores idempotentes | Aceita (Vídeos e Processador) | F4 · F5 · F6 · F8 |
| [ADR-H-09](ADR-H-09-estados-erros-e-reconciliacao.md) | Vídeos como fonte da verdade do status; transições idempotentes com `tentativa`; erros permanentes × transitórios; reconciliação 1 h / 2 h / 1 h; erros da API em `problem+json` | Aceita | F4 · F8 |
| [ADR-H-10](ADR-H-10-frontend-react-nginx.md) | React + Vite + Mantine em nginx no EKS, na mesma origem da API | Proposta | F7 |
| [ADR-H-11](ADR-H-11-notificacao-smtp-gmail.md) | E-mail pelo SMTP do Gmail atrás do `EnvioEmailPort`; Mailpit no local | Proposta | T3.11 · F6 |
| [ADR-H-12](ADR-H-12-pipeline-padrao-e-ruleset.md) | Reusable workflows `@v1`, QG do SonarCloud bloqueante, ruleset com 0 aprovações | Proposta | F2 |
| [ADR-H-13](ADR-H-13-observabilidade-datadog-otel.md) | Datadog + OpenTelemetry, trial na F9; plano B Prometheus + Grafana | Proposta | F9 |
| [ADR-H-14](ADR-H-14-topicos-no-infra-e-ssm.md) | Tópicos SNS no `fiapx-infra`; fila e assinatura com o consumidor; parâmetros no SSM | Aceita | F3 |
| [ADR-H-15](ADR-H-15-java-e-ffmpeg.md) | Processador em Java 21 chamando o binário do ffmpeg por `ProcessBuilder` | Aceita | T3.10 · F5 |
| [ADR-H-16](ADR-H-16-retencao-por-lifecycle.md) | Retenção de 7 dias pelo lifecycle do S3; 410 pela data, sem mudar o status | Proposta | F4 |

## RFCs

Em [`../rfc/`](../rfc/).

| RFC | Tema | Status |
|---|---|---|
| [RFC-H-01](../rfc/RFC-H-01-capacidade-e-custo.md) | Capacidade e custo no Academy: 3 nós, 4 workers do Processador, tempos de subida e custo por hora | Aprovada |
| [RFC-H-02](../rfc/RFC-H-02-catalogo-de-eventos.md) | Catálogo de eventos versionado: envelope, 5 mensagens + `ObjectCreated`, tópico por produtor, fila por consumidor, sem e-mail no evento (QD-03), upload confirmado pelo S3 (QD-04) | Aprovada (v1) |
