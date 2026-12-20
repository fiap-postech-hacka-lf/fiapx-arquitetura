# Catálogo de eventos

> **Pergunta que este documento responde:** quais mensagens circulam entre os serviços, com que formato, por qual tópico e fila, e o que o produtor e o consumidor devem garantir.
> **Base:** a A5 do plano, o [event storming](../discovery/event-storming.md), os [estados do vídeo](../discovery/estados-do-video.md) e as perguntas QD-03 e QD-04. A justificativa das escolhas está na [RFC-H-02](../rfc/RFC-H-02-catalogo-de-eventos.md).
> **Contratos executáveis:** [`envelope.schema.json`](envelope.schema.json), um `<Tipo>.v1.schema.json` por mensagem e um exemplo válido por mensagem em [`exemplos/`](exemplos/). Os exemplos são as fixtures dos testes de contrato nas fases F4–F6. Para validar: `scripts/validar-contratos.sh` (seção 10).

## 1. Visão geral

```mermaid
flowchart LR
  S3[("S3<br/>fiapx-videos-accountId")]:::ext
  VID["Vídeos"]:::svc
  PROC["Processador"]:::svc
  NOT["Notificação"]:::svc
  TV{{"fiapx-video-eventos<br/>[SNS]"}}:::top
  TP{{"fiapx-processamento-eventos<br/>[SNS]"}}:::top
  QU[["fiapx-videos-uploads"]]:::fila
  QP[["fiapx-processamento"]]:::fila
  QR[["fiapx-videos-resultados"]]:::fila
  QN[["fiapx-notificacao"]]:::fila

  S3 -. "ObjectCreated<br/>(prefixo videos/)" .-> QU -.-> VID
  VID -. "outbox" .-> TV
  TV -. "type = VideoProntoParaProcessar" .-> QP -.-> PROC
  TV -. "type = VideoFalhou" .-> QN -.-> NOT
  PROC -. "direto" .-> TP
  TP -. "type = Iniciado, Concluido, Falhou" .-> QR -.-> VID

  classDef svc fill:#1168bd,stroke:#0b4884,color:#fff
  classDef top fill:#ffd8a8,stroke:#e8590c,color:#000
  classDef fila fill:#d0ebff,stroke:#1864ab,color:#000
  classDef ext fill:#6b6b6b,stroke:#4a4a4a,color:#fff
```

- Toda fila tem uma DLQ `<fila>-dlq` (seção 6), omitida no diagrama.
- **Eventos vão para o tópico do produtor**, e cada consumidor assina com a própria fila e um filtro pelo atributo `type`, como na ADR-F4-03. Não há comandos: o `VideoProntoParaProcessar` é um fato ("o vídeo está pronto"), e o Processador decide o que fazer com ele.
- O `ObjectCreated` vai do S3 **direto** para a fila do Vídeos, sem SNS e sem o nosso envelope: tem um único consumidor e o formato é da AWS (seção 5).

## 2. Mensagens

| Mensagem | v | Produtor | Publica em | Fila → consumidor | Filtro da assinatura | O que o consumidor faz | Schema |
|---|---|---|---|---|---|---|---|
| `ObjectCreated` (S3) | — | S3 | Notificação do bucket | `fiapx-videos-uploads` → Vídeos | `s3:ObjectCreated:*`, prefixo `videos/` | T2: `AGUARDANDO_UPLOAD` → `NA_FILA` e publica `VideoProntoParaProcessar` | [S3ObjectCreated](S3ObjectCreated.schema.json) |
| `VideoProntoParaProcessar` | 1 | Vídeos (outbox) | `fiapx-video-eventos` | `fiapx-processamento` → Processador | `{"type": ["VideoProntoParaProcessar"]}` | Executa o job da tentativa | [v1](VideoProntoParaProcessar.v1.schema.json) |
| `ProcessamentoIniciado` | 1 | Processador | `fiapx-processamento-eventos` | `fiapx-videos-resultados` → Vídeos | `{"type": ["ProcessamentoIniciado", "ProcessamentoConcluido", "ProcessamentoFalhou"]}` | T3: `NA_FILA` → `PROCESSANDO` | [v1](ProcessamentoIniciado.v1.schema.json) |
| `ProcessamentoConcluido` | 1 | Processador | `fiapx-processamento-eventos` | `fiapx-videos-resultados` → Vídeos | (a mesma assinatura) | T4: → `CONCLUIDO` | [v1](ProcessamentoConcluido.v1.schema.json) |
| `ProcessamentoFalhou` | 1 | Processador | `fiapx-processamento-eventos` | `fiapx-videos-resultados` → Vídeos | (a mesma assinatura) | T5: → `FALHOU` e publica `VideoFalhou` | [v1](ProcessamentoFalhou.v1.schema.json) |
| `VideoFalhou` | 1 | Vídeos (outbox) | `fiapx-video-eventos` | `fiapx-notificacao` → Notificação | `{"type": ["VideoFalhou"]}` | Busca o e-mail no Cognito e envia uma vez | [v1](VideoFalhou.v1.schema.json) |

Os eventos internos (`UploadSolicitado`, `VideoConcluido`, `ProcessamentoExpirado`, `NotificacaoEnviada`…) não saem do serviço que os gera: ficam no histórico, no registro de notificações ou no log ([linguagem ubíqua](../discovery/linguagem-ubiqua.md#5-eventos)).

## 3. Envelope

Toda mensagem nossa é um JSON com o envelope abaixo e o `payload` do tipo. Com a entrega raw (seção 6), o corpo da mensagem na fila é exatamente esse JSON.

| Campo | Obrigatório | Regra |
|---|---|---|
| `messageId` | sim | UUID gerado pelo produtor ao criar a mensagem (no Vídeos, ao gravar no outbox). Uma republicação da mesma linha do outbox mantém o `messageId`. É a chave de idempotência do consumidor |
| `type` | sim | Nome do tipo (`VideoFalhou`). Também vai no **atributo de mensagem** `type` (String), que o filtro da assinatura usa |
| `version` | sim | Versão do tipo (`1`). Também vai no atributo `version` (Number) |
| `correlationId` | sim | O id da requisição HTTP que iniciou a **tentativa atual** do vídeo (`POST /api/videos` na tentativa 1, `POST /reprocessar` nas seguintes), guardado em `videos.correlation_id`. Assim, uma busca por `correlationId` no Datadog mostra a tentativa inteira, inclusive o que aconteceu depois do `ObjectCreated` e da reconciliação, que não têm requisição HTTP |
| `causationId` | não | `messageId` da mensagem que causou esta. Ausente no `VideoProntoParaProcessar` (a causa é um `ObjectCreated` ou uma requisição) e no `VideoFalhou` por `TEMPO_ESGOTADO` (a causa é a reconciliação) |
| `occurredAt` | sim | Quando o fato aconteceu no produtor, em UTC |
| `producer` | sim | `fiapx-videos` ou `fiapx-processador`. Cada schema fixa o produtor do tipo |
| `videoId` | sim nos tipos v1 | Repete o `payload.videoId` para log e diagnóstico sem desserializar o payload |
| `traceparent` | não | Contexto W3C do span de publicação. Restaura o trace se a propagação automática se perder no SNS → SQS |

**O que mudou em relação à Fase 4:** saíram `sagaId` e `osId` (não há Saga, ADR-H-09); entraram `videoId` e `producer`.

## 4. Payloads

Os tipos e limites exatos estão nos schemas. A coluna "Origem" diz de onde o produtor tira o valor ([modelo de dados](../discovery/modelo-de-dados.md#6-rastreabilidade-dos-campos)).

### 4.1 `VideoProntoParaProcessar` v1 (Vídeos → Processador)

| Campo | Origem | Uso no Processador |
|---|---|---|
| `videoId` | `videos.id` | Chave do pacote de frames, logs |
| `usuarioId` | `videos.usuario_id` (`sub`) | Só para montar `zips/{usuarioId}/{videoId}/frames.zip`. Valor opaco, com padrão que impede `/` e `..` |
| `tentativa` | `videos.tentativa` | Devolvida em todos os eventos de resultado |
| `chaveVideo` | `videos.chave_video` | `GetObject` do arquivo original |
| `formato` | `videos.formato` | Comparado com o contêiner que o ffprobe encontrar. **Divergência não é erro** (um `.mkv` renomeado para `.mp4`): se o `format_name` está entre os 5 contêineres aceitos, o job segue, com um log WARN e a métrica `fiapx.processamento.formato_divergente`. Só um `format_name` fora da lista dá `FORMATO_NAO_SUPORTADO` |
| `tamanhoBytes` | `videos.tamanho_bytes` (tamanho real, do `ObjectCreated`) | Confere o espaço em disco antes de baixar |
| `fps` | Constante `1` (RP04) | Taxa de extração. Existe para evoluir o core sem criar um v2 |

### 4.2 `ProcessamentoIniciado` v1 (Processador → Vídeos)

`videoId`, `tentativa`, `iniciadoEm`. É publicado em **cada recebimento** da mensagem (o Vídeos ignora a repetição) e é informativo: se a publicação falhar, o job continua (estados, seção 5.2).

### 4.3 `ProcessamentoConcluido` v1 (Processador → Vídeos)

| Campo | Origem (no Processador) | Uso no Vídeos |
|---|---|---|
| `videoId`, `tentativa` | Mensagem recebida | Guarda da tentativa (T4) |
| `chaveZip` | Montada pelo Processador (dono do prefixo `zips/`), sempre `zips/{usuarioId}/{videoId}/frames.zip` | `videos.chave_zip`; base da URL de download. **O Vídeos confere** que é a chave do próprio vídeo: se não for, a mensagem não é aplicada, volta pela fila e vai para a DLQ |
| `qtdFrames` | PNGs gerados | `videos.qtd_frames`; aparece na lista |
| `duracaoSegundos` | ffprobe | `videos.duracao_segundos`; aparece no detalhe |
| `tamanhoZipBytes` | Tamanho do zip enviado e conferido com `HeadObject` | `videos.tamanho_zip_bytes`; aparece no detalhe |
| `concluidoEm` | Relógio do Processador | Informativo. O Vídeos grava o próprio `concluido_em` ao aplicar a transição, e é dele que sai o `expiraEm` |

O evento só é publicado **depois** que o zip está no S3 e foi conferido. A mensagem de entrada só é apagada depois da publicação.

### 4.4 `ProcessamentoFalhou` v1 (Processador → Vídeos)

`videoId`, `tentativa`, `codigoErro`, `permanente`, `falhouEm`.

- `codigoErro`: um dos 6 códigos que o Processador detecta (`VIDEO_INVALIDO`, `FORMATO_NAO_SUPORTADO`, `DURACAO_EXCEDIDA`, `SEM_FRAMES`, `ARQUIVO_EXPIRADO`, `ERRO_INTERNO`). O `TEMPO_ESGOTADO` é da reconciliação do Vídeos e nunca vem daqui.
- `permanente`: `false` **somente** com `ERRO_INTERNO` (erro transitório no último recebimento, HS-09). O schema impõe essa regra.
- **Sem detalhe técnico:** o stderr do ffmpeg e a exceção ficam só no log do Processador, com `videoId` e `correlationId`.

### 4.5 `VideoFalhou` v1 (Vídeos → Notificação)

| Campo | Origem | Uso na Notificação |
|---|---|---|
| `videoId` | `videos.id` | Registro de notificações, log |
| `usuarioId` | `videos.usuario_id` | `AdminGetUser` no Cognito para obter o e-mail (QD-03) |
| `nomeArquivo` | `videos.nome_arquivo` | Assunto e corpo do e-mail, **escapado** (CA06.3) |
| `codigoErro` | `videos.codigo_erro` | Texto legível do motivo (tabela 5.1 dos [estados](../discovery/estados-do-video.md#51-códigos-de-erro)) |
| `tentativa` | `videos.tentativa` | Log; "tentativa 2" no e-mail, quando maior que 1 |
| `reprocessavel` | Regra do Vídeos (HS-10 e validade do original) | Decide se o e-mail convida a reprocessar. A Notificação não repete a regra |
| `falhouEm` | `videos.atualizado_em` da transição | Data no e-mail |

**Sem e-mail e sem texto pronto.** O `email` e o `motivoLegivel` da A5 saíram: o e-mail vem do Cognito (QD-03), e o texto é montado pela Notificação a partir do código. O schema **recusa** um payload com `email`, para que um dado pessoal não volte ao evento por engano.

## 5. `ObjectCreated` do S3 (QD-04)

**Decisão (QD-04):** o Vídeos fica sabendo que o arquivo original chegou pela **notificação nativa do S3** (`s3:ObjectCreated:*`, prefixo `videos/`) entregue na fila `fiapx-videos-uploads`. A confirmação não depende de o navegador continuar aberto. O endpoint `POST /api/videos/{id}/upload-concluido` fica no OpenAPI como **plano B** (`x-plano-b`), e só é implementado se a PoC T3.09 mostrar que a notificação não funciona no Academy.

O formato é da AWS e não é versionado por nós. O [`S3ObjectCreated.schema.json`](S3ObjectCreated.schema.json) cobre só os campos que o adapter lê, e o [exemplo](exemplos/S3ObjectCreated.json) é a fixture do teste do adapter.

**Regras do adapter** (camada anticorrupção, relação R5 dos [contextos](../discovery/contextos.md#21-relações)):

1. Uma mensagem pode ter vários `Records`: cada um é tratado separadamente.
2. A `key` vem **URL-encoded**: decodificar antes de analisar.
3. A chave precisa seguir `videos/{usuarioId}/{videoId}/original.{ext}`. Uma chave fora do padrão, sem vídeo correspondente ou de outro usuário é **ignorada e registrada em log** (HS-14), e a mensagem é apagada.
4. O `s3:TestEvent`, que o S3 envia ao configurar a notificação, não tem `Records`: é apagado sem log de erro.
5. O `size` real é gravado em `tamanho_bytes` (deve ser igual ao assinado).
6. **Idempotência pela guarda de estado:** o `ObjectCreated` não tem um `messageId` nosso. A guarda do T2 (só sai de `AGUARDANDO_UPLOAD`) faz um segundo aviso do mesmo objeto não ter efeito. A tabela `mensagem_processada` não é usada nesta fila.
7. Depois da transição, o domínio só vê `UploadConcluido(videoId, usuarioId, tamanhoBytes)`; o formato da AWS não passa do adapter.

## 6. Topologia e configuração

### 6.1 Tópicos SNS

| Tópico | Tipo | Dono do Terraform | Publicado por | Parâmetro SSM com o ARN |
|---|---|---|---|---|
| `fiapx-video-eventos` | Standard | `fiapx-infra` (stack `mensageria`) | Vídeos (relay do outbox) | `/fiapx/mensageria/video-eventos-arn` |
| `fiapx-processamento-eventos` | Standard | `fiapx-infra` (stack `mensageria`) | Processador | `/fiapx/mensageria/processamento-eventos-arn` |

Os tópicos são o contrato e nascem antes dos serviços. Assim nenhum serviço depende do `apply` de outro, e o ciclo Vídeos ⇄ Processador da Fase 4 não aparece (ADR-H-14, escrita na T1.17).

### 6.2 Filas

**Regra:** o **consumidor** cria a fila, a DLQ, a queue policy e a assinatura com filtro no próprio `infra/`, lendo o ARN do tópico no SSM.

| Fila | Dono (consumidor) | Origem | Visibilidade | `maxReceiveCount` | DLQ | Observações |
|---|---|---|---|---|---|---|
| `fiapx-processamento` | `fiapx-processador` | `fiapx-video-eventos` | **5 min**, renovada por heartbeat enquanto o job roda | **3** | `fiapx-processamento-dlq` | Escala o worker pelo KEDA. Uma mensagem por vez por pod. O Processador lê o `maxReceiveCount` da `RedrivePolicy` da fila na partida, para saber qual é o último recebimento (HS-09) sem duplicar o valor na configuração |
| `fiapx-videos-resultados` | `fiapx-videos` | `fiapx-processamento-eventos` | 60 s | **5** | `fiapx-videos-resultados-dlq` | 5 porque um conflito de lock otimista (2 réplicas) devolve a mensagem sem erro real |
| `fiapx-videos-uploads` | `fiapx-videos` | Notificação do bucket | 60 s | 3 | `fiapx-videos-uploads-dlq` | A queue policy permite `s3.amazonaws.com` com `aws:SourceArn` do bucket e `aws:SourceAccount` |
| `fiapx-notificacao` | `fiapx-notificacao` | `fiapx-video-eventos` | 60 s | 3 | `fiapx-notificacao-dlq` | O timeout do SMTP (≤ 30 s) cabe na visibilidade |

**Valem para todas as filas:**

- Standard (não FIFO): a ordem é tratada pela máquina de estados, e a idempotência, pelo `messageId` (ADR-F4-03, ADR-H-08).
- Retenção de **14 dias** na fila e na DLQ (máximo do SQS). Um pico ou um serviço parado não perde mensagem (RNF02, RNF04).
- Criptografia **SSE-SQS** (chave gerenciada pelo SQS). Com SSE-KMS e a chave `aws/sqs`, o S3 e o SNS não conseguem publicar na fila.
- Long polling de 20 s.
- Assinaturas SNS → SQS com **`RawMessageDelivery = true`**: o corpo na fila é o envelope, sem o embrulho do SNS, e os atributos `type` e `version` chegam como atributos da mensagem SQS.
- Alarme de **DLQ > 0** em todas as DLQs (RNF11, F9).

## 7. Regras do produtor e do consumidor

### 7.1 Produtor

| Regra | Vídeos | Processador |
|---|---|---|
| Como publica | **Outbox** na mesma transação da transição; um relay publica e marca `publicado_em` (ADR-H-08) | **Direto** no SNS, sem outbox: ele não tem banco. Só apaga a mensagem de entrada depois de publicar o resultado; uma duplicata é inofensiva, porque a chave do zip é determinística e o Vídeos é idempotente (QD-06, decidida na T1.16) |
| Atributos SNS | `type` (String) e `version` (Number) em toda publicação | Idem |
| Validação | Os testes de contrato geram a mensagem pelo código de produção e validam contra o schema (F4) | Idem (F5) |

### 7.2 Consumidor

| Situação | O que faz |
|---|---|
| Sucesso | Apaga a mensagem **depois** de confirmar a transação (ou o envio do e-mail) |
| `messageId` já processado | Apaga sem efeito (Vídeos: `mensagem_processada`; Notificação: `fiapx-notificacoes` com `situacao = ENVIADA`) |
| Evento fora de ordem, repetido ou de tentativa antiga | Aplica a matriz da [máquina de estados](../discovery/estados-do-video.md#4-matriz-completa-estado--gatilho): ignora, registra em log e apaga |
| `type` ou `version` que o consumidor não conhece | Apaga e registra em log com nível WARN. É esperado durante a migração de uma versão (seção 8) |
| JSON inválido, envelope inválido ou payload fora do schema da versão conhecida | **Não apaga**: a mensagem volta e, ao atingir o `maxReceiveCount`, vai para a DLQ para diagnóstico |
| Erro transitório (banco, Cognito, SMTP) | Não apaga; o SQS entrega de novo depois da visibilidade |

Os consumidores aceitam campos desconhecidos no payload (leitor tolerante). É isso que permite acrescentar um campo opcional sem criar um v2.

## 8. Versionamento

As regras da Fase 4, mais o atributo `version` para o filtro:

1. **Campo novo entra só como opcional.** O consumidor antigo ignora o campo (seção 7), e a versão não muda.
2. **Mudança incompatível** (remover ou renomear campo, mudar tipo ou significado, tornar um campo obrigatório) cria o `v2`: novo arquivo `<Tipo>.v2.schema.json`, novo exemplo.
3. Durante a migração, o produtor **publica as duas versões** (duas mensagens, com `messageId` diferente). Cada consumidor processa a versão que conhece e descarta a outra (seção 7). Quando todos os consumidores migraram, o produtor para de publicar o v1. Se preciso, a assinatura passa a filtrar também por `version`.
4. Toda mudança de contrato passa por PR neste repositório, atualizando o schema, o exemplo e este catálogo, antes do PR no serviço.

## 9. Dados pessoais

- As filas, o outbox e os logs carregam só o `usuarioId` (o `sub`, um identificador opaco) e o `nomeArquivo`. **Nenhum e-mail** (QD-03).
- O e-mail existe só no Cognito e, por instantes, na memória da Notificação durante o envio. Ele não é gravado no `fiapx-notificacoes` nem registrado em log.
- O `nomeArquivo` é dado do usuário: os consumidores o tratam como texto não confiável (escape no e-mail, nunca vira caminho nem chave).

## 10. Como validar

```bash
scripts/validar-contratos.sh
```

O script roda o lint do OpenAPI (`redocly.yaml`) e valida cada `exemplos/<Tipo>.v1.json` contra o schema do tipo com o `ajv-cli` (draft 2020-12, `ajv-formats`, envelope referenciado). Também confere que cada exemplo em `exemplos/invalidos/` é **recusado**: e-mail no `VideoFalhou`, `ERRO_INTERNO` permanente, `usuarioId` com caminho e mensagem sem `producer`. Para validar um exemplo só:

```bash
npx -p ajv-cli@5 -p ajv-formats@3 ajv validate --spec=draft2020 -c ajv-formats --strict=false \
  -r docs/contratos/envelope.schema.json \
  -s docs/contratos/VideoFalhou.v1.schema.json -d docs/contratos/exemplos/VideoFalhou.v1.json
```

## 11. Decisões e hot spots

| Item | Decisão |
|---|---|
| **QD-03:** como a Notificação obtém o e-mail | Ela chama o `AdminGetUser` do Cognito pelo `sub`, com a LabRole, na hora do envio. O evento leva só o `usuarioId`. No ambiente local, o LocalStack Community não tem Cognito, então um adapter local do `DiretorioUsuariosPort` devolve um e-mail derivado do `usuarioId`, que cai no Mailpit. Decidido em 2026-12-05 |
| **QD-04:** como o upload é confirmado | `ObjectCreated` → `fiapx-videos-uploads`; `upload-concluido` como plano B. Decidido em 2026-12-05 |
| **QD-05:** PUT ou POST pré-assinado | O contrato aceita os dois (`upload.metodo`); a PoC T3.09 escolhe |
| **QD-06:** o Processador publica sem outbox | Recomendação mantida (seção 7); a decisão fica na ADR-H-08 (T1.16) |
| HS-02: e-mail fora do access token | Resolvido pela QD-03 |
| HS-04: mensagem duplicada | `messageId` + guardas de estado (seção 7); `ObjectCreated` só pela guarda (seção 5) |
| HS-14: `ObjectCreated` sem vídeo correspondente | Ignorado e registrado em log pelo adapter (seção 5) |
