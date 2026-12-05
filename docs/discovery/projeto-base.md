# Projeto base: o que ele faz e os anti-padrões

> **Fonte:** o protótipo apresentado aos investidores, um único `main.go` em Go (Gin) e um `Dockerfile`. As referências de linha valem para essa versão do código.
> **Para que serve este documento:** registrar o ponto de partida. Cada problema encontrado aponta para a decisão (ADR) que o resolve na nova arquitetura.

## 1. O que o protótipo faz

Um servidor HTTP na porta 8080 serve uma página HTML embutida no próprio binário. O usuário escolhe um vídeo e o envia para o `POST /upload`. Ainda **dentro da requisição**, o servidor:

1. grava o arquivo em `uploads/`;
2. roda o `ffmpeg -vf fps=1`, que extrai 1 frame por segundo em PNG para `temp/<timestamp>/`;
3. compacta os PNGs em `outputs/frames_<timestamp>.zip`;
4. responde com o nome do zip e a quantidade de frames.

A página lista os zips pelo `GET /api/status` e baixa cada um pelo `GET /download/:filename`. Não há usuários, banco, fila nem testes.

```mermaid
sequenceDiagram
  autonumber
  actor N as Navegador
  participant S as Servidor Go (Gin)
  participant D as Disco local
  participant F as ffmpeg
  N->>S: POST /upload (multipart, vídeo inteiro)
  S->>D: grava uploads/<timestamp>_<nome>
  S->>F: ffmpeg -i vídeo -vf fps=1 frame_%04d.png
  F->>D: PNGs em temp/<timestamp>/
  S->>D: cria outputs/frames_<timestamp>.zip
  S-->>N: 200 {zip_path, frame_count} (só depois de tudo pronto)
  N->>S: GET /api/status
  S-->>N: lista de TODOS os zips do servidor
  N->>S: GET /download/frames_<timestamp>.zip
  S-->>N: zip (sem verificar quem pediu)
```

## 2. Anti-padrões

A coluna "Decisão que resolve" indica a ADR, com o link para ela ([índice das ADRs](../adr/README.md)).

| # | Onde | Problema | Decisão que resolve | ADR |
|---|---|---|---|---|
| 1 | `main.go:117` (`handleVideoUpload` → `processVideo`) | Processamento **síncrono dentro da requisição**: a conexão fica aberta durante todo o ffmpeg; se ela cair, o trabalho se perde | A API responde na hora, e o processamento é assíncrono por fila | [H-02](../adr/ADR-H-02-mensageria-sns-sqs.md) |
| 2 | `main.go:48-49`, `68-73`, `96`, `129`, `161` | Estado em disco local (`uploads/`, `outputs/`, `temp/`): impede mais de uma réplica, e um restart perde tudo | Vídeos e zips no S3, metadados no RDS; pods stateless | [H-03](../adr/ADR-H-03-upload-e-download-pre-assinados.md), [H-06](../adr/ADR-H-06-banco-por-servico.md) |
| 3 | `main.go:51-60` | Nenhuma rota exige autenticação | Cognito + JWT authorizer + validação nos serviços | [H-04](../adr/ADR-H-04-identidade-cognito.md) |
| 4 | `main.go:253-279` | `/api/status` lista os zips **de todos** | Listagem filtrada pelo `sub` do token; 404 para vídeo de outro usuário | [H-01](../adr/ADR-H-01-servicos-e-repositorios.md) |
| 5 | `main.go:236-251` e `49` | Download pelo nome do arquivo, sem checar o dono. O nome é previsível (timestamp, item 12), então dá para enumerar os zips de outras pessoas. O `r.Static("/outputs")` expõe os mesmos arquivos por outra rota | URL pré-assinada curta, gerada só depois de checar o dono | [H-03](../adr/ADR-H-03-upload-e-download-pre-assinados.md) |
| 6 | `main.go:76-115` | O upload passa pelo servidor (memória e disco da API), sem limite de tamanho | Upload direto ao S3 com URL pré-assinada e tamanho limitado na assinatura | [H-03](../adr/ADR-H-03-upload-e-download-pre-assinados.md) |
| 7 | `main.go:56`, `117`, `135` | Um processo só e sem limite de concorrência: cada requisição dispara um ffmpeg, e o ffmpeg roda **sem timeout** (`exec.Command` sem contexto) | Worker escalado por KEDA, 1 vídeo por pod, fila absorvendo os picos, timeout no processamento | [H-05](../adr/ADR-H-05-escala-do-worker-keda.md) |
| 8 | `main.go:142-148`, `163-169` | Sem retry nem DLQ: um erro devolve 200 com `success: false`, e o pedido some | Retries do SQS, DLQ, reconciliação e notificação | [H-02](../adr/ADR-H-02-mensageria-sns-sqs.md), [H-09](../adr/ADR-H-09-estados-erros-e-reconciliacao.md) |
| 9 | Projeto todo | Nenhuma notificação: o usuário só sabe do resultado se a página continuar aberta | Serviço de notificação por e-mail | [H-11](../adr/ADR-H-11-notificacao-smtp-gmail.md) |
| 10 | `main.go:146` (também `80`, `102`, `112`, `167`) | stderr do ffmpeg e `err.Error()` devolvidos ao cliente: vazam caminhos internos e detalhes do servidor | Código de erro de domínio para o usuário; detalhe só no log | [H-09](../adr/ADR-H-09-estados-erros-e-reconciliacao.md) |
| 11 | `main.go:281-291` | Validação só pela extensão do nome. Aceita 7 formatos (inclui wmv e flv), mas a mensagem de erro da linha `89` cita só 4 | Extensão + content-type + tamanho assinado + `ffprobe` no worker | [H-03](../adr/ADR-H-03-upload-e-download-pre-assinados.md) |
| 12 | `main.go:94-95`, `129`, `160` | Nome por timestamp com resolução de segundos: dois uploads no mesmo segundo **compartilham** o `temp/` e sobrescrevem o mesmo zip | `videoId` UUID na chave do S3 | [H-03](../adr/ADR-H-03-upload-e-download-pre-assinados.md) |
| 13 | `main.go:35-46` | CORS `*` | Frontend e API na mesma origem (API Gateway); CORS do bucket restrito à URL do API Gateway | [H-10](../adr/ADR-H-10-frontend-react-nginx.md) |
| 14 | `main.go:293-496` | HTML, CSS e JavaScript embutidos numa string do Go | Frontend React separado, com pipeline próprio | [H-10](../adr/ADR-H-10-frontend-react-nginx.md) |
| 15 | `Dockerfile:4`, `13`, `16`, `25` | `go run` em imagem de build (`golang:1.21-alpine`), roda como root, sem multi-stage, `COPY . .` inteiro, `go mod tidy` no build (build não reprodutível), sem healthcheck | Multi-stage com JRE slim, usuário não root, healthcheck, ffmpeg só na imagem do worker | [H-15](../adr/ADR-H-15-java-e-ffmpeg.md) |
| 16 | Projeto todo (nenhum `_test.go`) | Sem testes | JUnit, Testcontainers, Cucumber, Vitest, k6; cobertura ≥ 80% e SonarCloud | [H-12](../adr/ADR-H-12-pipeline-padrao-e-ruleset.md) |
| 17 | `main.go:62-63`, `127`, `158`, `171`; `33` | Logs com `fmt.Println` e emojis, sem estrutura nem correlação; Gin em modo debug (`gin.Default()` sem `GIN_MODE=release`) | Logs JSON com `correlationId` e `videoId`; traces OTel | [H-13](../adr/ADR-H-13-observabilidade-datadog-otel.md) |
| 18 | `main.go:160-163`, `119-121` | `outputs/` cresce sem limite. O vídeo original só é apagado quando o processamento dá certo, então cada falha deixa o arquivo para sempre em `uploads/` | Lifecycle do S3 de 7 dias nos dois prefixos | [H-16](../adr/ADR-H-16-retencao-por-lifecycle.md) |
| 19 | Projeto todo (sem `.github/`) | Sem CI/CD | GitHub Actions com QG bloqueante e deploy automático | [H-12](../adr/ADR-H-12-pipeline-padrao-e-ruleset.md) |
| 20 | `main.go` inteiro (`package main` único) | Tudo num binário só: página, API, processamento e armazenamento | Serviços por contexto, com dados próprios | [H-01](../adr/ADR-H-01-servicos-e-repositorios.md) |

### 2.1 Achados que não estavam na hipótese (A7 do plano)

Encontrados na leitura do código. Eles alimentam o threat model (T1.14) e o event storming (T1.02).

| # | Onde | Problema | Para onde vai |
|---|---|---|---|
| E1 | `main.go:48` | `r.Static("/uploads")` serve os **vídeos originais** de qualquer usuário a quem souber o nome. Somado ao item 18, todo vídeo que falhou fica exposto | T1.14 (bucket privado, sem rota estática); H-03 |
| E2 | `main.go:437` + `448` | O frontend joga a mensagem do servidor no `innerHTML`. Como a mensagem de erro inclui a saída do ffmpeg, que contém o nome do arquivo enviado (`95`), um nome de arquivo com HTML vira XSS | T1.14 (escape do nome na tela e no e-mail); H-10 |
| E3 | `main.go:142`, `150` | Sem limite de duração: um vídeo de 1 h gera 3.600 PNGs em `temp/` e um zip de vários GB, tudo na mesma requisição | QD-01 (T1.07); hot spot no T1.02 |
| E4 | `main.go:71`, `120`, `130`, `195` | Erros ignorados: `os.MkdirAll`, `os.Remove` e o `zipWriter.Close()` em `defer`. Se o `Close` falhar, o zip fica sem o diretório central (corrompido) e mesmo assim a resposta é de sucesso | Processador: validar o zip antes de publicar `ProcessamentoConcluido` (F5) |
| E5 | `main.go:173-183` | A resposta devolve o nome de cada frame (`images`): para vídeos longos, a resposta cresce com a quantidade de frames | OpenAPI (T1.10): só `qtdFrames` |

## 3. O que é mantido do protótipo (regra de produto)

- **Extração com `ffmpeg -vf fps=1`**: 1 frame por segundo, fixo.
- **Saída em PNG**, um zip por vídeo (`frames.zip`), com os frames numerados (`frame_%04d.png`).
- **Formatos aceitos:** mp4, mov, avi, mkv e webm. A decisão #8 do plano reduziu os 7 formatos do protótipo para 5: saem wmv e flv, que são formatos legados e pouco usados.
- **O que muda na regra:** o arquivo original passa a ter limite de 500 MB, e vídeos e zips passam a expirar em 7 dias.
