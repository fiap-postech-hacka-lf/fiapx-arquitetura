# ADR-H-03: Upload e download por URL pré-assinada do S3

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16)
- **Escopo:** `fiapx-videos`, `fiapx-frontend`, `fiapx-processador`
- **Origem:** decisão #5 do plano, anti-padrões 2, 5, 6, 11 e 12 do [projeto base](../discovery/projeto-base.md), perguntas QD-04 e QD-05

## Contexto

Os vídeos têm até 500 MB. No protótipo, o arquivo passa pela memória e pelo disco do servidor, e o download é feito pelo nome do arquivo, sem checar o dono. O HTTP API do API Gateway aceita no máximo **10 MB** por requisição e 30 s de integração, então o upload pela API é inviável. Os pods precisam ser stateless.

## Decisão

- O navegador envia o arquivo original **direto ao S3** com uma URL pré-assinada emitida pelo Vídeos no `POST /api/videos`, e baixa o pacote de frames com uma URL GET emitida pelo `GET /api/videos/{id}/download`.
- As URLs valem **no máximo 15 min**, são emitidas **só para o dono**, depois da checagem, e nunca são registradas em log.
- O **tamanho** e o `Content-Type` entram na assinatura (PUT) ou na política (`content-length-range`, POST). O contrato aceita os dois modos (`upload.metodo`), e a **PoC T3.09 escolhe** (QD-05).
- A chave é montada pelo servidor: `videos/{usuarioId}/{videoId}/original.{ext}` e `zips/{usuarioId}/{videoId}/frames.zip`, com `videoId` UUID. O nome dado pelo usuário nunca entra na chave.
- A chegada do arquivo é avisada pelo `ObjectCreated` do S3 (QD-04); `POST /upload-concluido` é o plano B.
- Bucket privado, SSE-S3, CORS só para a origem do frontend ([modelo de dados](../discovery/modelo-de-dados.md#5-s3)).

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Upload pela API (multipart no Vídeos) | Limite de 10 MB do HTTP API; e, mesmo sem ele, 500 MB passando pela memória e pela rede do pod repetem o anti-padrão 6 |
| Upload em partes (multipart upload do S3) orquestrado pelo serviço | Mais chamadas e estado de partes para 500 MB, que cabem num único PUT. Fica como evolução se o limite subir |
| Download pela API (streaming do zip) | O pod vira gargalo de rede para arquivos de até ~0,9 GB; a URL GET é mais simples e escala com o S3 |
| PUT ou POST pré-assinado fixado já na F1 | Os dois têm prós (POST limita o tamanho por faixa; PUT é mais simples no navegador). A PoC decide sem mudar o contrato |

## Consequências

- **Positivas:** a API responde em milissegundos (RNF03); o pod não guarda arquivo (RNF04); o S3 absorve o pico de envios; o controle de acesso fica na emissão da URL.
- **Negativas e riscos:** a URL assinada com a credencial temporária da LabRole pode valer menos que o pedido (HS-08); CORS no bucket; a URL vazada vale até expirar (TM-04); reenvio pela mesma URL enquanto vale (TM-06).
- **Validação:** PoC T3.09 (validade real, PUT de 500 MB pelo navegador, PUT × POST, `If-None-Match`); janela da F4 (fluxo `curl` → PUT → `NA_FILA`).
