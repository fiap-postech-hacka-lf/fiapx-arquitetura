# Diagramas de sequência

> **Pergunta que este documento responde:** como os serviços conversam no caminho feliz e nas falhas que mais importam.
> **Base:** a A6 do plano, revisada com a [ADR-H-01](../adr/ADR-H-01-servicos-e-repositorios.md) (3 serviços), os [estados do vídeo](../discovery/estados-do-video.md) (T1.08) e os [requisitos](../discovery/requisitos.md).
> **Convenções:** seta cheia (`->>`) é chamada síncrona; seta aberta (`-)`) é mensagem assíncrona. Os nomes seguem a [linguagem ubíqua](../discovery/linguagem-ubiqua.md) e as convenções de nomes da F1. Cada diagrama termina com **"O que garante"**.
> **Decisões da T1.11 refletidas aqui:** QD-03 (a Notificação busca o e-mail no Cognito pelo `sub`) e QD-04 (o upload é confirmado pelo `ObjectCreated` do S3). As mensagens e os campos estão no [catálogo de eventos](../contratos/eventos.md); as rotas, no [OpenAPI](../contratos/videos.openapi.yaml).

## 1. Caminho feliz

```mermaid
sequenceDiagram
  autonumber
  actor U as Navegador (frontend)
  participant COG as Cognito
  participant G as API Gateway
  participant V as Vídeos
  participant S3
  participant MQ as SNS + SQS
  participant P as Processador
  U->>COG: entra (e-mail e senha)
  COG-->>U: tokens (access token)
  U->>G: POST /api/videos {nomeArquivo, tamanhoBytes, contentType} + Bearer
  G->>G: JWT authorizer (assinatura, iss, exp, client_id)
  G->>V: encaminha
  V->>V: valida o token de novo, formato, tamanho e limite de 10 em andamento
  V->>V: cria o vídeo em AGUARDANDO_UPLOAD (tentativa 1) + histórico
  V-->>U: 201 {videoId, upload: {metodo, url, expiraEm}}
  U->>S3: envia o arquivo original pela URL pré-assinada (tamanho assinado)
  S3-)MQ: ObjectCreated na fila fiapx-videos-uploads
  MQ-)V: UploadConcluido
  V->>V: NA_FILA + outbox VideoProntoParaProcessar (mesma transação)
  V-)MQ: relay do outbox publica em fiapx-video-eventos
  MQ-)P: fila fiapx-processamento (o KEDA escala pela profundidade)
  P-)MQ: ProcessamentoIniciado em fiapx-processamento-eventos
  MQ-)V: fiapx-videos-resultados: PROCESSANDO
  P->>S3: baixa o arquivo original
  P->>P: ffprobe (duração até 5 min), ffmpeg 1 fps com teto de 1080p, zip
  P->>S3: envia zips/{usuarioId}/{videoId}/frames.zip
  P-)MQ: ProcessamentoConcluido {tentativa, chaveZip, qtdFrames}
  P->>MQ: apaga a mensagem da fila fiapx-processamento
  MQ-)V: CONCLUIDO, grava chaveZip, qtdFrames e concluido_em
  loop a cada 5 s enquanto houver vídeo em andamento
    U->>G: GET /api/videos
    G->>V: lista só os vídeos do sub do token
  end
  U->>G: GET /api/videos/{id}/download
  G->>V: encaminha
  V-->>U: 200 {url, expiraEm} (URL GET de até 15 min)
  U->>S3: baixa o pacote de frames
  Note over U,P: O que garante: RF02, RF03, RF04, RF05 · RNF03 (a API não processa nada na requisição) · RNF07 · ADR-H-02, ADR-H-03, ADR-H-08
```

## 2. Falha do ffmpeg e e-mail ao dono

```mermaid
sequenceDiagram
  autonumber
  participant P as Processador
  participant MQ as SNS + SQS
  participant V as Vídeos
  participant N as Notificação
  participant DDB as DynamoDB
  participant COG as Cognito
  participant GM as Gmail
  actor U as Usuário
  alt erro permanente (ex.: arquivo corrompido)
    P->>P: ffprobe falha: VIDEO_INVALIDO (stderr só no log)
    P-)MQ: ProcessamentoFalhou {tentativa, codigoErro, permanente: true}
    P->>MQ: apaga a mensagem (repetir não adianta)
  else erro transitório no 3º recebimento (HS-09)
    P-)MQ: ProcessamentoFalhou {codigoErro: ERRO_INTERNO, permanente: false}
    Note over P,MQ: não apaga: no próximo recebimento o SQS move a mensagem para a DLQ (alerta DLQ > 0)
  end
  MQ-)V: fiapx-videos-resultados
  V->>V: FALHOU + codigo_erro + outbox VideoFalhou (mesma transação)
  V-)MQ: VideoFalhou {videoId, usuarioId, nomeArquivo, codigoErro, tentativa} sem e-mail
  MQ-)N: fila fiapx-notificacao (filtro por type)
  N->>DDB: já existe registro para este messageId?
  alt já enviado
    N->>MQ: apaga a mensagem (duplicata)
  else novo
    N->>COG: AdminGetUser pelo usuarioId (sub): e-mail
    N->>N: monta o texto pelo codigoErro, com o nome do arquivo escapado
    N->>GM: envia por SMTP 587
    N->>DDB: grava o registro ENVIADA (TTL 30 dias)
    N->>MQ: apaga a mensagem
  end
  GM-)U: "Falha ao processar aula.mp4: não foi possível ler o vídeo"
  Note over N,GM: Gmail fora do ar: a mensagem não é apagada e volta. Depois de 3 recebimentos vai para a DLQ, com o registro FALHOU (NotificacaoNaoEnviada)
  Note over P,U: O que garante: RF06, RNF06 (e-mail em até 2 min) · CA06.2 (sem e-mail duplicado) · nenhum dado pessoal na fila (QD-03) · ADR-H-08, ADR-H-09, ADR-H-11
```

O e-mail só é duplicado se o pod da Notificação morrer entre o envio e a gravação do registro. É o preço do "pelo menos uma vez", e é aceito.

## 3. Worker morto no meio do processamento

```mermaid
sequenceDiagram
  autonumber
  participant Q as SQS fiapx-processamento
  participant P1 as Processador (pod 1)
  participant P2 as Processador (pod 2)
  participant S3
  participant V as Vídeos
  Q-)P1: VideoProntoParaProcessar (receiveCount 1)
  P1-)V: ProcessamentoIniciado: PROCESSANDO
  loop enquanto o job roda
    P1->>Q: heartbeat: estende a visibilidade (5 min)
  end
  P1--xP1: pod morto (OOM ou eviction): a mensagem não foi apagada, e o disco temporário se perde
  Note over Q: sem heartbeat, a visibilidade vence em até 5 min
  Q-)P2: a mesma mensagem (receiveCount 2)
  P2-)V: ProcessamentoIniciado: ignorado (já está PROCESSANDO)
  P2->>S3: baixa o arquivo original de novo
  P2->>S3: envia frames.zip na mesma chave (sobrescreve, se o pod 1 chegou a enviar)
  P2-)V: ProcessamentoConcluido: CONCLUIDO
  P2->>Q: apaga a mensagem
  opt o pod morre também no 3º recebimento
    Note over Q,V: o SQS move a mensagem para a DLQ sem evento (alerta DLQ > 0)
    V->>V: reconciliação: PROCESSANDO há mais de 1 h: FALHOU (TEMPO_ESGOTADO) + VideoFalhou
    Note over V: o fluxo segue como no diagrama 2, a partir do VideoFalhou
  end
  Note over Q,V: O que garante: RNF04 (nenhum estado no pod) · RNF02 (nada se perde) · HS-07 (chave determinística, Iniciado repetido ignorado) · ADR-H-05, ADR-H-09
```

## 4. Pico: 50 uploads em 1 minuto

```mermaid
sequenceDiagram
  autonumber
  participant K as k6 (50 usuários)
  participant G as API Gateway
  participant V as Vídeos (HPA 2 a 3)
  participant S3
  participant Q as SQS fiapx-processamento
  participant KE as KEDA
  participant P as Processador (1 a N)
  K->>G: 50× POST /api/videos (throttling 10 req/s, burst 50)
  G->>V: encaminha (1 vídeo por usuário: limite de 10 em andamento ok)
  V-->>K: 50× 201 rápidos (nenhum processamento na requisição)
  K->>S3: 50× envio do arquivo original (o S3 absorve a carga)
  S3-)V: 50× ObjectCreated (fila fiapx-videos-uploads)
  V-)Q: 50× VideoProntoParaProcessar (outbox)
  KE->>Q: lê a profundidade: 50
  KE->>P: escala até maxReplicas (≈ 4 a 5 em 3× t3.medium)
  Note over P: pods que não cabem ficam Pending, e as mensagens esperam na fila (retenção de 14 dias)
  loop até a fila esvaziar (pior caso ≈ 63 min, abaixo do prazo de fila de 2 h)
    Q-)P: próxima mensagem
    P-)V: ProcessamentoIniciado, depois Concluido ou Falhou
  end
  KE->>P: fila vazia: reduz as réplicas
  K->>V: verificar-perdas.sh: 50 criados = 50 em CONCLUIDO ou FALHOU
  Note over K,P: O que garante: RNF01 (≥ 4 em paralelo) · RNF02 (0 perdidos) · RNF03 (p95 < 500 ms) · RNF08 · ADR-H-02, ADR-H-05 · QD-07 (prazo de fila maior que o tempo de drenagem)
```

## 5. Reprocessamento depois de uma falha

```mermaid
sequenceDiagram
  autonumber
  actor U as Navegador (frontend)
  participant G as API Gateway
  participant V as Vídeos
  participant MQ as SNS + SQS
  participant P as Processador
  U->>G: POST /api/videos/{id}/reprocessar
  G->>V: encaminha
  V->>V: guardas, na ordem: dono (senão 404), FALHOU (senão 409)
  V->>V: código permite (senão 409 REPROCESSAMENTO_NAO_PERMITIDO)
  V->>V: original vale por mais 3 h (senão 410) e limite de 10 em andamento (senão 409)
  V->>V: tentativa 2, NA_FILA, limpa codigo_erro + histórico + outbox (mesma transação)
  V-->>U: 202
  V-)MQ: VideoProntoParaProcessar {tentativa: 2}
  MQ-)P: fila fiapx-processamento
  MQ-)V: resultado atrasado da tentativa 1 (ex.: job travado que acordou)
  V->>V: tentativa 1 diferente da atual (2): ignora e registra em log
  P-)MQ: ProcessamentoIniciado e ProcessamentoConcluido {tentativa: 2}
  MQ-)V: PROCESSANDO, depois CONCLUIDO
  Note over U,P: O que garante: RF07 · CA07.1 a CA07.6 · HS-10 (só violação de regra é bloqueada) · HS-11 (original expirado) · ADR-H-09 (a tentativa isola os resultados)
```
