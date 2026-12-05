# Event storming

> **Formato:** event storming leve. Em vez de post-its, uma tabela por fluxo, na ordem do tempo, e dois diagramas com as cores clássicas.
> **Base:** o [projeto base](projeto-base.md), o PRD e as decisões do plano. Os termos seguem a [linguagem ubíqua](linguagem-ubiqua.md).

## Legenda

| Cor | Elemento | Exemplo |
|---|---|---|
| 🟧 laranja | Evento (fato no passado) | `UploadConcluido` |
| 🟦 azul | Comando (intenção de um ator) | Solicitar upload |
| 🟪 lilás | Política ("quando X, então Y") | Quando o upload conclui, enfileirar |
| 🟨 amarelo | Agregado ou sistema que decide | Vídeo, Job de processamento |
| 🟩 verde | Read model (o que o ator consulta) | Meus vídeos |
| $\color{#faa2c1}\blacksquare$ rosa | Sistema externo | S3, Cognito, Gmail |
| 🟥 vermelho | Hot spot (dúvida, risco ou conflito) | Vídeo longo |

Os eventos marcados como *publicados* saem do serviço como mensagem; os *internos* ficam só no histórico ou nos logs do serviço que os gera. O catálogo das mensagens publicadas é definido na T1.11.

## 1. Diagramas

### 1.1 Caminho feliz: do pedido de upload ao pacote de frames

```mermaid
flowchart TB
  subgraph ENV["Envio"]
    direction LR
    C1["Solicitar upload"]:::cmd --> A1["Vídeo"]:::agg --> E1["UploadSolicitado"]:::evt
    E1 --> RM1["Meus vídeos"]:::rm
    E1 --> C2["Enviar arquivo original"]:::cmd --> X1["S3"]:::ext --> E2["UploadConcluido"]:::evt
    E2 --> P1["Quando o upload conclui, enfileirar"]:::pol --> A2["Vídeo"]:::agg --> E3["VideoProntoParaProcessar"]:::evt
    H3["Upload que nunca chega"]:::hot -.-> A2
  end
  subgraph PROC["Processamento"]
    direction LR
    P2["Quando pronto, processar"]:::pol --> A3["Job de processamento"]:::agg
    A3 --> E4["ProcessamentoIniciado"]:::evt
    A3 --> E5["ProcessamentoConcluido"]:::evt
    E5 --> P3["Quando concluído, registrar a conclusão"]:::pol --> A4["Vídeo"]:::agg --> E6["VideoConcluido"]:::evt
    E6 --> RM2["Detalhe do vídeo"]:::rm
    H1["Vídeo longo gera zip gigante"]:::hot -.-> A3
    H2["Mensagem duplicada ou fora de ordem"]:::hot -.-> A4
  end
  ENV -- "VideoProntoParaProcessar" --> PROC

  classDef evt fill:#ffa94d,stroke:#d9480f,color:#000
  classDef cmd fill:#74c0fc,stroke:#1864ab,color:#000
  classDef pol fill:#d0bfff,stroke:#5f3dc4,color:#000
  classDef agg fill:#ffe066,stroke:#e67700,color:#000
  classDef rm fill:#8ce99a,stroke:#2b8a3e,color:#000
  classDef ext fill:#faa2c1,stroke:#a61e4d,color:#000
  classDef hot fill:#ff6b6b,stroke:#c92a2a,color:#fff
```

### 1.2 Falha, notificação, reprocessamento e relógio

```mermaid
flowchart LR
  E1["ProcessamentoFalhou"]:::evt --> P1["Quando falhou, registrar a falha"]:::pol --> A1["Vídeo"]:::agg --> E2["VideoFalhou"]:::evt
  C1["Reconciliar (relógio)"]:::cmd --> A2["Vídeo"]:::agg
  A2 --> E3["ProcessamentoExpirado"]:::evt --> E2
  A2 --> E4["UploadExpirado"]:::evt
  E2 --> P2["Quando o vídeo falha, notificar"]:::pol --> A3["Notificação"]:::agg
  A3 -.-> X1["Cognito: e-mail do usuário"]:::ext
  A3 --> X2["Gmail"]:::ext
  A3 --> E5["NotificacaoEnviada / NotificacaoNaoEnviada"]:::evt
  C2["Reprocessar"]:::cmd --> A4["Vídeo"]:::agg --> E6["ReprocessamentoSolicitado"]:::evt --> E7["VideoProntoParaProcessar"]:::evt
  H1["Gmail fora do ar ou no limite diário"]:::hot -.-> X2
  H2["Reprocessar erro permanente ou original expirado"]:::hot -.-> A4
  H3["Erro transitório na última tentativa"]:::hot -.-> E1

  classDef evt fill:#ffa94d,stroke:#d9480f,color:#000
  classDef cmd fill:#74c0fc,stroke:#1864ab,color:#000
  classDef pol fill:#d0bfff,stroke:#5f3dc4,color:#000
  classDef agg fill:#ffe066,stroke:#e67700,color:#000
  classDef ext fill:#faa2c1,stroke:#a61e4d,color:#000
  classDef hot fill:#ff6b6b,stroke:#c92a2a,color:#fff
```

## 2. Fluxos

### 2.1 Identidade

O Cognito é externo. O FIAP X não consome estes eventos: eles aparecem só para mostrar o caminho completo do usuário.

| # | Ator | Comando | Agregado/Sistema | Evento | Política / reação | Read model |
|---|---|---|---|---|---|---|
| 1 | Visitante | Cadastrar-se | Cognito | UsuarioCadastrado | O Cognito envia o código de confirmação por e-mail | — |
| 2 | Visitante | Confirmar e-mail | Cognito | UsuarioConfirmado | — | — |
| 3 | Usuário | Entrar | Cognito | SessaoIniciada | Tokens emitidos; o frontend envia o access token como Bearer | — |

### 2.2 Envio

| # | Ator | Comando | Agregado/Sistema | Evento | Política / reação | Read model |
|---|---|---|---|---|---|---|
| 4 | Usuário | Solicitar upload (nome, tamanho, tipo) | Vídeo | **UploadSolicitado** → `AGUARDANDO_UPLOAD` (*interno*) | Emitir a URL pré-assinada na mesma resposta | Meus vídeos |
| 5 | Usuário (navegador) | Enviar o arquivo original | S3 (externo) | **UploadConcluido** (`ObjectCreated` do S3) | Quando o upload conclui, enfileirar o processamento | — |
| 6 | Política | Enfileirar | Vídeo | **VideoProntoParaProcessar** → `NA_FILA` (*publicado*) | Quando o vídeo está pronto, o Processador consome | Meus vídeos |

- **Recusa não é evento:** um pedido com formato não aceito, acima de 500 MB ou acima do limite de vídeos em andamento por usuário é respondido com 4xx e não cria vídeo.
- **Vários vídeos ao mesmo tempo (RF02):** o frontend repete os passos 4 e 5 para cada arquivo. Cada um vira um vídeo independente.

### 2.3 Processamento

| # | Ator | Comando | Agregado/Sistema | Evento | Política / reação | Read model |
|---|---|---|---|---|---|---|
| 7 | Processador | Processar vídeo | Job de processamento | **ProcessamentoIniciado** (*publicado*) | Quando iniciado, o vídeo passa para `PROCESSANDO` | Meus vídeos |
| 8 | Processador | (passos internos) | Job de processamento | VideoAnalisado (ffprobe) · FramesExtraidos · ZipGerado (*internos*) | — | — |
| 9 | Processador | — | Job de processamento | **ProcessamentoConcluido** (*publicado*) | Quando concluído, registrar a conclusão: **VideoConcluido** → `CONCLUIDO`, com o download liberado (*interno*, vai para o histórico) | Meus vídeos · Detalhe do vídeo |
| 10 | Processador | — | Job de processamento | **ProcessamentoFalhou** `{codigoErro, permanente}` (*publicado*) | Quando falhou, registrar a falha: passo 11 | Meus vídeos · Detalhe do vídeo |

O `VideoAnalisado` é o passo em que o ffprobe lê a duração e valida o arquivo original. É dele que vêm os erros `VIDEO_INVALIDO` e `DURACAO_EXCEDIDA`.

### 2.4 Notificação

| # | Ator | Comando | Agregado/Sistema | Evento | Política / reação | Read model |
|---|---|---|---|---|---|---|
| 11 | Política | Registrar falha | Vídeo | **VideoFalhou** → `FALHOU` (*publicado*) | Quando o vídeo falha, notificar por e-mail | Detalhe do vídeo |
| 12 | Notificação | Enviar e-mail de falha | Notificação + Cognito (e-mail) + Gmail | NotificacaoEnviada / NotificacaoNaoEnviada (*internos*) | — | Registro de notificações |

### 2.5 Consulta, download e reprocessamento

| # | Ator | Comando | Agregado/Sistema | Evento | Política / reação | Read model |
|---|---|---|---|---|---|---|
| 13 | Usuário | Listar meus vídeos | Vídeo (leitura) | — | — | Meus vídeos |
| 14 | Usuário | Ver detalhe | Vídeo (leitura) | — | — | Detalhe do vídeo |
| 15 | Usuário | Baixar o pacote de frames | Vídeo (leitura) | — (só emite a URL; não é evento de domínio) | Guarda: `CONCLUIDO` e dentro da retenção; senão 409 ou 410 | — |
| 16 | Usuário | Reprocessar | Vídeo | ReprocessamentoSolicitado (*interno*) → **VideoProntoParaProcessar** → `NA_FILA`, tentativa + 1 (*publicado*) | Volta ao passo 7 | Meus vídeos |

### 2.6 Relógio

| # | Ator | Comando | Agregado/Sistema | Evento | Política / reação | Read model |
|---|---|---|---|---|---|---|
| 17 | Relógio (reconciliação) | Reconciliar | Vídeo | **ProcessamentoExpirado** → `FALHOU` com `TEMPO_ESGOTADO` (*interno*) | Quando o processamento expira, também gera **VideoFalhou**: passo 11 | Meus vídeos |
| 18 | Relógio (reconciliação) | Reconciliar | Vídeo | **UploadExpirado** → `EXPIRADO` (*interno*) | — | Meus vídeos |
| 19 | Relógio (lifecycle do S3) | Expirar arquivos | S3 (externo) | RetencaoExpirada (implícito: o S3 apaga os objetos) | O download responde 410 | — |

## 3. Políticas

| Política | Gatilho | Reação | Dono |
|---|---|---|---|
| Emitir URL de upload | `UploadSolicitado` | Gera a URL pré-assinada na mesma resposta | Vídeos |
| Enfileirar | `UploadConcluido` | `AGUARDANDO_UPLOAD` → `NA_FILA`; publica `VideoProntoParaProcessar` | Vídeos |
| Processar | `VideoProntoParaProcessar` | Baixa o arquivo original, analisa, extrai os frames, gera e envia o pacote de frames | Processador |
| Acompanhar o início | `ProcessamentoIniciado` | `NA_FILA` → `PROCESSANDO` | Vídeos |
| Registrar a conclusão | `ProcessamentoConcluido` | → `CONCLUIDO`; grava a chave do pacote de frames e a quantidade de frames | Vídeos |
| Registrar a falha | `ProcessamentoFalhou` ou `ProcessamentoExpirado` | → `FALHOU`; publica `VideoFalhou` | Vídeos |
| Notificar | `VideoFalhou` | Busca o e-mail do usuário e envia o e-mail de falha | Notificação |
| Expirar upload | Relógio (prazo de upload vencido) | `AGUARDANDO_UPLOAD` → `EXPIRADO` | Vídeos |
| Expirar processamento | Relógio (prazo de processamento vencido) | `NA_FILA` ou `PROCESSANDO` → `FALHOU` com `TEMPO_ESGOTADO` | Vídeos |

Os prazos da reconciliação são a pergunta QD-07 (T1.08).

## 4. Read models

| Read model | Quem lê | Conteúdo | Alimentado por |
|---|---|---|---|
| **Meus vídeos** | Usuário | Lista paginada dos próprios vídeos, do mais recente para o mais antigo: nome, status, datas, quantidade de frames e data de expiração | Todos os eventos do agregado Vídeo |
| **Detalhe do vídeo** | Usuário | Os dados da lista, o código de erro (se houver), a tentativa atual e o histórico de status | Todos os eventos do agregado Vídeo |
| **Registro de notificações** | Só a Notificação | Uma linha por mensagem tratada, usada para não enviar o mesmo e-mail duas vezes | `NotificacaoEnviada` / `NotificacaoNaoEnviada` |

## 5. Resumo dos eventos

| Evento | Origem | Tipo | Consumidor |
|---|---|---|---|
| UsuarioCadastrado, UsuarioConfirmado, SessaoIniciada | Cognito | Externo | Nenhum |
| UploadSolicitado | Vídeos | Interno (histórico) | — |
| UploadConcluido | S3 (`ObjectCreated`) | Externo, consumido | Vídeos |
| VideoProntoParaProcessar | Vídeos | **Publicado** | Processador |
| ProcessamentoIniciado | Processador | **Publicado** | Vídeos |
| VideoAnalisado, FramesExtraidos, ZipGerado | Processador | Interno (logs) | — |
| ProcessamentoConcluido | Processador | **Publicado** | Vídeos |
| ProcessamentoFalhou | Processador | **Publicado** | Vídeos |
| VideoConcluido | Vídeos | Interno (histórico) | — |
| VideoFalhou | Vídeos | **Publicado** | Notificação |
| ReprocessamentoSolicitado | Vídeos | Interno (histórico) | — |
| ProcessamentoExpirado, UploadExpirado | Vídeos (reconciliação) | Interno (histórico) | — |
| NotificacaoEnviada, NotificacaoNaoEnviada | Notificação | Interno (registro) | — |
| RetencaoExpirada | S3 (lifecycle) | Externo, implícito | Nenhum (o Vídeos calcula pela data) |

As 5 mensagens publicadas e o `ObjectCreated` são as mesmas da A5 do plano. O catálogo com os payloads fica na T1.11.

## 6. Hot spots

| # | Hot spot | Por que preocupa | Destino | Recomendação inicial |
|---|---|---|---|---|
| HS-01 | Vídeo longo gera zip gigante | 500 MB podem ser 1 h de vídeo: 3.600 PNGs e um zip de vários GB | QD-01 → T1.07 | Duração máxima de 10 min, verificada pelo ffprobe |
| HS-02 | O e-mail não está no access token | A Notificação precisa do e-mail, mas o access token do Cognito não tem o claim `email` | QD-03 → T1.11 | A Notificação consulta o Cognito pelo `sub`; o evento leva só o `usuarioId` |
| HS-03 | Evento fora de ordem | `ProcessamentoIniciado` pode chegar depois de `ProcessamentoConcluido` | T1.08 | Transições idempotentes: evento em estado final é ignorado e registrado em log |
| HS-04 | Mensagem duplicada | O SQS entrega pelo menos uma vez | ADR-H-08 | Consumidor idempotente por `messageId` |
| HS-05 | Upload que nunca chega | O usuário fecha o navegador ou desiste | T1.08 | Reconciliação: `AGUARDANDO_UPLOAD` → `EXPIRADO` |
| HS-06 | O mesmo arquivo enviado duas vezes | Parece duplicata | Resolvido aqui | É permitido: cada pedido é um vídeo diferente, com o próprio `videoId` |
| HS-07 | Pod morto no meio do processamento | A mensagem volta para a fila e outro pod recomeça | T1.13 | Chave do pacote de frames determinística; `ProcessamentoIniciado` repetido é ignorado |
| HS-08 | Credencial da URL pré-assinada expirando | A URL assinada com credencial temporária perde a validade junto com ela | T3.09 | Medir na PoC |
| HS-09 | Erro transitório na última tentativa | Sem aviso, o usuário espera a reconciliação (30 min) para saber da falha | T1.08 | No último recebimento (`receiveCount` = máximo), publicar `ProcessamentoFalhou` com `permanente: false` e `ERRO_INTERNO` |
| HS-10 | Reprocessar depois de um erro permanente | O mesmo arquivo original vai falhar de novo (`VIDEO_INVALIDO`, `DURACAO_EXCEDIDA`) | T1.08 | Decidir se é permitido ou bloqueado por código de erro |
| HS-11 | Reprocessar depois que o arquivo original expirou | O arquivo original não existe mais depois de 7 dias | T1.08 | Guarda na API: 410 |
| HS-12 | O lifecycle do S3 não apaga na hora | O S3 pode levar até cerca de 1 dia a mais para remover o objeto | T1.08 · ADR-H-16 | O Vídeos calcula `expiraEm` e responde 410 por essa data, sem checar o objeto |
| HS-13 | O upload termina depois do `EXPIRADO` | Um upload lento que começou perto do prazo | T1.08 | Decidir se `UploadConcluido` em `EXPIRADO` é aceito ou ignorado |
| HS-14 | O arquivo que chega não é o anunciado | Tipo falso, tamanho diferente ou `ObjectCreated` sem vídeo correspondente | T1.14 · T1.08 | ffprobe no worker; chave sem vídeo é ignorada e registrada em log |
| HS-15 | Gmail fora do ar ou no limite diário | O Gmail limita o envio a cerca de 500 e-mails por dia | ADR-H-11 | Retry pela fila, DLQ e `NotificacaoNaoEnviada` |
