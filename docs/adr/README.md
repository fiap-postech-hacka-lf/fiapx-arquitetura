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

| ADR | Decisão | Status |
|---|---|---|
| [ADR-H-01](ADR-H-01-servicos-e-repositorios.md) | 3 serviços (Vídeos, Processador, Notificação) e 6 repositórios; Cognito e S3 comprados | Aceita |
| ADR-H-02 a H-08 | Arquitetura: mensageria, upload, identidade, escala, bancos, cache, outbox | A escrever (T1.16) |
| [ADR-H-09](ADR-H-09-estados-erros-e-reconciliacao.md) | Vídeos como fonte da verdade do status; transições idempotentes com `tentativa`; erros permanentes × transitórios; reconciliação 1 h / 2 h / 1 h | Proposta |
| ADR-H-10 a H-16 | Plataforma: frontend, notificação, pipeline, observabilidade, tópicos, Java + ffmpeg, retenção | A escrever (T1.17) |

## RFCs

Em [`../rfc/`](../rfc/).

| RFC | Tema | Status |
|---|---|---|
| [RFC-H-02](../rfc/RFC-H-02-catalogo-de-eventos.md) | Catálogo de eventos versionado: envelope, 5 mensagens + `ObjectCreated`, tópico por produtor, fila por consumidor, sem e-mail no evento (QD-03), upload confirmado pelo S3 (QD-04) | Aprovada (v1) |
