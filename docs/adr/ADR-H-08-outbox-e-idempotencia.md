# ADR-H-08: Outbox no Vídeos, publicação direta no Processador e consumidores idempotentes

- **Status:** Aceita para o Vídeos e para o Processador (a parte da Notificação é revalidada na F6)
- **Data:** 2026-12-05 (F1, T1.16). Revisões: 2026-12-19 (F4, T4.16: aceita para o Vídeos; F5, T5.11: aceita para o Processador)
- **Escopo:** `fiapx-videos`, `fiapx-processador`, `fiapx-notificacao`
- **Origem:** ADR-F4-04 (adaptada), pergunta QD-06, hot spot HS-04, [catálogo de eventos](../contratos/eventos.md#7-regras-do-produtor-e-do-consumidor)

## Contexto

Quando o Vídeos muda o status, ele precisa publicar um evento (`VideoProntoParaProcessar`, `VideoFalhou`). Gravar no banco e publicar no SNS são duas operações: se uma der certo e a outra não (dual write), o vídeo fica em `NA_FILA` sem ninguém processar, ou um e-mail sai para uma falha que não foi gravada. O SQS entrega pelo menos uma vez, então todo consumidor recebe duplicatas. O Processador não tem banco (ADR-H-06).

## Decisão

- **Vídeos: transactional outbox.** O evento é gravado na tabela `outbox` na **mesma transação** da transição de status; um relay (a cada 1 s, `FOR UPDATE SKIP LOCKED`, seguro com 2 réplicas) publica e marca `publicado_em`. Sem limite de tentativas: com a credencial do Academy expirada, as mensagens esperam. Código do template da Fase 4.
- **Processador: publicação direta, sem outbox (QD-06).** Ele publica o resultado no SNS e **só apaga a mensagem de entrada depois** de publicar. Se a publicação falhar, o SQS entrega de novo, e o job é refeito. A duplicata é inofensiva: a chave do zip é determinística, e o Vídeos descarta repetições.
- **Consumidores idempotentes:**
  - Vídeos: `mensagem_processada` (PK `message_id`) inserida na mesma transação do efeito, mais as guardas de estado e de `tentativa` (ADR-H-09). O `ObjectCreated` não tem `messageId` nosso e é idempotente só pela guarda do T2;
  - Notificação: `fiapx-notificacoes` por `messageId`, consultado antes de enviar e gravado depois do aceite do SMTP;
  - Processador: refazer o job dá o mesmo resultado na mesma chave.
- `mensagem_processada` e o outbox publicado são limpos depois de 14 dias (retenção máxima do SQS).

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Publicação direta no Vídeos (dual write) | Perde ou inventa eventos quando o banco e o SNS divergem; viola o RNF02 |
| CDC (Debezium lendo o WAL do PostgreSQL) | Kafka Connect ou outro processo a mais, e configuração de replicação lógica no RDS, para o que o outbox faz com uma tabela |
| Outbox em DynamoDB no Processador (QD-06) | Põe um banco num worker sem estado, sem transação de negócio para proteger: o resultado já está no S3 quando o evento é publicado |
| Resultado como objeto no S3, avisado pelo `ObjectCreated` (QD-06) | Mistura arquivo com mensagem, perde o envelope e o filtro, e deixa o `ProcessamentoIniciado` sem caminho |

## Consequências

- **Positivas:** nenhum evento perdido nem inventado no Vídeos; o Processador continua stateless; duplicatas não têm efeito em nenhum consumidor (HS-04).
- **Negativas e riscos:** o evento sai com até ~1 s de atraso (relay); a Notificação pode duplicar um e-mail se o pod morrer entre o envio e o registro (aceito); o Processador pode refazer um job inteiro se só a publicação falhar.
- **Validação:** **Vídeos (F4, feito):** o `OutboxPublisherIT` e o `SnsSqsPublicadorIT` provam a publicação no SNS com os atributos `type` e `version`; o `ResultadosIT` cobre mensagem repetida (um efeito só), `Iniciado` atrasado, resultado tardio, `chaveZip` de outro vídeo e o lock otimista; na janela de 2026-12-19, `VideoProntoParaProcessar` e `VideoFalhou` chegaram à fila observadora pelo outbox, sem e-mail. **Processador (F5, feito):** `ProcessamentoConcluido` e `ProcessamentoFalhou` são publicados antes de a mensagem ser apagada (os testes do caso de uso cobrem a falha de publicação como transitória: a mensagem não é apagada); o último recebimento publica `ERRO_INTERNO` com `permanente: false`; refazer o job dá o mesmo zip na mesma chave `zips/{usuarioId}/{videoId}/frames.zip`; `ProcessamentoIniciado` sai em todo recebimento e uma falha ao publicá-lo só gera log. Na janela de 2026-12-19, o reprocessamento do vídeo corrompido (tentativa 2) deixou o histórico da tentativa 1 intacto. **Pendente:** Notificação (F6) e o caos "Vídeos parado enquanto chegam resultados" (F8).
