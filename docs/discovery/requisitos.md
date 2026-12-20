# Requisitos funcionais e não funcionais

> **Pergunta que este documento responde:** o que o FIAP X precisa fazer, com que qualidade, e onde cada item do PRD é atendido.
> **Base:** o PRD do hackathon, as decisões do plano (A1), o [event storming](event-storming.md) e as perguntas QD-01 e QD-08 do discovery.
> **Uso:** os critérios de aceite (seção 1) viram os cenários BDD do Vídeos (T4.11); os RNF (seção 3) viram os testes da [estratégia de testes](estrategia-de-testes.md).

## 1. Requisitos funcionais

| ID | Requisito | Origem |
|---|---|---|
| RF01 | O visitante se cadastra com e-mail e senha, confirma o e-mail com um código e entra no sistema | PRD: "protegido por usuário e senha" |
| RF02 | O usuário envia **um ou mais vídeos ao mesmo tempo**, dentro das regras de produto (seção 2) | PRD + decisão #8 |
| RF03 | O sistema extrai 1 frame por segundo em PNG e gera um pacote de frames (zip) por vídeo | Projeto base |
| RF04 | O usuário lista **os próprios** vídeos com status e datas e vê o detalhe de cada um, sem acesso aos vídeos de outros usuários | PRD: "listagem de status dos vídeos de um usuário" |
| RF05 | O usuário baixa o pacote de frames de um vídeo `CONCLUIDO` enquanto ele não tiver expirado (7 dias) | PRD + decisão #8 |
| RF06 | Quando o vídeo vai para `FALHOU`, o dono recebe um **e-mail** com o nome do arquivo e o motivo | PRD: "um usuário pode ser notificado" |
| RF07 | O dono pede o reprocessamento de um vídeo em `FALHOU` | Decisão #8 |

### 1.1 Critérios de aceite

Os códigos de recusa da API (`FORMATO_NAO_SUPORTADO`, `TAMANHO_EXCEDIDO`, `LIMITE_EM_ANDAMENTO`…) estão no [OpenAPI](../contratos/videos.openapi.yaml) (T1.10), que aponta cada operação para o RF que atende (`x-requisito`), e na [linguagem ubíqua](linguagem-ubiqua.md#31-códigos-de-recusa-da-api). Os códigos de falha do processamento estão na [linguagem ubíqua](linguagem-ubiqua.md#3-códigos-de-erro).

#### RF01: Cadastro e login

| # | Dado | Quando | Então |
|---|---|---|---|
| CA01.1 | um visitante com um e-mail ainda não cadastrado | ele se cadastra com uma senha que atende à política | recebe um código por e-mail e a conta fica não confirmada |
| CA01.2 | uma conta não confirmada | o visitante informa o código correto | a conta fica confirmada e ele pode entrar |
| CA01.3 | uma conta confirmada | o usuário entra com e-mail e senha corretos | recebe os tokens e vê "Meus vídeos" |
| CA01.4 | uma requisição a `/api/*` sem token, com token expirado ou de outro emissor | ela chega ao API Gateway | a resposta é 401 e nenhum serviço é chamado |

#### RF02: Enviar vídeos

| # | Dado | Quando | Então |
|---|---|---|---|
| CA02.1 | um usuário logado | ele solicita o upload de `aula.mp4` com 120 MB | recebe 201 com o `videoId` e uma URL de upload que vale no máximo 15 min, e o vídeo aparece em `AGUARDANDO_UPLOAD` |
| CA02.2 | um vídeo em `AGUARDANDO_UPLOAD` | o navegador envia o arquivo original pela URL | o vídeo passa para `NA_FILA` sem nenhuma outra ação do usuário |
| CA02.3 | um usuário que selecionou 3 arquivos | ele confirma o envio | são criados 3 vídeos independentes, cada um com o próprio status |
| CA02.4 | um usuário logado | ele solicita o upload de `aula.wmv` | recebe 400 `FORMATO_NAO_SUPORTADO` e nenhum vídeo é criado |
| CA02.5 | um usuário logado | ele solicita o upload de um arquivo de 600 MB | recebe 413 `TAMANHO_EXCEDIDO` e nenhum vídeo é criado |
| CA02.6 | um usuário com 10 vídeos em andamento | ele solicita mais um upload | recebe 409 `LIMITE_EM_ANDAMENTO`; o pedido é aceito de novo quando um dos 10 chega a um estado final |
| CA02.7 | uma URL de upload emitida para 120 MB | o navegador tenta enviar um arquivo de outro tamanho | o S3 recusa o envio, e o vídeo continua em `AGUARDANDO_UPLOAD` até expirar |

#### RF03: Extrair os frames

| # | Dado | Quando | Então |
|---|---|---|---|
| CA03.1 | um vídeo válido de 30 s em `NA_FILA` | o processamento termina | o vídeo fica `CONCLUIDO` com `qtdFrames` = 30 (± 1), e o zip tem `frame_0001.png` a `frame_0030.png` |
| CA03.2 | um vídeo em 4K (3840 × 2160) | o processamento termina | os frames têm 1920 × 1080 (lado menor em 1080 px, proporção mantida) |
| CA03.3 | um vídeo em 720p | o processamento termina | os frames têm 1280 × 720 (sem ampliar) |
| CA03.4 | um vídeo com 6 min de duração | o processamento começa | o vídeo vai para `FALHOU` com `DURACAO_EXCEDIDA`, sem extrair frames |
| CA03.5 | um arquivo corrompido com extensão `.mp4` | o processamento começa | o vídeo vai para `FALHOU` com `VIDEO_INVALIDO`, e o detalhe técnico fica só no log |

#### RF04: Listar e consultar os próprios vídeos

| # | Dado | Quando | Então |
|---|---|---|---|
| CA04.1 | o usuário A com 3 vídeos e o usuário B com 2 | A lista os vídeos | vê só os 3 dele, do mais recente para o mais antigo, com nome, status e datas |
| CA04.2 | um vídeo do usuário B | A pede o detalhe ou o download desse vídeo | recebe 404, como se o vídeo não existisse |
| CA04.3 | um vídeo em `FALHOU` | o dono pede o detalhe | vê o código de erro, a tentativa atual e o histórico de status |
| CA04.4 | um usuário com 25 vídeos | ele lista com `tamanho=20` | recebe 20 itens na página 0 e o total = 25 |

#### RF05: Baixar o pacote de frames

| # | Dado | Quando | Então |
|---|---|---|---|
| CA05.1 | um vídeo `CONCLUIDO` há menos de 7 dias | o dono pede o download | recebe uma URL que vale no máximo 15 min e baixa o zip direto do S3 |
| CA05.2 | um vídeo em `PROCESSANDO` | o dono pede o download | recebe 409 |
| CA05.3 | um vídeo `CONCLUIDO` há mais de 7 dias | o dono pede o download | recebe 410 (arquivo expirado), e o status continua `CONCLUIDO` |

#### RF06: E-mail de falha

| # | Dado | Quando | Então |
|---|---|---|---|
| CA06.1 | um vídeo que vai para `FALHOU` (por erro no processamento ou por `TEMPO_ESGOTADO`) | a Notificação recebe o `VideoFalhou` | o dono recebe, em até 2 min, um e-mail com o nome do arquivo e o motivo legível, sem detalhe técnico |
| CA06.2 | o mesmo `VideoFalhou` entregue 2 vezes | a Notificação trata as duas entregas | só 1 e-mail é enviado |
| CA06.3 | um arquivo chamado `<b>x</b>.mp4` | o e-mail de falha é montado | o nome aparece escapado, como texto |

#### RF07: Reprocessar

| # | Dado | Quando | Então |
|---|---|---|---|
| CA07.1 | um vídeo em `FALHOU` na tentativa 1 | o dono pede o reprocessamento | recebe 202, o vídeo vai para `NA_FILA` na tentativa 2 e segue o fluxo normal |
| CA07.2 | um vídeo que não está em `FALHOU` | o dono pede o reprocessamento | recebe 409 |
| CA07.3 | um vídeo em `FALHOU` cujo arquivo original expira em menos de 3 h | o dono pede o reprocessamento | recebe 410 `ARQUIVO_EXPIRADO` |
| CA07.4 | um resultado atrasado da tentativa 1 | ele chega com o vídeo já na tentativa 2 | é ignorado |
| CA07.5 | um vídeo em `FALHOU` com `DURACAO_EXCEDIDA` ou `FORMATO_NAO_SUPORTADO` | o dono pede o reprocessamento | recebe 409 `REPROCESSAMENTO_NAO_PERMITIDO` (violação de regra) |
| CA07.6 | um vídeo em `FALHOU` com `VIDEO_INVALIDO` | o dono pede o reprocessamento | recebe 202 (o Processador pode ter evoluído) |

A regra completa está em [estados do vídeo](estados-do-video.md#51-códigos-de-erro) (HS-10).

## 2. Regras de produto

| ID | Regra | Valor | Onde é aplicada | Origem |
|---|---|---|---|---|
| RP01 | Tamanho máximo do arquivo original | **500 MB** | API (tamanho declarado) e S3 (tamanho fixado na URL assinada) | Decisão #8 |
| RP02 | Formatos aceitos | **mp4, mov, avi, mkv e webm** | API (extensão e content-type) e Processador (ffprobe confere o contêiner) | Decisão #8 |
| RP03 | **Duração máxima** | **5 min** | Processador (ffprobe, antes de extrair); acima disso, `DURACAO_EXCEDIDA` (permanente). O frontend pode avisar antes do envio lendo a duração no navegador, mas a regra vale no Processador | **QD-01** |
| RP04 | Taxa de extração e formato de saída | **1 fps, PNG**, fixos | Processador | Projeto base |
| RP05 | **Teto de resolução dos frames** | **Lado menor ≤ 1080 px**, proporção mantida; vídeos menores não são ampliados | Processador (filtro `scale` do ffmpeg; o filtro exato é validado na T3.10) | **QD-01** |
| RP06 | Retenção | **7 dias** para o arquivo original e o pacote de frames | Lifecycle do S3; a API responde 410 pela data `expiraEm`, sem consultar o objeto | Decisão #8 |
| RP07 | Reprocessar após falha | **Sim**, pelo dono, só em `FALHOU`. Bloqueado para violação de regra (`FORMATO_NAO_SUPORTADO`, `DURACAO_EXCEDIDA`) e para original expirado | API | Decisão #8 · HS-10 |
| RP08 | Excluir vídeo | **Não** | — | Decisão #8 |
| RP09 | **Limite de vídeos em andamento por usuário** | **10** (`AGUARDANDO_UPLOAD`, `NA_FILA` ou `PROCESSANDO`); acima disso, 409 `LIMITE_EM_ANDAMENTO`. Configurável (`fiapx.videos.limite-em-andamento`) | API (Vídeos) | **QD-08** |
| RP10 | **Throttling na borda** | `POST /api/videos`: **10 req/s, burst 50**. Demais rotas (padrão do stage): **50 req/s, burst 100**. Acima disso, 429 do API Gateway | API Gateway (por rota, vale para todos os usuários juntos) | **QD-08** |
| RP11 | Validade das URLs pré-assinadas | **≤ 15 min** (upload e download) | API | RNF07 |
| RP12 | Prazos da reconciliação | Upload: **1 h** · `NA_FILA`: **2 h** · `PROCESSANDO`: **1 h**; job a cada 5 min; timeout do job: 10 min | Vídeos (job agendado) e Processador (timeout) | **QD-07** ([estados do vídeo](estados-do-video.md#2-prazos-e-tempos-qd-07)) |

**Por que 5 min e teto de 1080p (QD-01):** sem limite, 500 MB podem ser 1 h de vídeo: 3.600 PNGs e um zip de mais de 10 GB, o que não cabe no disco do pod nem no tempo da demo. Um PNG de 1080p tem cerca de 3 MB, e o zip quase não o comprime. Com 5 min (300 frames) e o teto de 1080p, o pior caso fica em **≈ 0,9 GB de zip** e **≈ 2,3 GB de disco** no pod (original + PNGs + zip, sem precisar apagar os PNGs durante a compactação), dentro dos 4Gi de `ephemeral-storage` previstos na B4. Sem o teto, um vídeo 4K que cabe em 500 MB geraria cerca de 3,3 GB de zip. A RFC-H-01 (F3) confirma os números com a PoC.

**Por que throttling + limite por usuário (QD-08):** o throttling do HTTP API é por rota e não distingue usuários. Ele protege a API e o custo contra flood, mas não impede um único usuário de encher a fila e atrasar os outros. O limite de 10 em andamento resolve isso no Vídeos. Os valores deixam passar o teste de pico (50 uploads em 1 min, com um usuário por upload no k6) com folga. O limite por usuário é suave: duas requisições exatamente simultâneas podem chegar a 11; a F4 decide se isso é aceito ou se a contagem usa um lock por usuário.

## 3. Requisitos não funcionais

| ID | Requisito | Meta | Como medir | Fase em que é medido |
|---|---|---|---|---|
| RNF01 | Processamento concorrente | **≥ 4 vídeos** processando ao mesmo tempo no cluster de 3× t3.medium (**N = 4** workers, dimensionado na [RFC-H-01](../rfc/RFC-H-01-capacidade-e-custo.md); **medido na F5:** o KEDA chegou a 4 réplicas sem `Pending` e 3 vídeos em 1080p se sobrepuseram; a carga contínua fica para a F8) | Réplicas do worker no KEDA e logs com sobreposição de tempo | F5 (KEDA) · F8 (evidência) |
| RNF02 | Nenhuma requisição perdida em picos | 50 uploads em 1 min → **50 vídeos em estado final** (`CONCLUIDO` ou `FALHOU`), **0 perdidos** | k6 + `verificar-perdas.sh` | F8 |
| RNF03 | API responsiva durante o pico | **p95 < 500 ms** em `POST /api/videos` e `GET /api/videos` | Thresholds do k6 | F8 |
| RNF04 | Durabilidade | O pedido aceito fica no S3 + SQS (retenção de 14 dias) + RDS; **nenhum estado** em disco do pod que sobreviva ao job | Teste de caos (worker morto no meio; Vídeos reiniciado) | F8 |
| RNF05 | Tempo de processamento | Vídeo de 1 min em 720p: **< 60 s**. Pior caso (5 min em 1080p): **< 5 min**. Os dois sem fila. Medido na PoC, só a extração: **4,5 s** e **57 s**. **Medido na F5, de ponta a ponta:** **7,6 s** e **80,4 s** | Métrica `fiapx.processamento.duracao` | T3.10 (PoC) · F5 |
| RNF06 | Tempo de notificação | E-mail enviado em **≤ 2 min** depois de `FALHOU` | Timestamps do log (`VideoFalhou` × `NotificacaoEnviada`) | F6 · F8 |
| RNF07 | Segurança | Todas as rotas `/api/*` exigem JWT; URLs pré-assinadas ≤ 15 min; bucket privado; nenhum vídeo acessível por outro usuário; throttling e limite por usuário (RP09, RP10) | Smoke da borda (401), cenário BDD de isolamento (404), teste de 429 e [threat model](threat-model.md) | F3 · F4 |
| RNF08 | Escalabilidade | Pods stateless; a API escala por HPA (CPU, 2–3 réplicas) e o worker por KEDA (profundidade da fila) | Manifestos + evidência de escala no teste de pico | F3 · F5 · F8 |
| RNF09 | Qualidade | Cobertura **≥ 80%** de linhas por repositório de código; QG do SonarCloud verde e bloqueante; BDD do fluxo completo | CI de cada repositório | F2 (pipeline) · F4–F7 |
| RNF10 | Custo | Ambiente ligado **≤ US$ 0,35/h**; projeto inteiro **≤ US$ 15** | Saldo do Lab antes e depois de cada janela | F3 (RFC-H-01) · toda janela |
| RNF11 | Observabilidade | Logs JSON com `correlationId` e `videoId`; um trace atravessa API → SQS → worker; dashboard "Fluxo de vídeos" e monitores de DLQ > 0 e falhas > 0 | Datadog (print e monitores como código) | F9 |

**O que mudou em relação à A1 do plano:** o RNF05 ganhou a meta do pior caso (5 min em 1080p), que só existe com a QD-01 respondida; o RNF07 passou a incluir o throttling e o limite por usuário (QD-08); o RNF11 (observabilidade) é novo, porque o PRD pede monitoramento e a A1 não tinha um requisito para isso.

## 4. Matriz PRD → requisito

Todos os itens do PRD, na ordem em que aparecem.

| Seção do PRD | Item | Atendido por | Fase da evidência |
|---|---|---|---|
| Desafio | Desenho de arquitetura | Este repositório: discovery, C4, ADRs, contratos | F1 · F10 |
| Desafio | Desenvolvimento de microsserviços | ADR-H-01 (3 serviços) | F4 · F5 · F6 |
| Desafio | Qualidade de software | RNF09; [estratégia de testes](estrategia-de-testes.md) | F2 · F4–F8 |
| Desafio | Mensageria | ADR-H-02 (SNS + SQS); RNF02 | F3–F6 |
| Funcionalidades | Processar mais de um vídeo ao mesmo tempo | RNF01; RF02 (vários envios); ADR-H-05 | F5 · F8 |
| Funcionalidades | Em picos, não perder nenhuma requisição | RNF02; RNF04; ADR-H-08 (outbox); ADR-H-09 (reconciliação) | F8 |
| Funcionalidades | Protegido por usuário e senha | RF01; RNF07; ADR-H-04 | F3 · F4 · F7 |
| Funcionalidades | Listagem de status dos vídeos de um usuário | RF04 | F4 · F7 |
| Funcionalidades | Notificar o usuário em caso de erro | RF06; RNF06; ADR-H-11 | F6 |
| Requisitos técnicos | Persistir os dados | RNF04; ADR-H-06 | F4 · F6 |
| Requisitos técnicos | Arquitetura que permita escalar | RNF08; ADR-H-05 | F3 · F5 · F8 |
| Requisitos técnicos | Versionado no GitHub | Decisão #11 do plano (org `fiap-postech-hacka-lf`, 6 repositórios) | F2 |
| Requisitos técnicos | Testes que garantam a qualidade | RNF09 | F4–F8 |
| Requisitos técnicos | CI/CD | RNF09; ADR-H-12 | F2–F7 |
| Stack recomendada | Containers (Docker + Kubernetes ou Compose) | RNF08; ADR-H-15 (imagens); decisão #15 do plano (Compose local, EKS nas janelas) | F2 · F3 |
| Stack recomendada | Mensageria (RabbitMQ, Kafka ou similar) | ADR-H-02 (justifica SNS + SQS no lugar de RabbitMQ/Kafka) | F3 |
| Stack recomendada | Banco (PostgreSQL + Redis, ou preferência) | ADR-H-06 (PostgreSQL + DynamoDB); ADR-H-07 (sem Redis) | F4 · F6 |
| Stack recomendada | Monitoramento | RNF11; ADR-H-13 (Datadog + OTel) | F9 |
| Stack recomendada | CI/CD (GitHub Actions ou preferência) | ADR-H-12 | F2 |
| Entregáveis | Documentação da arquitetura | Este repositório; decisão #13 do plano | F1 · F10 |
| Entregáveis | Script de criação do banco ou de outros recursos | ADR-H-06; migrações Flyway (`V*.sql`), Terraform e `docs/scripts-recursos.md` | F4 · F6 · F10 |
| Entregáveis | Link do GitHub dos projetos | Decisão #11 do plano; documento de entrega | F10 |
| Apresentação | Vídeo de até 10 min: documentação, arquitetura e projeto funcionando | Decisão #17 do plano; roteiro C2 do plano | F10 |

## 5. Fora do escopo

| Item | Por quê |
|---|---|
| Excluir vídeo | Decisão #8; a retenção de 7 dias limpa os arquivos sozinha |
| Excluir conta | Fica no Cognito; o FIAP X não oferece a tela |
| Taxa de extração configurável | Regra fixa em 1 fps (RP04). É uma evolução natural do core, registrada em [subdomínios](subdominios.md) |
| Outros formatos de saída (JPG, WebP) e thumbnails | Mesma razão |
| Vídeos com mais de 5 min ou frames acima de 1080p | QD-01 (RP03, RP05) |
| Perfil de administrador | Nenhum requisito do PRD; todo usuário só vê os próprios vídeos |
| Reprocessamento automático em erro permanente | Repetir não adianta; o reprocessamento é sempre pedido pelo dono |
| E-mail de sucesso | O PRD pede notificação em caso de erro; o sucesso aparece na listagem |
| Upload retomável (multipart) | 500 MB cabem num único envio ao S3; o reenvio cria outro vídeo |
| Cota diária por usuário | QD-08: o limite de 10 em andamento e o throttling bastam neste escopo |
