# Linguagem ubíqua

> **Regra:** um termo, um significado. O mesmo nome vale nos documentos, nos diagramas, no código, nas mensagens e na tela.
> **Nomes no código:** domínio em português sem acento; classes em PascalCase, campos JSON em camelCase, status e códigos de erro em `UPPER_SNAKE` (ver as convenções da F1).
> **Contextos:** Vídeos, Processamento, Notificação, Identidade (Cognito) e Armazenamento (S3). As fronteiras são definidas em [contextos.md](contextos.md).

## 1. Termos do domínio

| Termo | Definição | Nome no código | Contexto | Não confundir com |
|---|---|---|---|---|
| **Visitante** | Pessoa que ainda não tem conta confirmada ou não entrou no sistema | — | Identidade | Usuário |
| **Usuário** | Pessoa com conta confirmada no Cognito. É identificada pelo `sub` do token, nunca pelo e-mail | `usuarioId` (= `sub` do Cognito) | Identidade, Vídeos, Notificação | E-mail: muda e é dado pessoal; não serve de identificador |
| **Dono** | O usuário que criou o vídeo. Só o dono vê, baixa e reprocessa o vídeo; para qualquer outro usuário, o vídeo não existe (404) | `Video.usuarioId` | Vídeos | Usuário logado em geral |
| **Vídeo** | O pedido de processamento de **um** arquivo original, identificado por um UUID. Guarda o status, a tentativa atual, o histórico e as chaves no S3. É o agregado central | `Video`, `videoId` | Vídeos | Arquivo original: o vídeo é o registro; o arquivo é o conteúdo |
| **Arquivo original** | O arquivo de vídeo enviado pelo usuário, guardado no S3 em `videos/{usuarioId}/{videoId}/original.{ext}` | `chaveVideo`, `tamanhoBytes`, `formato` | Vídeos, Processamento, Armazenamento | Pacote de frames |
| **Nome do arquivo** | O nome que o usuário deu ao arquivo original. Serve só para exibição e para o e-mail; nunca entra numa chave do S3 nem num caminho | `nomeArquivo` | Vídeos, Notificação | Chave |
| **Formato** | A extensão do arquivo original. Aceitos: mp4, mov, avi, mkv e webm | `formato` | Vídeos | Content-type, que é só uma declaração do navegador |
| **Chave** | O caminho de um objeto no bucket do S3. É montada pelo sistema a partir do `usuarioId` e do `videoId` | `chaveVideo`, `chaveZip` | Vídeos, Processamento, Armazenamento | URL pré-assinada |
| **Upload** | O envio do arquivo original do navegador **direto ao S3**, sem passar pela API. Começa com `UploadSolicitado` e termina com `UploadConcluido` ou `UploadExpirado` | `upload` (na resposta da API) | Vídeos, Armazenamento | Solicitar upload: o pedido à API, que não leva o arquivo |
| **URL pré-assinada** | URL temporária, assinada pelo serviço, que permite **uma** operação (enviar o arquivo original ou baixar o pacote de frames) numa chave do S3, sem credencial AWS. Vale no máximo 15 min | `upload.url`, `url`, `expiraEm` | Vídeos, Armazenamento | Chave; link permanente |
| **Frame** | Uma imagem PNG extraída do vídeo, numerada em sequência (`frame_0001.png`) | `qtdFrames` | Processamento | Fps do vídeo de origem |
| **Taxa de extração (fps)** | Quantos frames são extraídos por segundo de vídeo. É fixa em **1** | `fps` | Processamento | A taxa de quadros do vídeo de origem (ex.: 30 fps) |
| **Pacote de frames (zip)** | O arquivo zip com todos os frames de uma tentativa concluída, em `zips/{usuarioId}/{videoId}/frames.zip`. A chave não muda entre tentativas: uma nova tentativa sobrescreve o pacote | `chaveZip`, `tamanhoZipBytes` | Processamento, Vídeos, Armazenamento | Arquivo original |
| **Processamento** | O trabalho de transformar um arquivo original em pacote de frames: baixar, analisar, extrair os frames, compactar e enviar o pacote ao S3 | `Processamento` | Processamento | Vídeo: o processamento não guarda estado; o estado é do vídeo |
| **Análise do vídeo** | O passo do processamento em que o ffprobe lê o arquivo original, confere se é um vídeo válido e mede a duração | `VideoAnalisado` | Processamento | Validação na API, que só confere formato e tamanho declarados |
| **Job de processamento** | **Uma** execução do processamento, num pod, para uma mensagem recebida. Uma tentativa pode ter vários jobs se a mensagem voltar à fila | — (nos logs, com o `receiveCount`) | Processamento | Tentativa |
| **Tentativa** | O número do ciclo de processamento de um vídeo. Começa em 1 e só aumenta quando o dono pede um reprocessamento. Todo evento de resultado carrega a tentativa, e um resultado de tentativa antiga é ignorado | `tentativa` | Vídeos, Processamento | Reentrega da mensagem, que não muda a tentativa |
| **Reentrega** | Nova entrega da mesma mensagem pelo SQS, quando o job anterior não apagou a mensagem (erro transitório ou pod morto) | `receiveCount` | Processamento | Tentativa; reprocessamento |
| **Status do vídeo** | Em que ponto do ciclo de vida o vídeo está. São 6 valores (seção 2) | `status` | Vídeos | "Processado", que não é status |
| **Histórico de status** | A lista de mudanças de status de um vídeo: de, para, motivo, tentativa e quando | `historico` | Vídeos | Logs |
| **Em andamento** | Vídeo em `AGUARDANDO_UPLOAD`, `NA_FILA` ou `PROCESSANDO`. Conta para o limite de vídeos por usuário | — | Vídeos | — |
| **Fila de processamento** | A fila SQS `fiapx-processamento`, de onde o Processador consome `VideoProntoParaProcessar`. Escala o worker pelo tamanho | `fiapx-processamento` | Processamento | O status `NA_FILA`, que é do vídeo |
| **DLQ** | Fila de mensagens mortas. Recebe a mensagem que passou do número máximo de reentregas sem sucesso. Cada fila tem a sua | `fiapx-<fila>-dlq` | Todos | O status `FALHOU`: a DLQ é técnica e não muda o status sozinha |
| **Reprocessamento** | Pedido do dono para processar de novo um vídeo em `FALHOU`. Cria uma nova tentativa e devolve o vídeo para `NA_FILA` | `reprocessar`, `ReprocessamentoSolicitado` | Vídeos | Reentrega, que é automática |
| **Reconciliação** | Job agendado no Vídeos (a cada 5 min) que encerra os vídeos parados além do prazo: upload que não chegou em 1 h vira `EXPIRADO`; vídeo em `NA_FILA` há 2 h ou em `PROCESSANDO` há 1 h vira `FALHOU` com `TEMPO_ESGOTADO` | `Reconciliacao` | Vídeos | Reprocessamento; reentrega |
| **Expiração de upload** | O fim do prazo para o upload chegar. O vídeo vai para `EXPIRADO` | `UploadExpirado` | Vídeos | Expiração de arquivo; expiração da URL pré-assinada |
| **Expiração de arquivo (retenção)** | A remoção do arquivo original e do pacote de frames **7 dias** depois, pelo lifecycle do S3. O status **não muda**; o download passa a responder 410 | `expiraEm`, `RetencaoExpirada` | Vídeos, Armazenamento | O status `EXPIRADO`, que é só da expiração de upload |
| **Erro permanente** | Erro que se repete com o mesmo arquivo original: tentar de novo não adianta. O job publica a falha e apaga a mensagem, sem reentrega | `permanente: true` | Processamento, Vídeos | Erro transitório |
| **Erro transitório** | Erro de infraestrutura que pode passar sozinho (S3 lento, pod sem recurso). O job não apaga a mensagem, e o SQS faz a reentrega | `permanente: false` | Processamento | Erro permanente |
| **Código de erro** | Identificador estável do motivo da falha (seção 3). O frontend e o e-mail traduzem o código em texto | `codigoErro` | Vídeos, Processamento, Notificação | Mensagem técnica (stderr do ffmpeg), que fica só no log |
| **Notificação** | O e-mail enviado ao dono quando o vídeo vai para `FALHOU`, com o nome do arquivo e o motivo. Também é o nome do serviço que envia | `Notificacao` | Notificação | E-mails do Cognito (código de confirmação), que não passam pelo FIAP X |
| **Registro de notificações** | O controle interno da Notificação: uma linha por mensagem tratada, para não enviar o mesmo e-mail duas vezes | `fiapx-notificacoes` | Notificação | Histórico de status |
| **Meus vídeos** | A lista paginada dos vídeos do usuário logado, do mais recente para o mais antigo | `GET /api/videos` | Vídeos | — |
| **Detalhe do vídeo** | Os dados de um vídeo do usuário, com o código de erro e o histórico de status | `GET /api/videos/{id}` | Vídeos | — |

Regras decididas no discovery (detalhe em [requisitos](requisitos.md#2-regras-de-produto)):

- **Duração máxima** do arquivo original: **5 min** (RP03, QD-01). Acima disso, `DURACAO_EXCEDIDA`.
- **Teto de resolução** dos frames: o lado menor fica em **no máximo 1080 px**, com a proporção mantida e sem ampliar vídeos menores (RP05, QD-01).
- **Limite de vídeos em andamento** por usuário: **10** (RP09, QD-08). Acima disso, a API responde 409 `LIMITE_EM_ANDAMENTO`, e nenhum vídeo é criado.

## 2. Status do vídeo

| Status | Significado | Final? |
|---|---|---|
| `AGUARDANDO_UPLOAD` | O vídeo foi criado e a URL de upload foi emitida; o arquivo original ainda não chegou ao S3 | Não |
| `NA_FILA` | O arquivo original chegou, e o vídeo espera um job de processamento | Não |
| `PROCESSANDO` | Um job de processamento começou a tentativa atual | Não |
| `CONCLUIDO` | O pacote de frames está no S3, e o download está liberado até a retenção vencer | Sim |
| `FALHOU` | A tentativa atual terminou com erro ou passou do prazo. O dono recebe a notificação e pode pedir um reprocessamento | Sim, até um reprocessamento |
| `EXPIRADO` | O upload não chegou dentro do prazo | Sim |

A tabela de transições e a matriz estado × gatilho estão em [estados do vídeo](estados-do-video.md).

## 3. Códigos de erro

A mensagem mostrada ao usuário e a regra de reprocessamento de cada código estão em [estados do vídeo](estados-do-video.md#51-códigos-de-erro).

| Código | Quando acontece | Tipo |
|---|---|---|
| `VIDEO_INVALIDO` | O ffprobe ou o ffmpeg não conseguem ler o arquivo original (corrompido ou não é vídeo) | Permanente |
| `FORMATO_NAO_SUPORTADO` | O conteúdo não é de um dos formatos aceitos, mesmo com a extensão certa | Permanente |
| `DURACAO_EXCEDIDA` | A duração passa de 5 min (RP03) | Permanente |
| `SEM_FRAMES` | O ffmpeg terminou sem gerar nenhum frame | Permanente |
| `TEMPO_ESGOTADO` | A reconciliação encerrou um vídeo que passou do prazo em `NA_FILA` ou `PROCESSANDO` | Tratado como transitório: o reprocessamento pode resolver |
| `ARQUIVO_EXPIRADO` | O arquivo original não existe mais no S3 (retenção de 7 dias ou remoção) | Permanente |
| `ERRO_INTERNO` | Falha de infraestrutura que esgotou as reentregas | Transitório |

### 3.1 Códigos de recusa da API

São outra lista: não são motivo de falha do vídeo, e sim a resposta da API a um pedido que não pode ser atendido (`codigo` do `application/problem+json`). O detalhe de cada um está no [OpenAPI](../contratos/videos.openapi.yaml).

| Código | Quando |
|---|---|
| `REQUISICAO_INVALIDA` | Corpo ou parâmetro inválido (400) |
| `NAO_AUTENTICADO` | Token ausente ou inválido, quando a recusa vem do serviço e não do API Gateway (401) |
| `FORMATO_NAO_SUPORTADO` | Extensão fora da lista no pedido de upload (400). O mesmo código, com o mesmo significado, aparece como motivo de falha quando é o ffprobe que descobre |
| `TAMANHO_EXCEDIDO` | Tamanho declarado acima de 500 MB (413) |
| `LIMITE_EM_ANDAMENTO` | O usuário já tem 10 vídeos em andamento (409) |
| `VIDEO_NAO_ENCONTRADO` | O vídeo não existe ou é de outro usuário (404) |
| `ESTADO_INVALIDO` | A operação não vale no status atual (409) |
| `REPROCESSAMENTO_NAO_PERMITIDO` | O código de erro do vídeo é uma violação de regra (409) |
| `ARQUIVO_EXPIRADO` | O pacote de frames ou o arquivo original passou da retenção (410). Também é motivo de falha, quando o Processador não encontra o original |
| `ARQUIVO_NAO_RECEBIDO` | Só no plano B da confirmação do upload: o arquivo ainda não está no S3 (409) |
| `ERRO_INESPERADO` | Falha não tratada no serviço (500). Não confundir com `ERRO_INTERNO`, que é motivo de falha do vídeo |

## 4. Atores, comandos e agregados do event storming

| Termo | Tipo | Definição | Nome no código |
|---|---|---|---|
| Navegador | Ator | O frontend rodando no navegador do usuário; é quem faz o upload ao S3 | `fiapx-frontend` |
| Processador | Ator / serviço | O worker que executa os jobs de processamento | `fiapx-processador` |
| Relógio | Ator | Gatilho por tempo: a reconciliação (no Vídeos) e o lifecycle do S3 | — |
| Cadastrar-se · Confirmar e-mail · Entrar | Comandos | Feitos no Cognito pelo frontend | — |
| Solicitar upload | Comando | Pedido à API para criar o vídeo e receber a URL de upload | `POST /api/videos` |
| Enviar o arquivo original | Comando | O navegador envia o arquivo ao S3 pela URL pré-assinada | — |
| Enfileirar | Comando (da política) | Leva o vídeo para `NA_FILA` e publica `VideoProntoParaProcessar` | — |
| Processar vídeo | Comando | Executa um job de processamento | — |
| Registrar falha | Comando (da política) | Leva o vídeo para `FALHOU` e publica `VideoFalhou` | — |
| Enviar e-mail de falha | Comando | A Notificação busca o e-mail do dono e envia | — |
| Listar meus vídeos · Ver detalhe | Comandos de leitura | Consultam os read models | `GET /api/videos`, `GET /api/videos/{id}` |
| Baixar o pacote de frames | Comando de leitura | Pede a URL pré-assinada de download | `GET /api/videos/{id}/download` |
| Reprocessar | Comando | Pede uma nova tentativa | `POST /api/videos/{id}/reprocessar` |
| Reconciliar | Comando (do relógio) | Executa a reconciliação | — |
| Expirar arquivos | Comando (do relógio) | O lifecycle do S3 remove os objetos | — |
| Vídeo | Agregado | Ver seção 1 | `Video` |
| Job de processamento | Agregado | Ver seção 1. Não é persistido | — |
| Notificação | Agregado | Ver seção 1 | `Notificacao` |
| Cognito · S3 · Gmail | Sistemas externos | Identidade, armazenamento e envio de e-mail | — |

## 5. Eventos

| Evento | Significado | Contexto | Publicado? |
|---|---|---|---|
| `UsuarioCadastrado` | O visitante criou a conta, ainda não confirmada | Identidade | Não (Cognito) |
| `UsuarioConfirmado` | O visitante confirmou o e-mail com o código | Identidade | Não (Cognito) |
| `SessaoIniciada` | O usuário entrou e recebeu os tokens | Identidade | Não (Cognito) |
| `UploadSolicitado` | O vídeo foi criado em `AGUARDANDO_UPLOAD` | Vídeos | Não (histórico) |
| `UploadConcluido` | O arquivo original chegou ao S3 (`ObjectCreated`) | Armazenamento → Vídeos | Externo (S3) |
| `VideoProntoParaProcessar` | O vídeo entrou em `NA_FILA` para uma tentativa | Vídeos | **Sim** |
| `ProcessamentoIniciado` | Um job começou a tentativa | Processamento | **Sim** |
| `VideoAnalisado` | O ffprobe validou o arquivo original e mediu a duração | Processamento | Não (log) |
| `FramesExtraidos` | O ffmpeg gerou os frames | Processamento | Não (log) |
| `ZipGerado` | O pacote de frames foi gerado e enviado ao S3 | Processamento | Não (log) |
| `ProcessamentoConcluido` | A tentativa terminou com o pacote de frames no S3 | Processamento | **Sim** |
| `ProcessamentoFalhou` | A tentativa terminou com erro, com o código e se é permanente | Processamento | **Sim** |
| `VideoConcluido` | O vídeo foi para `CONCLUIDO` | Vídeos | Não (histórico) |
| `VideoFalhou` | O vídeo foi para `FALHOU` | Vídeos | **Sim** |
| `ReprocessamentoSolicitado` | O dono pediu uma nova tentativa | Vídeos | Não (histórico) |
| `ProcessamentoExpirado` | A reconciliação encerrou o processamento parado com `TEMPO_ESGOTADO` | Vídeos | Não (histórico) |
| `UploadExpirado` | A reconciliação levou o vídeo para `EXPIRADO` | Vídeos | Não (histórico) |
| `NotificacaoEnviada` / `NotificacaoNaoEnviada` | O e-mail de falha foi enviado / desistiu-se do envio | Notificação | Não (registro) |
| `RetencaoExpirada` | O lifecycle do S3 removeu os objetos do vídeo | Armazenamento | Implícito (ninguém consome) |

## 6. Termos a evitar

| Evite | Use | Por quê |
|---|---|---|
| "processado" (como status) | `CONCLUIDO` | Não é um dos 6 status |
| "arquivo" sozinho | arquivo original · pacote de frames | Ambíguo |
| "expirado" para um vídeo com mais de 7 dias | "arquivo expirado (retenção)" | O status `EXPIRADO` é só da expiração de upload |
| "retry" ou "nova tentativa" para a reentrega do SQS | reentrega | "Tentativa" é só o ciclo pedido pelo dono |
| "fila" para o status | `NA_FILA` · fila de processamento | Um é status do vídeo; o outro é infraestrutura |
| "erro" sem qualificação | erro permanente · erro transitório · código de erro | Cada um tem um tratamento diferente |
| "usuário" como sinônimo de e-mail | usuário (`usuarioId`) | O identificador é o `sub` |
| "upload" para o `POST /api/videos` | solicitar upload | O upload é o envio ao S3 |

## 7. Termos técnicos usados nos diagramas e contratos

| Termo | Significado no FIAP X |
|---|---|
| **Envelope** | O JSON comum a todas as mensagens nossas (`messageId`, `type`, `version`, `correlationId`…), com o `payload` do tipo dentro ([eventos](../contratos/eventos.md#3-envelope)) |
| **`correlationId`** | O id da requisição que iniciou a tentativa atual do vídeo; acompanha todas as mensagens e logs da tentativa |
| **Tópico** | Um tópico SNS do produtor: `fiapx-video-eventos` (Vídeos) ou `fiapx-processamento-eventos` (Processador) |
| **Assinatura com filtro** | A ligação de um tópico com a fila de um consumidor, que só deixa passar os `type` que ele consome |
| **Outbox** | A tabela do Vídeos onde o evento é gravado na mesma transação da mudança de status, antes de ser publicado (ADR-H-08) |
| **Recebimento** | Uma entrega da mensagem pelo SQS a um consumidor (`receiveCount`). O registro de notificações guarda quantos houve (`recebimentos`) |
| **API Gateway** | O HTTP API da AWS na frente de tudo: valida o JWT (JWT authorizer), aplica o throttling e encaminha ao cluster |
| **NLB + Traefik** | O balanceador e o ingress que levam o tráfego do API Gateway aos pods |
| **KEDA** | O autoscaler que muda o número de pods do Processador pela profundidade da fila |
| **Mailpit** | Servidor SMTP falso do ambiente local, que captura os e-mails |
| **LabRole** | O papel IAM único do AWS Academy, usado por todos os pods |
