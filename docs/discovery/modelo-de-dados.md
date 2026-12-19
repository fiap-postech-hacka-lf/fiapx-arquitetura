# Modelo de dados e propriedade

> **Pergunta que este documento responde:** o que cada serviço guarda, onde, com qual estrutura, e de onde vem cada campo da API e dos eventos.
> **Base:** os [contextos](contextos.md#3-propriedade-dos-dados-resumo) (propriedade), os [estados do vídeo](estados-do-video.md), o [OpenAPI](../contratos/videos.openapi.yaml) (T1.10) e o [catálogo de eventos](../contratos/eventos.md) (T1.11).
> **Decisões registradas em:** ADR-H-06 (banco por serviço) e ADR-H-07 (sem Redis), escritas na T1.16.
> **Status:** **preliminar.** O DDL vira o `V2__videos.sql` na T4.02; a tabela DynamoDB vira o Terraform da F6.

## 1. Visão geral

| Serviço | Armazenamento | Guarda | Por quê |
|---|---|---|---|
| Vídeos | **RDS PostgreSQL** (`db.t3.micro`, banco `videos`) | Vídeo, histórico de status, outbox e mensagens processadas | Fonte da verdade do status. Precisa de transação (transição + histórico + outbox juntos), consultas por dono com ordenação e paginação, e `UPDATE` condicional em lote para a reconciliação |
| Processador | **Nenhum banco**; disco temporário do pod (`emptyDir`) | Só arquivos de trabalho durante um job | O estado de negócio é do Vídeos; o arquivo original e o pacote de frames ficam no S3; a reentrega é controlada pelo SQS |
| Notificação | **DynamoDB** (`fiapx-notificacoes`) | Registro de notificações (idempotência) | Acesso só por chave, sem relação com outras tabelas, TTL nativo; não precisa de um segundo RDS, que custaria ~10 min de subida por janela e mais um banco para operar |
| — | **S3** (`fiapx-videos-<accountId>`) | Arquivos originais e pacotes de frames | Durável, barato, com upload e download direto pelo navegador (ADR-H-03) e lifecycle nativo (ADR-H-16) |
| — | **Cognito** (user pool) | Usuários: `sub`, `email`, senha | Comprado (ADR-H-04). O FIAP X não tem tabela de usuários |

## 2. Vídeos (PostgreSQL)

### 2.1 DDL preliminar

O `V1__mensageria.sql` (`outbox` e `mensagem_processada`) vem do template de serviço, copiado **sem mudança** do `fiap-soat-mecanica-os` da Fase 4. As tabelas de domínio começam no `V2`.

```sql
-- V1__mensageria.sql (template, igual à Fase 4)
create table outbox (
    id            uuid         primary key,
    message_id    uuid         not null unique,
    destino       varchar(100) not null,     -- nome lógico do destino (ex.: video-eventos)
    tipo          varchar(100) not null,
    envelope      jsonb        not null,
    criado_em     timestamptz  not null default now(),
    publicado_em  timestamptz,
    tentativas    int          not null default 0,  -- tentativas de publicação do relay (termo técnico do template)
    ultimo_erro   text
);
create index ix_outbox_pendentes on outbox (criado_em) where publicado_em is null;

create table mensagem_processada (
    message_id    uuid         primary key,
    tipo          varchar(100) not null,
    processada_em timestamptz  not null default now()
);
```

```sql
-- V2__videos.sql (final: o do fiapx-videos, T4.02, aplicado no RDS real na F4; só muda a caixa das palavras-chave)
create table videos (
    id                uuid         primary key,
    usuario_id        varchar(64)  not null,          -- sub do Cognito (dono)
    nome_arquivo      varchar(255) not null,          -- só exibição e e-mail; nunca vira chave
    formato           varchar(10)  not null,
    tamanho_bytes     bigint       not null,          -- declarado no POST; trocado pelo real no ObjectCreated
    chave_video       varchar(512) not null,
    chave_zip         varchar(512),
    status            varchar(30)  not null,
    codigo_erro       varchar(40),
    tentativa         int          not null default 1,
    qtd_frames        int,
    duracao_segundos  numeric(8,2),
    tamanho_zip_bytes bigint,
    correlation_id    varchar(100) not null,          -- da requisição que iniciou a tentativa atual
    criado_em         timestamptz  not null,
    atualizado_em     timestamptz  not null,          -- última MUDANÇA de status: base dos prazos da reconciliação
    concluido_em      timestamptz,
    version           bigint       not null default 0, -- lock otimista
    constraint uk_videos_chave_video unique (chave_video),
    constraint ck_videos_status    check (status in ('AGUARDANDO_UPLOAD','NA_FILA','PROCESSANDO','CONCLUIDO','FALHOU','EXPIRADO')),
    constraint ck_videos_formato   check (formato in ('mp4','mov','avi','mkv','webm')),
    constraint ck_videos_tamanho   check (tamanho_bytes between 1 and 524288000),
    constraint ck_videos_tentativa check (tentativa >= 1),
    constraint ck_videos_erro      check ((status = 'FALHOU') = (codigo_erro is not null)),
    constraint ck_videos_concluido check (status <> 'CONCLUIDO'
                                          or (chave_zip is not null and qtd_frames is not null and concluido_em is not null))
);

-- "Meus vídeos": lista paginada e total do dono
create index ix_videos_usuario_criado on videos (usuario_id, criado_em desc, id desc);
-- Limite de 10 em andamento por usuário (RP09)
create index ix_videos_usuario_em_andamento on videos (usuario_id)
    where status in ('AGUARDANDO_UPLOAD','NA_FILA','PROCESSANDO');
-- Reconciliação
create index ix_videos_status_atualizado on videos (status, atualizado_em)
    where status in ('AGUARDANDO_UPLOAD','NA_FILA','PROCESSANDO');

create table historico_status_video (
    id              bigserial    primary key,
    video_id        uuid         not null references videos (id),
    de              varchar(30),                      -- null na criação
    para            varchar(30)  not null,
    motivo          varchar(60)  not null,            -- gatilho: UploadSolicitado, UploadConcluido, ProcessamentoIniciado…
    codigo_erro     varchar(40),
    tentativa       int          not null,
    correlation_id  varchar(100) not null,
    message_id      uuid,                             -- mensagem que causou a transição, quando houver
    ocorrido_em     timestamptz  not null
);
create index ix_historico_video on historico_status_video (video_id, id);
```

**Na F4 (T4.02) o DDL não mudou:** o `V2__videos.sql` do `fiapx-videos` tem as mesmas colunas, restrições e índices acima, e o Flyway o aplicou no PostgreSQL 17.9 do RDS na janela de 2026-12-19. O que já divergia do detalhamento da F1:

- `duracao_segundos` e `tamanho_zip_bytes`: vêm do `ProcessamentoConcluido` e aparecem no detalhe do vídeo.
- `correlation_id` no vídeo e no histórico: liga todas as mensagens de uma tentativa ([eventos](../contratos/eventos.md#3-envelope), RFC-H-02 D2) e responde "quem pediu" no threat model (repúdio).
- `codigo_erro` e `message_id` no histórico; `motivo` obrigatório.
- `ix_videos_usuario_em_andamento`: o limite de 10 (RP09) é verificado em todo `POST /api/videos` e `POST /reprocessar`.
- `id desc` no índice da lista: desempate estável na paginação.
- Restrições `check` que repetem as regras da máquina de estados: um bug no domínio vira erro no banco, e não um dado inválido.

### 2.2 Campos derivados (não guardados)

| Campo | Regra | Onde aparece |
|---|---|---|
| `expiraEm` do pacote de frames | `concluido_em` + 7 dias (`fiapx.videos.retencao`) | API (lista, detalhe, 410 do download) |
| Validade do arquivo original | `criado_em` + 7 dias | Guarda do reprocessamento (≥ 3 h, HS-11) |
| `reprocessavel` | `status = FALHOU` e `codigo_erro` fora de `FORMATO_NAO_SUPORTADO`, `DURACAO_EXCEDIDA` e `ARQUIVO_EXPIRADO` e validade do original ≥ 3 h | API (detalhe) e `VideoFalhou` |
| Em andamento | `status` em `AGUARDANDO_UPLOAD`, `NA_FILA` ou `PROCESSANDO` | Limite RP09 |

### 2.3 Padrões de acesso

| # | Acesso | Quem usa | Consulta | Índice |
|---|---|---|---|---|
| 1 | Meus vídeos, paginado | `GET /api/videos` | `where usuario_id = ? order by criado_em desc, id desc limit ? offset ?` e `count(*)` do mesmo filtro | `ix_videos_usuario_criado` |
| 2 | Um vídeo do dono | Detalhe, download, reprocessar | `where id = ? and usuario_id = ?` (o filtro por dono está **na consulta**: outro usuário recebe 404) | PK |
| 3 | Histórico do vídeo | Detalhe | `where video_id = ? order by id` | `ix_historico_video` |
| 4 | Vídeos em andamento do usuário | `POST /api/videos`, reprocessar | `count(*) where usuario_id = ? and status in (…)` | `ix_videos_usuario_em_andamento` |
| 5 | Aplicar um evento | Consumidores das filas | `select` por `id`; `update … where id = ? and version = ?` | PK |
| 6 | Reconciliação | Job a cada 5 min | `update videos set status = …, atualizado_em = now() where status = ? and atualizado_em < ? returning id`, em lotes | `ix_videos_status_atualizado` |
| 7 | Mensagens a publicar | Relay do outbox | `where publicado_em is null order by criado_em` | `ix_outbox_pendentes` |
| 8 | Mensagem já processada? | Consumidores | `insert` em `mensagem_processada` na transação; violação de PK = repetida | PK |

**Limpeza:** linhas do `outbox` publicadas e do `mensagem_processada` com mais de 14 dias são apagadas por um job (F4). O prazo é a retenção máxima de uma mensagem no SQS: antes disso, uma reentrega ainda pode chegar. Os vídeos e o histórico não são apagados (não há exclusão de vídeo, RP08).

**Volume:** um vídeo gera 1 linha em `videos`, de 4 a 8 no histórico e 1 ou 2 no outbox. Mesmo o teste de pico (50 vídeos) e a demonstração ficam em milhares de linhas: cabe no `db.t3.micro` com 20 GB e dispensa cache (ADR-H-07).

## 3. Notificação (DynamoDB)

**Tabela `fiapx-notificacoes`**: `PAY_PER_REQUEST`, sem índice secundário, TTL no atributo `expiraEm`, sem PITR (o ambiente é recriado a cada janela, como na RFC-F4-02).

| Atributo | Tipo | Conteúdo |
|---|---|---|
| `messageId` | S | **Chave de partição.** O `messageId` do `VideoFalhou` |
| `videoId` | S | Para investigação |
| `usuarioId` | S | O `sub` do dono. **O e-mail não é gravado** (QD-03) |
| `tentativa` | N | A tentativa do vídeo que falhou |
| `codigoErro` | S | O motivo enviado |
| `situacao` | S | `ENVIADA` (`NotificacaoEnviada`) ou `FALHOU` (`NotificacaoNaoEnviada`) |
| `recebimentos` | N | Quantas vezes a mensagem foi recebida até o registro (o `receiveCount` do SQS) |
| `ultimoErro` | S | Só em `FALHOU`: a categoria do erro (ex.: `SMTP_AUTENTICACAO`, `COGNITO_USUARIO_INEXISTENTE`), sem dado pessoal |
| `registradoEm` | S | Data e hora do envio ou da desistência (ISO 8601) |
| `expiraEm` | N | Epoch em segundos: `registradoEm` + 30 dias (TTL) |

### 3.1 Padrões de acesso

| # | Acesso | Operação |
|---|---|---|
| 1 | Este `VideoFalhou` já foi enviado? | `GetItem` (`ConsistentRead`) por `messageId`. Se `situacao = ENVIADA`, apaga a mensagem sem enviar |
| 2 | Registrar o envio | `PutItem` com `situacao = ENVIADA`, depois do aceite do SMTP |
| 3 | Registrar a desistência | No último recebimento com erro, `PutItem` com `situacao = FALHOU`; a mensagem segue para a DLQ |

- Um registro `FALHOU` não impede um envio futuro: se a mensagem for reenviada da DLQ (redrive manual), o acesso 1 só pula quando a situação é `ENVIADA`.
- O e-mail é duplicado só se o pod morrer entre o aceite do SMTP e o `PutItem` ([sequências](../diagramas/sequencias.md#2-falha-do-ffmpeg-e-e-mail-ao-dono)). Uma reserva antes do envio (`PutItem` condicional com `ENVIANDO`) fecharia essa janela, mas criaria o problema oposto: um pod morto deixaria a reserva presa e o usuário sem e-mail. O duplicado raro é aceito.
- **Por que `messageId`, e não `videoId` + `tentativa`:** a máquina de estados já garante um único `VideoFalhou` por vídeo e tentativa, e a republicação do outbox mantém o `messageId`. A chave pelo `messageId` é a mesma regra de idempotência dos outros consumidores.
- **Nome do atributo:** o detalhamento da F1 chamava de `tentativas`; o nome passou a `recebimentos` para não confundir com a **tentativa** da linguagem ubíqua (o ciclo de processamento do vídeo).

## 4. Processador (sem banco)

O Processador não guarda nada entre mensagens. O que seria estado está em outro lugar:

| Informação | Onde fica |
|---|---|
| Qual vídeo processar e qual tentativa | Na mensagem `VideoProntoParaProcessar` |
| Quantas vezes a mensagem já foi recebida | No atributo `ApproximateReceiveCount` do SQS |
| O arquivo original e o resultado | No S3 (`chaveVideo` e `chaveZip`, determinística) |
| O status do vídeo | No Vídeos, que recebe os eventos de resultado |

**Disco de trabalho** (`emptyDir` montado em `/trabalho`, com `ephemeral-storage` limitado; o valor sai da RFC-H-01):

```text
/trabalho/{videoId}-{tentativa}/
  original.{ext}        # baixado do S3 (até 500 MB)
  frames/frame_0001.png # até 300 PNGs com teto de 1080p (RP03, RP05)
  frames.zip            # enviado para zips/{usuarioId}/{videoId}/frames.zip
```

- A pasta do job é apagada no fim, com sucesso ou com erro.
- Na partida, o worker apaga o que sobrou em `/trabalho`: o `emptyDir` sobrevive ao reinício do contêiner (OOM) dentro do mesmo pod.
- Pior caso: ≈ 2,3 GB por job (original + PNGs + zip), um job por pod ([requisitos](requisitos.md#2-regras-de-produto), QD-01).
- O zip usa os PNGs sem recompressão ou com compressão mínima: o PNG quase não comprime. A F5 escolhe o nível.
- A T5.04 prevê gerar o zip **em streaming** direto para o S3 (upload em partes), sem o `frames.zip` no disco. Com isso, o pior caso cai para ≈ 1,4 GB (original + PNGs). O dimensionamento acima vale para os dois jeitos.

## 5. S3

**Bucket `fiapx-videos-<accountId>`**, provisionado pelo `infra/` do `fiapx-videos` (dono da configuração). Cada prefixo tem um único contexto que o escreve ([contextos](contextos.md#3-propriedade-dos-dados-resumo)).

| Chave | Quem escreve | Como | Quem lê |
|---|---|---|---|
| `videos/{usuarioId}/{videoId}/original.{ext}` | O navegador, com a URL que o Vídeos assina | PUT ou POST pré-assinado, com tamanho e `Content-Type` assinados (QD-05) | O Processador (`GetObject`) |
| `zips/{usuarioId}/{videoId}/frames.zip` | O Processador | `PutObject` (upload em partes pelo SDK acima de ~100 MB) | O navegador, com a URL GET que o Vídeos assina |

- `{ext}` é a extensão em minúsculas (`mp4`, `mov`, `avi`, `mkv`, `webm`). O `nomeArquivo` do usuário nunca entra na chave.
- A chave do zip não muda entre entregas nem entre tentativas: uma nova tentativa sobrescreve o pacote.
- Dentro do zip: `frame_0001.png`, `frame_0002.png`… na raiz.

| Configuração | Valor | Por quê |
|---|---|---|
| Acesso público | **Bloqueado** (as 4 opções do Block Public Access); `BucketOwnerEnforced` (sem ACL) | Bucket privado: só URL pré-assinada (RNF07) |
| Criptografia | **SSE-S3** | Criptografia em repouso sem política de chave KMS para manter |
| Só HTTPS | Política do bucket nega `aws:SecureTransport = false` | URLs e SDK sempre por TLS |
| Versionamento | **Desligado** | O reprocessamento sobrescreve o zip; com versionamento, as versões antigas ficariam guardadas até uma regra de versões antigas, sem uso |
| Lifecycle | Expirar objetos com **7 dias** nos prefixos `videos/` e `zips/`; abortar upload em partes incompleto após 1 dia | RP06, ADR-H-16. A API decide o 410 pela data, sem consultar o objeto (HS-12) |
| Notificação | `s3:ObjectCreated:*` com prefixo `videos/` → fila `fiapx-videos-uploads` | QD-04 ([eventos](../contratos/eventos.md#5-objectcreated-do-s3-qd-04)) |
| CORS | Origem: o domínio do API Gateway (onde o frontend é servido) e, no ambiente local, o do Vite; métodos `PUT`, `POST` e `GET`; cabeçalhos `Content-Type` e os `x-amz-*` assinados; expõe `ETag` | O navegador fala direto com o S3, que é outra origem |

## 6. Rastreabilidade dos campos

### 6.1 API (OpenAPI do Vídeos)

| Campo da API | Origem |
|---|---|
| `VideoResumo.id` · `UploadEmitido.videoId` | `videos.id` (UUID gerado pelo serviço) |
| `nomeArquivo` | `videos.nome_arquivo` |
| `tamanhoBytes` | `videos.tamanho_bytes` |
| `status` | `videos.status` |
| `codigoErro` | `videos.codigo_erro` |
| `tentativa` | `videos.tentativa` |
| `criadoEm` · `atualizadoEm` · `concluidoEm` | `videos.criado_em` · `atualizado_em` · `concluido_em` |
| `qtdFrames` · `duracaoSegundos` · `tamanhoZipBytes` | `videos.qtd_frames` · `duracao_segundos` · `tamanho_zip_bytes` (do `ProcessamentoConcluido`) |
| `expiraEm` (vídeo) | Derivado: `concluido_em` + 7 dias (seção 2.2) |
| `VideoDetalhe.formato` | `videos.formato` |
| `VideoDetalhe.reprocessavel` | Derivado (seção 2.2) |
| `historico[]` (`de`, `para`, `motivo`, `codigoErro`, `tentativa`, `ocorridoEm`) | `historico_status_video` (colunas de mesmo nome) |
| `PaginaVideos.total` | `count(*)` do acesso 1 |
| `upload.*` · `Download.*` | Gerados na hora pelo presigner a partir de `chave_video` / `chave_zip`; não são guardados |
| `Problema.correlationId` | Id da requisição (cabeçalho `X-Correlation-Id` ou gerado) |

### 6.2 Eventos

| Evento | Campo | Origem no produtor | Destino no consumidor |
|---|---|---|---|
| Envelope | `messageId` | Gerado ao gravar no outbox (Vídeos) ou ao publicar (Processador) | `mensagem_processada.message_id`, `historico_status_video.message_id`, `fiapx-notificacoes.messageId` |
| Envelope | `correlationId` | `videos.correlation_id` (Vídeos); a mensagem recebida (Processador) | Logs; `historico_status_video.correlation_id` |
| `VideoProntoParaProcessar` | todos | `videos` (`id`, `usuario_id`, `tentativa`, `chave_video`, `formato`, `tamanho_bytes`); `fps` constante | Memória do job (Processador sem banco) |
| `ProcessamentoIniciado` | `videoId`, `tentativa` | Mensagem recebida | Guarda da transição T3 |
| `ProcessamentoIniciado` | `iniciadoEm` | Relógio do Processador | Log. O histórico usa o relógio do Vídeos (`ocorrido_em`) |
| `ProcessamentoConcluido` | `chaveZip`, `qtdFrames`, `duracaoSegundos`, `tamanhoZipBytes` | Resultado do job | `videos.chave_zip`, `qtd_frames`, `duracao_segundos`, `tamanho_zip_bytes` |
| `ProcessamentoConcluido` | `concluidoEm` | Relógio do Processador | Log. O `videos.concluido_em` é do relógio do Vídeos (base do `expiraEm`) |
| `ProcessamentoFalhou` | `codigoErro` | Classificação do erro (ACL do ffmpeg) | `videos.codigo_erro`, `historico_status_video.codigo_erro` |
| `ProcessamentoFalhou` | `permanente`, `falhouEm` | Classificação do erro; relógio | Log e métrica; não guardados |
| `VideoFalhou` | `videoId`, `usuarioId`, `nomeArquivo`, `codigoErro`, `tentativa` | `videos` | `fiapx-notificacoes` (menos o `nomeArquivo`) e o texto do e-mail |
| `VideoFalhou` | `reprocessavel` | Derivado (seção 2.2) | Texto do e-mail |
| `VideoFalhou` | `falhouEm` | `videos.atualizado_em` da transição | Texto do e-mail |
| `ObjectCreated` | `key`, `size` | S3 | `videos.id` (pela chave) e `videos.tamanho_bytes` |

## 7. Propriedade dos dados

| Dado | Dono (único que escreve) | Onde | Quem mais lê, e como |
|---|---|---|---|
| Vídeo (status, tentativa, chaves, métricas do processamento) | Vídeos | RDS: `videos` | O frontend, pela API, só os do próprio `sub`. O Processador e a Notificação recebem só o que vem nos eventos |
| Histórico de status | Vídeos | RDS: `historico_status_video` | O frontend, pelo detalhe |
| Outbox e mensagens processadas | Vídeos | RDS: `outbox`, `mensagem_processada` | Ninguém (o relay é do próprio Vídeos) |
| Arquivo original | Vídeos (o navegador grava com a URL que o Vídeos assina) | S3: `videos/` | O Processador, por `GetObject`, com a chave do evento |
| Pacote de frames | Processador | S3: `zips/` | O navegador, pela URL que o Vídeos assina com a `chaveZip` recebida |
| Arquivos de trabalho do job | Processador | `emptyDir` do pod | Ninguém; somem no fim do job |
| Registro de notificações | Notificação | DynamoDB: `fiapx-notificacoes` | Ninguém |
| Usuário (`sub`, `email`, senha) | Identidade (Cognito) | User pool | O Vídeos lê o `sub` do token. A Notificação lê o `email` por `AdminGetUser` (QD-03), sem guardar |
| Mensagens em trânsito | O produtor de cada mensagem | SNS + SQS (14 dias) | O consumidor da fila |

**Regra:** nenhum serviço lê o banco de outro nem escreve num prefixo do S3 que não é dele. Tudo o que um serviço precisa de outro chega por evento ou pela API.
