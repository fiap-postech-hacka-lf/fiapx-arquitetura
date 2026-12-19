# ADR-H-09: Máquina de estados do vídeo, erros e reconciliação

- **Status:** Aceita
- **Data:** 2026-12-05 (F1, T1.08). Revisões: 2026-12-05 (T1.16: erros da API em `problem+json`); 2026-12-19 (F4, T4.16: aceita)
- **Escopo:** transversal (implementada no `fiapx-videos` e no `fiapx-processador`)
- **Origem:** A4 do plano, hot spots HS-03, HS-05 e HS-09 a HS-14, perguntas QD-07 e HS-10

## Contexto

O processamento é assíncrono e passa por S3, SNS e SQS, que entregam **pelo menos uma vez** e **sem ordem garantida**. Um pod pode morrer no meio do job, uma mensagem pode ir para a DLQ sem gerar evento, e o usuário pode reprocessar enquanto um resultado antigo ainda está a caminho. O usuário precisa ver um status confiável e ser avisado de toda falha (RF06), e nenhum vídeo pode ficar parado para sempre (RNF02).

## Decisão

- **O Vídeos é a fonte da verdade** do status, com 6 valores: `AGUARDANDO_UPLOAD`, `NA_FILA`, `PROCESSANDO`, `CONCLUIDO`, `FALHOU` e `EXPIRADO`. O Processador não guarda estado; ele só publica fatos ([estados do vídeo](../discovery/estados-do-video.md)).
- **Transições idempotentes:** todo par estado × gatilho tem uma resposta definida, nem que seja "ignora". Eventos repetidos, atrasados ou fora de ordem não mudam um estado final.
- **`tentativa`** em todo evento de processamento: um resultado de tentativa antiga é sempre ignorado.
- **Erros com código estável** e classificados: permanente (o Processador apaga a mensagem) ou transitório (o SQS reentrega; no 3º recebimento o Processador publica `ERRO_INTERNO` e deixa a mensagem ir para a DLQ). O stderr do ffmpeg fica só no log.
- **Reprocessamento** pelo dono, só em `FALHOU`, bloqueado para violação de regra (`FORMATO_NAO_SUPORTADO`, `DURACAO_EXCEDIDA`) e para original expirado (HS-10).
- **Reconciliação** por job agendado no Vídeos (a cada 5 min, `UPDATE` condicional, seguro com várias réplicas), com prazos maiores que a vida máxima de uma mensagem no SQS: upload 1 h → `EXPIRADO`; fila 2 h e processamento 1 h → `FALHOU` (`TEMPO_ESGOTADO`), que dispara o e-mail (QD-07).
- **Erros da API em `application/problem+json`** (RFC 9457, `ProblemDetail` do Spring 6) com o campo `codigo` estável (`ESTADO_INVALIDO`, `REPROCESSAMENTO_NAO_PERMITIDO`, `LIMITE_EM_ANDAMENTO`, `ARQUIVO_EXPIRADO`…), no lugar do `ErrorResponse` da Fase 4. A lista está no [OpenAPI](../contratos/videos.openapi.yaml).
- **Retenção** decidida pela data (`expiraEm`), sem consultar o S3: o download responde 410 e o status não muda.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Saga orquestrada (como a ADR-F4-02) | Não há transação distribuída a compensar: um único agregado (Vídeo) muda de estado a partir de fatos. Um orquestrador seria uma peça a mais sem ganho |
| Estados só no Processador | O Processador escala a zero e não tem banco; o status precisa sobreviver a ele e ser consultado pela API com filtro por dono |
| Timeout no próprio SQS (DLQ como sinal de falha) | A DLQ não avisa o Vídeos sozinha, e o upload que nunca chega nem passa pela fila. Um consumidor da DLQ cobriria só parte dos casos; a reconciliação cobre todos com uma regra só |
| Prazos únicos de 30 min (hipótese do plano) | No pico, vídeos saudáveis esperando na fila (~63 min) seriam marcados `TEMPO_ESGOTADO`, e a 3ª entrega poderia ser atropelada |

## Consequências

- **Positivas:** status previsível e testável por tabela; nenhum vídeo fica parado; o usuário é avisado de toda falha, inclusive a silenciosa (pod morto na última entrega).
- **Negativas e riscos:** no pior caso (pod morto na 3ª entrega ou mensagem envenenada), o aviso chega em até ~1 h. Um resultado tardio depois de `TEMPO_ESGOTADO` é descartado (o usuário reprocessa). Prazos dependem do tempo real de processamento.
- **Validação (F4, feita):** `MatrizDeEstadosTest` com uma linha por célula da matriz estado × gatilho; BDD com os 8 cenários; `ReconciliacaoIT`, inclusive `duasReplicasMudamCadaVideoUmaVez` (o `UPDATE` condicional não duplica o efeito); códigos de erro conferidos contra o OpenAPI (`ContratoApiTest`). Na janela de 2026-12-19, com o prazo de upload reduzido a 3 min, um vídeo sem PUT virou `EXPIRADO` em 3 min 43 s (motivo `UploadExpirado`), e o usuário 02 recebeu 404 no vídeo do 01. **Pendente:** teste de caos "worker morto no meio" e o `TEMPO_ESGOTADO` na janela (F8).
