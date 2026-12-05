# Bounded contexts e context map

> **Pergunta que este documento responde:** onde fica cada fronteira de modelo, quem é dono de quais dados e como os contextos conversam.
> **Base:** os [subdomínios](subdominios.md), o [event storming](event-storming.md) e a [linguagem ubíqua](linguagem-ubiqua.md).
> **Contexto × serviço:** cada contexto construído vira um serviço (decisão na ADR-H-01). Os contextos comprados (Identidade e Armazenamento) são serviços gerenciados da AWS.

## 1. Contextos

| Contexto | Subdomínio | Implementação | Responsabilidade | Dados que possui | Linguagem própria | Não é responsável por |
|---|---|---|---|---|---|---|
| **Vídeos** | Gestão de vídeos (supporting) | `fiapx-videos` | Ciclo de vida do vídeo: aceitar o pedido de upload, emitir as URLs pré-assinadas, manter o status e o histórico, reagir aos resultados, reprocessar e reconciliar. É a **fonte da verdade** do status | Tabelas `videos`, `historico_status_video`, `outbox` e `mensagem_processada` (RDS PostgreSQL). Prefixo `videos/` do bucket (o navegador grava, mas só com a URL que o Vídeos assina) | Vídeo, dono, status, tentativa, histórico, em andamento, reconciliação, expiração de upload, retenção | Ler o conteúdo do arquivo original (não roda ffprobe); extrair frames; enviar e-mail; guardar senha ou e-mail do usuário |
| **Processamento** | Processamento de vídeo (core) | `fiapx-processador` | Executar o job: baixar o arquivo original, analisar (ffprobe), extrair os frames (ffmpeg), gerar o pacote de frames, enviá-lo ao S3 e publicar o resultado. Classificar o erro em permanente ou transitório | Prefixo `zips/` do bucket (só ele grava). **Nenhum banco**: o job não guarda estado entre mensagens | Job, frame, taxa de extração, pacote de frames, análise, reentrega, erro permanente, erro transitório | Status do vídeo (não conhece `NA_FILA`, `CONCLUIDO`…); decidir reprocessar; falar com o usuário; autenticar. O `usuarioId` é só um valor opaco usado na chave do S3 |
| **Notificação** | Notificação (generic, camada fina) | `fiapx-notificacao` | Reagir ao `VideoFalhou`: obter o e-mail do dono, montar a mensagem a partir do código de erro e enviar uma única vez | Tabela `fiapx-notificacoes` (DynamoDB, TTL de 30 dias) | Notificação, destinatário, registro de notificações, envio, `NotificacaoEnviada` / `NotificacaoNaoEnviada` | Decidir **quando** um vídeo falhou; guardar o e-mail do usuário; conhecer o status do vídeo além do evento recebido |
| **Identidade** | Identidade e acesso (generic, comprado) | Amazon Cognito (user pool) | Cadastro, confirmação de e-mail, login, emissão e assinatura dos tokens | Usuários, senhas e atributos (`sub`, `email`) | Visitante, usuário, sessão, token, `sub` | Qualquer dado de vídeo |
| **Armazenamento** | Armazenamento de arquivos (generic, comprado) | Amazon S3 (`fiapx-videos-<accountId>`) | Guardar o arquivo original e o pacote de frames; validar as URLs pré-assinadas; avisar a chegada do arquivo (`ObjectCreated`); apagar os objetos depois de 7 dias | Os objetos, nos prefixos `videos/` e `zips/`. Cada prefixo tem um único contexto que o escreve (seção 3) | Bucket, chave, objeto, URL pré-assinada, lifecycle | Saber a que vídeo um objeto pertence além da chave |

**O frontend não é um contexto:** ele não tem modelo próprio. Ele fala a linguagem do Vídeos (pela API) e da Identidade (pelo SDK do Cognito), e envia o arquivo original direto ao Armazenamento.

## 2. Context map

```mermaid
flowchart LR
  COG["Identidade<br/>[Cognito: comprado]"]:::ext
  S3["Armazenamento<br/>[S3: comprado]"]:::ext
  VID["Vídeos<br/>[supporting]"]:::sup
  PROC["Processamento<br/>[core]"]:::core
  NOT["Notificação<br/>[generic]"]:::gen
  FF["ffmpeg / ffprobe<br/>[binário]"]:::ext
  GM["Gmail<br/>[SMTP]"]:::ext

  PROC -. "Customer/Supplier<br/>Published Language<br/>(eventos v1, RFC-H-02)" .-> VID
  VID -. "Published Language → Conformist<br/>(VideoFalhou v1)" .-> NOT
  COG -- "OHS → Conformist<br/>(JWKS, claim sub)" --> VID
  COG -- "OHS → Conformist<br/>(e-mail pelo sub: QD-03)" --> NOT
  S3 -. "Published Language → Conformist + ACL<br/>(ObjectCreated)" .-> VID
  S3 -- "OHS<br/>(URL pré-assinada)" --> VID
  S3 -- "OHS<br/>(GetObject / PutObject)" --> PROC
  FF -- "ACL<br/>(ExtratorFramesPort)" --> PROC
  GM -- "OHS + ACL<br/>(EnvioEmailPort)" --> NOT

  classDef core fill:#ffe066,stroke:#e67700,color:#000
  classDef sup fill:#74c0fc,stroke:#1864ab,color:#000
  classDef gen fill:#d0bfff,stroke:#5f3dc4,color:#000
  classDef ext fill:#faa2c1,stroke:#a61e4d,color:#000
```

**Como ler:**

- A seta vai do **upstream** (quem define o modelo) para o **downstream** (quem se adapta a ele). Não é o sentido das mensagens: entre Processamento e Vídeos as mensagens vão nos dois sentidos (seção 2.1).
- Linha cheia: chamada síncrona. Linha tracejada: mensagem assíncrona.
- Cores: amarelo = core, azul = supporting, lilás = generic construído, rosa = externo ou comprado.
- **OHS** = Open Host Service; **ACL** = Anticorruption Layer.

### 2.1 Relações

| # | Upstream (U) | Downstream (D) | Padrão | Meio | O que significa na prática |
|---|---|---|---|---|---|
| R1 | Processamento | Vídeos | **Customer/Supplier** via **Published Language** | SNS + SQS, nos dois sentidos: `VideoProntoParaProcessar` (Vídeos → Processamento) e `ProcessamentoIniciado` / `Concluido` / `Falhou` (Processamento → Vídeos) | O Processamento é o fornecedor do core e define o que precisa para processar e o que devolve. O Vídeos é o cliente: as necessidades dele (`tentativa`, `chaveZip`, `qtdFrames`, `codigoErro`) entram no contrato. O contrato é versionado (JSON Schema `v1`) e muda só pelas regras da RFC-H-02 |
| R2 | Vídeos | Notificação | **Conformist** sobre uma **Published Language** | SNS + SQS: `VideoFalhou` | A Notificação aceita o evento como ele vem, sem negociar o formato. É barato porque ela usa poucos campos |
| R3 | Identidade | Vídeos | **OHS** → **Conformist** | JWT (o API Gateway valida na borda; o Vídeos valida de novo com o JWKS) | O Vídeos adota o `sub` do Cognito como `usuarioId`, sem tabela de usuários própria |
| R4 | Identidade | Notificação | **OHS** → **Conformist** | API do Cognito (`AdminGetUser` pelo `sub`) | QD-03, decidida na T1.11: a Notificação busca o e-mail do dono no momento do envio, sem guardá-lo; o `VideoFalhou` leva só o `usuarioId` |
| R5 | Armazenamento | Vídeos | **Published Language** → **Conformist + ACL fina** | Notificação nativa do S3 → SQS `fiapx-videos-uploads` | O formato do `ObjectCreated` é da AWS. Um adapter no Vídeos o traduz em `UploadConcluido` (extrai `usuarioId` e `videoId` da chave), e o domínio nunca vê o formato da AWS |
| R6 | Armazenamento | Vídeos | **OHS** | SDK da AWS (assinatura local das URLs) | O Vídeos assina as URLs de upload e de download. O arquivo não passa pela API |
| R7 | Armazenamento | Processamento | **OHS** | SDK da AWS | O Processamento lê o arquivo original e grava o pacote de frames atrás de um `ArmazenamentoPort` |
| R8 | ffmpeg / ffprobe | Processamento | **ACL** | `ProcessBuilder` | O `ExtratorFramesPort` traduz o código de saída e o stderr do ffmpeg em códigos de erro do domínio (`VIDEO_INVALIDO`, `SEM_FRAMES`…). O stderr fica só no log |
| R9 | Gmail | Notificação | **OHS** (SMTP) + **ACL** | SMTP 587 | O `EnvioEmailPort` esconde o provedor: o Mailpit no ambiente local, o Gmail na AWS, e outro provedor no futuro sem mexer no domínio |

**Correção em relação à hipótese (A2 do plano):** a hipótese dizia que todos os serviços eram conformistas em relação ao Cognito. O **Processamento não fala com a Identidade**: ele não recebe token, e o `usuarioId` chega dentro da mensagem só para montar a chave do S3. A correção vai para a T1.19.

## 3. Propriedade dos dados (resumo)

O detalhe (DDL, tabela DynamoDB, layout de chaves) fica no [modelo de dados](modelo-de-dados.md) (T1.12).

| Dado | Dono (único que escreve) | Onde | Quem mais lê, e como |
|---|---|---|---|
| Vídeo: status, tentativa, chaves, histórico | Vídeos | RDS PostgreSQL | O frontend, pela API. A Notificação recebe só o que vem no `VideoFalhou` |
| Arquivo original (`videos/{usuarioId}/{videoId}/original.{ext}`) | Vídeos (o navegador grava com a URL que o Vídeos assina, para aquela chave e aquele tamanho) | S3 | O Processamento, por `GetObject`, com a chave que vem no `VideoProntoParaProcessar` |
| Pacote de frames (`zips/{usuarioId}/{videoId}/frames.zip`) | Processamento | S3 | O Vídeos guarda a chave recebida no `ProcessamentoConcluido` e assina a URL de download; o navegador baixa |
| Registro de notificações | Notificação | DynamoDB | Ninguém |
| Usuário (`sub`, `email`, senha) | Identidade | Cognito | O Vídeos lê o `sub` do token; a Notificação lê o `email` pela API do Cognito (QD-03) |
| Mensagens em trânsito | O produtor de cada mensagem | SNS + SQS | O consumidor da fila |

**Regra:** nenhum contexto escreve nos dados de outro. A configuração do bucket (lifecycle, notificação de eventos, CORS) é provisionada pelo `fiapx-videos`, mas o prefixo `zips/` é escrito só pelo Processamento; o Vídeos nunca grava nele.
