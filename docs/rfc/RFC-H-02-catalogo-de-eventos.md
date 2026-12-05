# RFC-H-02: Catálogo de eventos versionado

- **Status:** Aprovada (F1, 2026-12-05) para o v1. Revisada a cada versão nova de um tipo
- **Data:** 2026-12-05 (F1, T1.11)
- **Escopo:** `fiapx-videos`, `fiapx-processador`, `fiapx-notificacao` e a stack `mensageria` do `fiapx-infra`
- **Base:** A5 do plano, [ADR-H-01](../adr/ADR-H-01-servicos-e-repositorios.md) (comunicação entre serviços só por mensagens e S3), [ADR-H-09](../adr/ADR-H-09-estados-erros-e-reconciliacao.md) (estados e `tentativa`), [contextos](../discovery/contextos.md) (R1, R2 e R5), perguntas QD-03 e QD-04
- **Referência:** o catálogo em si (campos, filas, regras) está em [`contratos/eventos.md`](../contratos/eventos.md). Esta RFC registra **por que** ele é assim

## Resumo

Os 3 serviços conversam por **5 mensagens versionadas** e pelo aviso **`ObjectCreated`** do S3. Cada mensagem tem um envelope comum (adaptado da Fase 4) e um JSON Schema 2020-12 que valida o envelope e o payload juntos, com um exemplo que serve de fixture dos testes de contrato. Os eventos vão para o **tópico SNS do produtor** (2 tópicos, criados no `fiapx-infra`), e cada consumidor assina com a **própria fila, DLQ e filtro por `type`**. O `ObjectCreated` vai do S3 direto para a fila do Vídeos.

Duas decisões de produto entraram no contrato: o **`VideoFalhou` não leva o e-mail**, porque a Notificação o busca no Cognito pelo `sub` (QD-03), e a **chegada do arquivo é avisada pelo S3**, com um endpoint de plano B (QD-04).

## Problema

- O processamento é assíncrono e passa por 3 serviços. Sem um contrato escrito antes do código, cada serviço inventa o próprio formato, e os erros aparecem só na integração (F8), quando o EKS está ligado e custando.
- O SNS e o SQS entregam **pelo menos uma vez** e **sem ordem**. O contrato precisa carregar o que o consumidor usa para ser idempotente (`messageId`) e para descartar resultados velhos (`tentativa`).
- A A5 do plano punha o **e-mail no `VideoFalhou`**, tirado do claim `email` do token. O access token do Cognito não tem esse claim (HS-02), e o e-mail é um dado pessoal que passaria a viver no RDS, no outbox, na fila, na DLQ e nos logs.
- O contrato precisa evoluir (fps configurável, outros formatos de saída) sem parar os consumidores.

## Decisões

| # | Decisão | Por quê |
|---|---|---|
| D1 | **Envelope da Fase 4 adaptado:** mantém `messageId`, `type`, `version`, `correlationId`, `causationId`, `occurredAt`, `traceparent` e `payload`; sai `sagaId`/`osId`; entram `videoId` e `producer` | O template de serviço da Fase 4 (`SnsSqsPublicador`, `SqsConsumidor`) já lê esse formato. Não há Saga (ADR-H-09). O `videoId` no envelope permite logar e investigar sem desserializar o payload, e o `producer` mostra a origem numa DLQ que recebe de mais de um serviço |
| D2 | **`correlationId` por tentativa**, guardado no vídeo | O `ObjectCreated` e a reconciliação não têm requisição HTTP. Guardando o id da requisição que iniciou a tentativa, todas as mensagens dela ficam ligadas numa busca só |
| D3 | **Um schema por tipo que inclui o envelope** (`allOf` + `type`/`version`/`producer` fixos) e o payload em `$defs/payload` | Um único `ajv validate` confere o envelope, o payload e a coerência entre `type`, `version` e produtor. O consumidor que quiser só o payload usa o `$defs` |
| D4 | **Eventos no tópico do produtor; fila, DLQ e assinatura do consumidor; filtro por `type`** | O padrão da ADR-F4-03, já testado. Um tópico novo por produtor, não por tipo: 2 tópicos em vez de 5, e o fan-out do `fiapx-video-eventos` (Processador e Notificação) fica visível |
| D5 | **Tópicos no `fiapx-infra`**, ARNs no SSM | Os tópicos são o contrato e nascem antes dos serviços, então nenhum serviço depende do `apply` de outro. Na Fase 4, tópico no produtor e assinatura no consumidor criaram um ciclo de provisionamento (ADR-F4-03, F4-a). A ADR-H-14 (T1.17) formaliza |
| D6 | **QD-03: sem e-mail no evento.** A Notificação chama `AdminGetUser` (pelo `sub`) com a LabRole. O schema recusa um payload com `email` | Mantém o dado pessoal fora das filas e dos logs; o e-mail fica sempre atualizado; a API continua recebendo o access token, que é o uso correto |
| D7 | **Sem texto pronto no evento** (`motivoLegivel` saiu). O Vídeos manda `codigoErro` e `reprocessavel` | O texto é apresentação, e a Notificação é dona dele. O `reprocessavel` é regra do Vídeos (HS-10): mandá-lo pronto evita copiar a regra na Notificação |
| D8 | **QD-04: `ObjectCreated` → SQS**, sem SNS e sem envelope; adapter no Vídeos; `upload-concluido` como plano B | A confirmação não depende do navegador. Um único consumidor não justifica um tópico. O formato é da AWS, e a ACL impede que ele entre no domínio |
| D9 | **Versionamento:** campo novo só opcional; mudança incompatível cria `v2`, publicada junto com o `v1` até os consumidores migrarem; consumidor tolerante a campos novos e que descarta versões desconhecidas | As regras da Fase 4, que funcionaram. O atributo `version` deixa filtrar por versão se for preciso |
| D10 | **Exemplos válidos e inválidos versionados**, validados por `scripts/validar-contratos.sh` | Os exemplos válidos são as fixtures dos testes de contrato (F4–F6) e dos mocks; os inválidos provam as regras que mais importam (e-mail, `ERRO_INTERNO`, caminho no `usuarioId`) |

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| E-mail no `VideoFalhou`, gravado no upload (A5 do plano) | O access token não tem o `email`. Para obtê-lo, o Vídeos teria de chamar o Cognito ou receber o ID token, e o dado pessoal passaria a viver em 5 lugares. Fica como **plano B da QD-03** se a LabRole não puder chamar o `AdminGetUser`: o Vídeos chama o `GetUser` com o access token do próprio usuário no `POST /api/videos` |
| ID token como Bearer na API | O ID token serve para o cliente saber quem entrou, não para autorizar chamadas a uma API. O dado pessoal continuaria indo para a fila |
| Confirmação do upload só pelo frontend (`upload-concluido`) | Se o navegador fechar entre o fim do envio e a chamada, o vídeo expira com o arquivo já no S3 |
| S3 → EventBridge → SQS | Uma regra a mais para um único consumidor. A notificação nativa entrega direto na fila |
| S3 → SNS → SQS (fan-out do `ObjectCreated`) | Só o Vídeos consome. Se outro consumidor aparecer, a troca é de infraestrutura, sem mudar o adapter |
| Um tópico único `fiapx-eventos` para tudo | Todo consumidor dependeria do filtro para não receber o que não é dele, e um erro no filtro vira entrega cruzada. O tópico por produtor deixa o dono explícito |
| Um tópico por tipo de evento | 5 tópicos, 5 parâmetros SSM e mais assinaturas para ganhar o que o filtro por `type` já dá |
| Filas FIFO | A ordem é tratada pela máquina de estados e pela `tentativa`. O FIFO não substitui a idempotência (a deduplicação dura só 5 min) e não pode ser destino da notificação do S3 |
| Avro ou Protobuf com o Glue Schema Registry | Mais uma peça no Academy e outra serialização para 5 mensagens pequenas. O JSON Schema roda no CI e nos testes sem serviço nenhum |
| Documento AsyncAPI | Útil para gerar documentação e código, mas ninguém no projeto consumiria o artefato. O catálogo em Markdown com os schemas cobre o uso. Pode ser gerado depois a partir dos schemas |
| Payload com `additionalProperties: false` | Quebraria o consumidor antigo a cada campo opcional novo, o que contraria a regra D9 |

## Riscos e pontos abertos

| Risco ou ponto | Mitigação | Onde se resolve |
|---|---|---|
| A LabRole não ter permissão para `cognito-idp:AdminGetUser` | Testar na PoC do Cognito. Plano B na tabela acima (`GetUser` com o access token no Vídeos) | F3 (PoC do Cognito) |
| O LocalStack Community não tem Cognito | `DiretorioUsuariosPort` com um adapter local (e-mail derivado do `usuarioId`, para o Mailpit) e o adapter do Cognito testado com mock do SDK | F6 |
| A notificação do S3 não funcionar no Academy | Plano B `upload-concluido` (já no OpenAPI) | T3.09 |
| PUT ou POST pré-assinado | O contrato aceita os dois | T3.09 (QD-05) |
| O Processador publicar sem outbox | Recomendação: publicar direto e só apagar depois de publicar | T1.16 (ADR-H-08, QD-06) |
| O `maxReceiveCount` divergir entre o Terraform e o Processador | O Processador lê a `RedrivePolicy` da fila na partida | F5 |
| O exemplo divergir do código | Teste de contrato nos produtores e consumidores com os exemplos deste repositório | F4–F6 ([estratégia de testes](../discovery/estrategia-de-testes.md)) |

## Validação

- **F1:** `scripts/validar-contratos.sh` passa (exemplos válidos aceitos, inválidos recusados).
- **F3:** a PoC confirma a notificação `ObjectCreated` → SQS, o `AdminGetUser` com a LabRole e o filtro por `type` no SNS.
- **F4–F6:** os testes de contrato de cada serviço usam os exemplos deste repositório.
- **F8:** o teste ponta a ponta mostra um `correlationId` atravessando as 4 filas.
