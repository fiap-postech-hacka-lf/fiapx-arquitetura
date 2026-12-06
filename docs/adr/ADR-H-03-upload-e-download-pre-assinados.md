# ADR-H-03: Upload e download por URL pré-assinada do S3

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16). Revisões: 2026-12-06 (F3, T3.09)
- **Escopo:** `fiapx-videos`, `fiapx-frontend`, `fiapx-processador`
- **Origem:** decisão #5 do plano, anti-padrões 2, 5, 6, 11 e 12 do [projeto base](../discovery/projeto-base.md), perguntas QD-04 e QD-05

## Contexto

Os vídeos têm até 500 MB. No protótipo, o arquivo passa pela memória e pelo disco do servidor, e o download é feito pelo nome do arquivo, sem checar o dono. O HTTP API do API Gateway aceita no máximo **10 MB** por requisição e 30 s de integração, então o upload pela API é inviável. Os pods precisam ser stateless.

## Decisão

- O navegador envia o arquivo original **direto ao S3** com uma URL pré-assinada emitida pelo Vídeos no `POST /api/videos`, e baixa o pacote de frames com uma URL GET emitida pelo `GET /api/videos/{id}/download`.
- As URLs valem **no máximo 15 min**, são emitidas **só para o dono**, depois da checagem, e nunca são registradas em log.
- O upload usa **PUT** (QD-05, decidido na T3.09). O **tamanho**, o `Content-Type` e o **`If-None-Match: *`** entram na assinatura; o Vídeos devolve os cabeçalhos em `upload.cabecalhos`, e o contrato não muda.
- A chave é montada pelo servidor: `videos/{usuarioId}/{videoId}/original.{ext}` e `zips/{usuarioId}/{videoId}/frames.zip`, com `videoId` UUID. O nome dado pelo usuário nunca entra na chave.
- A chegada do arquivo é avisada pelo `ObjectCreated` do S3 (QD-04); `POST /upload-concluido` é o plano B.
- Bucket privado, SSE-S3, CORS só para a origem do frontend, com os cabeçalhos `Content-Type` e `If-None-Match` ([modelo de dados](../discovery/modelo-de-dados.md#5-s3)).
- No Academy, o bucket é criado por `aws_cloudformation_stack`: uma SCP nega `s3:GetBucketObjectLockConfiguration`, que o provider do Terraform lê em todo `aws_s3_bucket`. O bucket precisa ser esvaziado antes da destruição.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Upload pela API (multipart no Vídeos) | Limite de 10 MB do HTTP API; e, mesmo sem ele, 500 MB passando pela memória e pela rede do pod repetem o anti-padrão 6 |
| Upload em partes (multipart upload do S3) orquestrado pelo serviço | Mais chamadas e estado de partes para 500 MB, que cabem num único PUT. Fica como evolução se o limite subir |
| Download pela API (streaming do zip) | O pod vira gargalo de rede para arquivos de até ~0,9 GB; a URL GET é mais simples e escala com o S3 |
| POST pré-assinado com política | Limita o tamanho por faixa, mas o `S3Presigner` do SDK Java 2.59.7 não o gera: a política teria de ser assinada à mão. O PUT já recusa outro tamanho |

## Consequências

- **Positivas:** a API responde em milissegundos (RNF03); o pod não guarda arquivo (RNF04); o S3 absorve o pico de envios; o controle de acesso fica na emissão da URL.
- **Negativas e riscos:** CORS no bucket; a URL vazada vale até expirar (TM-04); uma URL assinada perto da rotação da credencial do nó vale menos que 15 min (HS-08); o 412 do reenvio só chega depois do corpo inteiro.
- **Validação:** PoC T3.09 **concluída** ([resultados](https://github.com/fiap-postech-hacka-lf/fiapx-infra/blob/main/poc/presign/README.md)); falta a janela da F4 (fluxo `curl` → PUT → `NA_FILA`).

## Resultados da PoC (2026-12-06)

| Teste | Resultado |
|---|---|
| PUT de 500 MiB pelo navegador | 200 em 28 s |
| Arquivo maior ou menor que o assinado (CA02.7) | 403 |
| 2º envio com a mesma URL (TM-06) | 412 |
| `ObjectCreated` → SQS com SSE-SQS | chega com chave e tamanho, precedido do `s3:TestEvent` |
| URL de 900 s assinada num pod (LabRole) | 200 aos 60 s e aos 840 s; 403 aos 960 s |
