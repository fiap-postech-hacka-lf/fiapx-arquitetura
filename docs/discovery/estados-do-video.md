# Máquina de estados do vídeo

> **Pergunta que este documento responde:** como o status do vídeo muda, o que acontece quando um gatilho chega repetido, atrasado ou fora de ordem, e como cada erro é tratado.
> **Base:** a A4 do plano, o [event storming](event-storming.md) (hot spots HS-03, HS-05 e HS-09 a HS-14) e as perguntas QD-07 e HS-10.
> **Dono:** o contexto Vídeos é a fonte da verdade do status ([contextos](contextos.md)). O Processador não conhece estes status.
> **Decisão registrada em:** [ADR-H-09](../adr/ADR-H-09-estados-erros-e-reconciliacao.md).

## 1. Diagrama

```mermaid
stateDiagram-v2
  [*] --> AGUARDANDO_UPLOAD: POST /api/videos
  AGUARDANDO_UPLOAD --> NA_FILA: UploadConcluido (ObjectCreated)
  AGUARDANDO_UPLOAD --> EXPIRADO: prazo de upload (1 h)
  NA_FILA --> PROCESSANDO: ProcessamentoIniciado
  NA_FILA --> CONCLUIDO: ProcessamentoConcluido (Iniciado atrasado ou perdido)
  PROCESSANDO --> CONCLUIDO: ProcessamentoConcluido
  NA_FILA --> FALHOU: ProcessamentoFalhou ou prazo de fila (2 h)
  PROCESSANDO --> FALHOU: ProcessamentoFalhou ou prazo de processamento (1 h)
  FALHOU --> NA_FILA: POST /reprocessar (tentativa + 1)
  CONCLUIDO --> [*]
  EXPIRADO --> [*]
```

- **Finais:** `CONCLUIDO` e `EXPIRADO`. `FALHOU` é final até o dono pedir um reprocessamento.
- **Em andamento** (contam para o limite de 10 por usuário, RP09): `AGUARDANDO_UPLOAD`, `NA_FILA` e `PROCESSANDO`.
- **Retenção não muda o status:** depois de 7 dias, `CONCLUIDO` continua `CONCLUIDO`, e o download responde 410 (seção 6).

## 2. Prazos e tempos (QD-07)

A reconciliação é uma **rede de segurança**: os prazos ficam acima da vida máxima de uma mensagem no SQS, para que ela nunca encerre uma tentativa que o SQS ainda pode concluir. O caso comum de erro transitório é avisado antes, pelo próprio Processador (seção 5.2).

| Parâmetro | Valor | Conta desde | Por quê |
|---|---|---|---|
| Validade da URL de upload | 15 min | Emissão | RNF07. O S3 confere a assinatura no **início** do envio, então um envio lento que começou a tempo termina |
| **Prazo de upload** | **1 h** | `criado_em` | URL de 15 min + envio de 500 MB numa conexão lenta (~10 Mbit/s ≈ 7 min), com folga |
| **Prazo de fila** (`NA_FILA`) | **2 h** | Entrada em `NA_FILA` | No pico (RNF02), o último de 50 vídeos espera ≈ 50 ÷ 4 workers × 5 min ≈ 63 min |
| **Prazo de processamento** (`PROCESSANDO`) | **1 h** | Primeiro `ProcessamentoIniciado` da tentativa | 3 entregas × (timeout do job 10 min + visibilidade 5 min após um pod morto) = 45 min |
| Timeout do job | 10 min | Recebimento da mensagem | 2× o pior caso do RNF05 (5 min em 1080p < 5 min) |
| Visibilidade da fila `fiapx-processamento` | 5 min, renovada por heartbeat | Recebimento | Um pod morto devolve a mensagem em até 5 min (T1.11) |
| `maxReceiveCount` da fila `fiapx-processamento` | 3 | — | Depois disso a mensagem vai para a DLQ (T1.11) |
| Frequência da reconciliação | 5 min | — | Atraso máximo de 5 min além do prazo |

Todos os valores são configuráveis (`fiapx.videos.reconciliacao.*` no Vídeos; `fiapx.processador.timeout-job` no Processador). Na F3, os valores foram **mantidos** com os tempos medidos na T3.10 ([RFC-H-01](../rfc/RFC-H-01-capacidade-e-custo.md#requisitos)). Para o vídeo de demonstração, os prazos podem ser reduzidos por configuração para mostrar o `TEMPO_ESGOTADO`.

## 3. Transições

| # | De | Gatilho | Guarda | Para | Efeitos (na mesma transação) | Repetido ou fora de ordem |
|---|---|---|---|---|---|---|
| T1 | — | `POST /api/videos` | Formato e tamanho válidos (RP01, RP02); < 10 em andamento (RP09) | `AGUARDANDO_UPLOAD` | Insere o vídeo (`tentativa` = 1); histórico | Cada POST cria outro vídeo (HS-06) |
| T2 | `AGUARDANDO_UPLOAD` | `UploadConcluido` (`ObjectCreated`) | A chave é `videos/{usuarioId}/{videoId}/original.{ext}` de um vídeo existente, do mesmo usuário | `NA_FILA` | Grava o tamanho real; histórico; outbox `VideoProntoParaProcessar` | Em qualquer outro estado: ignora e registra em log |
| T3 | `NA_FILA` | `ProcessamentoIniciado` | `tentativa` do evento = a atual | `PROCESSANDO` | Histórico | Em `PROCESSANDO` (reentrega) ou em estado final: ignora |
| T4 | `NA_FILA` ou `PROCESSANDO` | `ProcessamentoConcluido` | `tentativa` = a atual **e** `chaveZip` = `zips/{usuarioId}/{videoId}/frames.zip` do próprio vídeo | `CONCLUIDO` | Grava `chave_zip`, `qtd_frames` e `concluido_em`; histórico | Em `CONCLUIDO`: ignora. Em `FALHOU` (resultado tardio): ignora, registra em log e incrementa a métrica `fiapx.videos.resultado_tardio`. Com `chaveZip` de outro vídeo: erro, **não** ignora; a mensagem não é dada por processada, volta pela fila e acaba na DLQ (o download assina a chave gravada, e outra entregaria o pacote de outra pessoa) |
| T5 | `NA_FILA` ou `PROCESSANDO` | `ProcessamentoFalhou` | `tentativa` = a atual | `FALHOU` | Grava `codigo_erro`; histórico; outbox `VideoFalhou` | Em estado final: ignora |
| T6 | `NA_FILA` | Relógio: prazo de fila (2 h) | — | `FALHOU` (`TEMPO_ESGOTADO`) | Histórico (`ProcessamentoExpirado`); outbox `VideoFalhou` | UPDATE condicional (seção 4.3) |
| T7 | `PROCESSANDO` | Relógio: prazo de processamento (1 h) | — | `FALHOU` (`TEMPO_ESGOTADO`) | Histórico (`ProcessamentoExpirado`); outbox `VideoFalhou` | UPDATE condicional |
| T8 | `AGUARDANDO_UPLOAD` | Relógio: prazo de upload (1 h) | — | `EXPIRADO` | Histórico (`UploadExpirado`) | UPDATE condicional |
| T9 | `FALHOU` | `POST /api/videos/{id}/reprocessar` | O dono pede; o código de erro permite (seção 5.1); o arquivo original ainda vale por pelo menos 3 h (prazo de fila + processamento); < 10 em andamento | `NA_FILA` | `tentativa` + 1; limpa `codigo_erro`; histórico (`ReprocessamentoSolicitado`); outbox `VideoProntoParaProcessar` | Fora de `FALHOU`: 409. Dois pedidos simultâneos: o lock otimista deixa passar só um |

**Por que `UploadConcluido` em `EXPIRADO` é ignorado (HS-13):** só acontece com um envio que começou antes de a URL vencer (15 min) e terminou depois do prazo de upload (1 h), ou seja, um envio de mais de 45 min. `EXPIRADO` é final; o objeto fica no S3 até o lifecycle apagá-lo, e o usuário envia de novo. Aceitar o upload tardio exigiria uma transição a mais para um caso que o prazo já cobre.

**Por que um resultado tardio em `FALHOU` é ignorado:** com os prazos da seção 2, ele só chega se algo anormal aconteceu (relógio, fila ou pod travado). O usuário já foi avisado da falha e pode reprocessar. `FALHOU` só sai por reprocessamento, o que mantém a máquina previsível.

## 4. Matriz completa (estado × gatilho)

Regra geral para os 3 eventos de processamento: **um evento com `tentativa` diferente da atual é sempre ignorado** e registrado em log, em qualquer estado. A matriz abaixo vale para eventos da tentativa atual.

| Estado \ Gatilho | `POST /api/videos` | `UploadConcluido` | `ProcessamentoIniciado` | `ProcessamentoConcluido` | `ProcessamentoFalhou` | Relógio (prazo) | `POST /reprocessar` | `GET /download` |
|---|---|---|---|---|---|---|---|---|
| (não existe) | T1 | Ignora + log (chave sem vídeo, HS-14) | Ignora + log | Ignora + log | Ignora + log | — | 404 | 404 |
| `AGUARDANDO_UPLOAD` | Cria outro vídeo | **T2** | Ignora + log (impossível: nada foi publicado) | Ignora + log | Ignora + log | **T8** → `EXPIRADO` | 409 | 409 |
| `NA_FILA` | Cria outro vídeo | Ignora (duplicata ou reenvio) | **T3** | **T4** | **T5** | **T6** → `FALHOU` | 409 | 409 |
| `PROCESSANDO` | Cria outro vídeo | Ignora | Ignora (reentrega) | **T4** | **T5** | **T7** → `FALHOU` | 409 | 409 |
| `CONCLUIDO` | Cria outro vídeo | Ignora | Ignora | Ignora (duplicata) | Ignora + log | — (retenção não muda status) | 409 | 200 com URL, ou **410** depois de `expiraEm` |
| `FALHOU` | Cria outro vídeo | Ignora | Ignora + log | Ignora + log + métrica (tardio) | Ignora (duplicata) | — | **T9**, ou 409 / 410 pelas guardas | 409 |
| `EXPIRADO` | Cria outro vídeo | Ignora + log (HS-13) | Ignora + log | Ignora + log | Ignora + log | — | 409 | 409 |

Respostas da API para outro usuário: sempre **404**, antes de qualquer outra guarda (RF04, CA04.2). Os códigos de erro das respostas 409 e 410 (`ESTADO_INVALIDO`, `REPROCESSAMENTO_NAO_PERMITIDO`, `LIMITE_EM_ANDAMENTO` e `ARQUIVO_EXPIRADO`) estão no [OpenAPI](../contratos/videos.openapi.yaml) (T1.10).

### 4.1 Por que existe a `tentativa`

Sem ela, um resultado atrasado da tentativa 1 mudaria o estado da tentativa 2. Exemplo: a tentativa 1 falha por `TEMPO_ESGOTADO`, o dono reprocessa (tentativa 2, `NA_FILA`), e o job antigo, que estava travado, finalmente publica `ProcessamentoConcluido`. Sem a `tentativa`, o vídeo iria para `CONCLUIDO` com o zip da tentativa errada, e o resultado real da tentativa 2 seria ignorado. Com ela, o evento antigo é descartado. A `tentativa` só muda no reprocessamento; a reentrega do SQS não a altera ([linguagem ubíqua](linguagem-ubiqua.md)).

### 4.2 Idempotência e concorrência

- **Mensagem repetida:** o consumidor grava o `messageId` em `mensagem_processada` na mesma transação da transição (ADR-H-08). Uma segunda entrega da mesma mensagem não faz nada. As guardas de estado são a segunda camada, para mensagens diferentes com o mesmo efeito (ex.: dois `ObjectCreated` do mesmo objeto).
- **Dois eventos do mesmo vídeo ao mesmo tempo** (o Vídeos tem 2 réplicas consumindo a fila): lock otimista pela coluna `version`. Quem perde relê o vídeo e reaplica a regra; se ainda falhar, a mensagem não é apagada e volta pela fila.
- **Duas réplicas na reconciliação:** cada prazo é um `UPDATE … SET status = … WHERE status = … AND atualizado_em < agora − prazo RETURNING id`, em lotes. O lock de linha do PostgreSQL garante que cada vídeo muda uma vez só, então o histórico e o outbox (inseridos na mesma transação, para os `id` devolvidos) também saem uma vez só. Não é preciso lock distribuído.

## 5. Erros

### 5.1 Códigos de erro

| Código | Detectado por | Tipo | `permanente` no evento | Reprocessar? (HS-10) | Mensagem ao usuário (tela e e-mail) |
|---|---|---|---|---|---|
| `VIDEO_INVALIDO` | Processador: o ffprobe não lê o arquivo, não há faixa de vídeo, ou o ffmpeg falha na extração | Permanente | `true` | **Sim**: uma versão nova do Processador pode passar a ler o arquivo | Não foi possível ler o vídeo. O arquivo pode estar corrompido ou não conter vídeo. |
| `FORMATO_NAO_SUPORTADO` | Processador: o ffprobe identifica um contêiner fora da lista (RP02) | Permanente (regra) | `true` | **Não**: violação de regra | O arquivo não está num formato aceito (mp4, mov, avi, mkv ou webm). Envie o vídeo num desses formatos. |
| `DURACAO_EXCEDIDA` | Processador: o ffprobe mede mais de 5 min (RP03) | Permanente (regra) | `true` | **Não**: violação de regra | O vídeo tem mais de 5 minutos. Envie um vídeo de até 5 minutos. |
| `SEM_FRAMES` | Processador: o ffmpeg termina sem gerar nenhum PNG | Permanente | `true` | **Sim** | Não foi possível extrair imagens deste vídeo. |
| `ARQUIVO_EXPIRADO` | Processador: o arquivo original não existe mais no S3 (`NoSuchKey`) | Permanente | `true` | **Não**: 410 (o arquivo não volta) | O arquivo original não está mais disponível (os arquivos ficam guardados por 7 dias). Envie o vídeo novamente. |
| `TEMPO_ESGOTADO` | Vídeos: a reconciliação (T6, T7) | Tratado como transitório | — (não vem do Processador) | **Sim** | O processamento demorou mais que o esperado. Você pode reprocessar o vídeo. |
| `ERRO_INTERNO` | Processador: erro transitório no último recebimento (seção 5.2) | Transitório | `false` | **Sim** | Tivemos um problema temporário ao processar o vídeo. Você pode reprocessar. |

- O `ARQUIVO_EXPIRADO` é novo em relação ao glossário. Ele cobre um caso raro: a guarda do T9 exige 3 h de validade do original, mas o lifecycle ou uma remoção manual ainda podem apagá-lo antes.
- O detalhe técnico (stderr do ffmpeg, exceção) vai **só para o log**, com `videoId` e `correlationId` (anti-padrão 10 do [projeto base](projeto-base.md)).
- No e-mail, o nome do arquivo é escapado (CA06.3).

### 5.2 O que o Processador faz com a mensagem

| Situação | Publica | Mensagem na fila | Resultado no Vídeos |
|---|---|---|---|
| Sucesso | `ProcessamentoConcluido` (depois de enviar e validar o zip) | Apaga | T4 |
| Erro permanente | `ProcessamentoFalhou` (`permanente: true`) | Apaga: tentar de novo não adianta | T5 |
| Erro transitório, recebimento 1 ou 2 | Nada | **Não apaga**: o Processador a devolve com **visibilidade de 30 s** (decidido e implementado na F5); os 3 recebimentos acontecem em ~2 min em vez de ~15 min | Continua em `PROCESSANDO` |
| Erro transitório no recebimento 3 (`receiveCount` = `maxReceiveCount`) (HS-09) | `ProcessamentoFalhou` (`ERRO_INTERNO`, `permanente: false`) | **Não apaga**: o Processador a devolve com **visibilidade 0**, e no próximo recebimento o SQS a move para a DLQ, o que dispara o alerta de DLQ > 0 e guarda a mensagem para diagnóstico | T5: o usuário é avisado sem esperar a reconciliação |
| Pod morto (OOM, eviction) em qualquer recebimento | Nada | Volta depois da visibilidade (≤ 5 min); depois do 3º, vai para a DLQ **sem evento** | Reconciliação (T7) em até 1 h + 5 min |
| Timeout do job (10 min) | Trata como erro transitório | Como as linhas acima | — |
| SIGTERM (scale-down do KEDA, rollout) com o job rodando | Conforme o resultado do job, se ele terminar em até **9 min** (`encerramento.espera`; F5) | O consumidor para de buscar mensagens e espera o job; se estourar, mata o ffmpeg e devolve a mensagem com visibilidade 0. Nenhum recebimento é gasto num scale-down | Sem efeito (medido na J-F5: um job de 5 min terminou e o pod saiu 78 s depois) |
| Falha ao publicar `ProcessamentoIniciado` | Registra em log e continua (o evento é informativo) | — | O `Concluido` leva de `NA_FILA` direto a `CONCLUIDO` (T4) |
| Falha ao publicar `Concluido` ou `Falhou` | Trata como erro transitório | Não apaga; o zip vai para a mesma chave na próxima entrega | — |

Erros transitórios: falha ou lentidão do S3 ou do SNS, disco cheio, timeout do job. Na dúvida, o erro é transitório: são no máximo 3 entregas, e a última avisa o usuário.

## 6. Expiração e retenção

| Item | Regra |
|---|---|
| `expiraEm` do pacote de frames | `concluido_em` + 7 dias. O download responde 410 depois dessa data, sem consultar o S3 (HS-12). O lifecycle conta a partir da criação do objeto e arredonda para a meia-noite UTC seguinte, então o objeto vive pelo menos até lá. No caso extremo de o zip ser criado segundos antes da meia-noite, um download na última fração de segundo recebe 404 do S3 em vez de 410: aceito |
| Validade do arquivo original | `criado_em` + 7 dias. Como o original é enviado depois de `criado_em`, essa data é conservadora: o objeto vive pelo menos até ela |
| Reprocessamento perto do fim | Recusado com 410 quando faltam menos de 3 h para o original expirar (prazo de fila + prazo de processamento), para o job não encontrar o arquivo apagado (HS-11) |
| Novo zip depois de reprocessar | Sobrescreve a mesma chave; a data de criação muda, e o `expiraEm` passa a contar do novo `concluido_em` |

## 7. Hot spots resolvidos

| Hot spot | Resolução |
|---|---|
| HS-03: evento fora de ordem | Matriz da seção 4: `Iniciado` depois de `Concluido` é ignorado; `Concluido` em `NA_FILA` vai direto a `CONCLUIDO` |
| HS-05: upload que nunca chega | T8: `EXPIRADO` depois de 1 h |
| HS-09: erro transitório na última tentativa | Seção 5.2: o Processador publica `ERRO_INTERNO` no 3º recebimento |
| HS-10: reprocessar depois de um erro permanente | **Bloqueado só para violação de regra** (`FORMATO_NAO_SUPORTADO`, `DURACAO_EXCEDIDA`) e para `ARQUIVO_EXPIRADO`; permitido para os demais. O V3 do roteiro (vídeo corrompido → reprocessar) continua possível |
| HS-11: reprocessar depois que o original expirou | Guarda do T9: 410 se faltam menos de 3 h |
| HS-12: o lifecycle não apaga na hora | Seção 6: o Vídeos decide pela data `expiraEm` |
| HS-13: upload termina depois do `EXPIRADO` | Ignorado (seção 3) |
| HS-14: arquivo diferente do anunciado | Chave sem vídeo ou de outro usuário: ignorada e registrada em log. Conteúdo falso: o ffprobe recusa (`VIDEO_INVALIDO` ou `FORMATO_NAO_SUPORTADO`). Reenvio pela mesma URL enquanto ela vale: o `ObjectCreated` é ignorado, mas o objeto é sobrescrito; a T3.09 avalia assinar o cabeçalho `If-None-Match: *` (escrita condicional do S3) para impedir a sobrescrita |
