# Estratégia de testes

> **Pergunta que este documento responde:** que testes provam cada requisito, em que repositório e em que fase, e com quais metas de qualidade.
> **Base:** os [requisitos](requisitos.md) (RF, critérios de aceite CA, RP e RNF), a [máquina de estados](estados-do-video.md), os [contratos](../contratos/eventos.md) e o [threat model](threat-model.md).
> **Regra:** todo RF e todo RNF tem pelo menos um teste e uma fase (seção 4). Um teste que não roda no CI ou numa janela com evidência não conta.

## 1. Pirâmide por repositório

| Camada | `fiapx-videos` | `fiapx-processador` | `fiapx-notificacao` | `fiapx-frontend` | `fiapx-infra` |
|---|---|---|---|---|---|
| **Unitário** | Agregado `Video` e a **matriz estado × gatilho inteira** (teste parametrizado, uma linha por célula da matriz), guardas do reprocessamento, cálculo de `expiraEm` e `reprocessavel` | Classificação de erros (código e `permanente`), montagem da chave do zip, comando do ffmpeg (filtros `fps` e `scale`) | Texto do e-mail por código de erro, escape do nome | Componentes e páginas (Vitest + Testing Library) | — |
| **Integração** | Testcontainers (PostgreSQL) + LocalStack (S3, SQS, SNS): outbox, consumidores, reconciliação, presigner, adapter do `ObjectCreated` | **ffmpeg real** com as fixtures (seção 5) + LocalStack (S3, SQS, SNS): job completo, heartbeat, último recebimento | LocalStack (DynamoDB, SQS) + GreenMail: envio único, duplicata, falha do SMTP | MSW com os exemplos do OpenAPI | `local/verificar.sh` no `docker-compose` (F2) |
| **Contrato** | Produtor: `VideoProntoParaProcessar` e `VideoFalhou` gerados pelo código validam contra o schema. Consumidor: os exemplos de `Processamento*` e do `ObjectCreated` são processados. API: respostas validadas contra o OpenAPI | Produtor: os 3 eventos de resultado validam contra o schema. Consumidor: o exemplo de `VideoProntoParaProcessar` é processado | Consumidor: o exemplo de `VideoFalhou` é processado | Tipos gerados do OpenAPI (`openapi-typescript`); o MSW usa os exemplos do contrato | — |
| **BDD** | `processamento_video.feature` (`# language: pt`) com o worker simulado (seção 3) | — | — | — | — |
| **E2E** | Job `e2e` no CD: caminho feliz e falha, contra o EKS (F8) | — | — | Fluxo completo no navegador na janela da F7 (manual, com evidência) | `smoke-borda.sh` (F3) |
| **Carga** | — | — | — | — | k6 `testes/carga/pico.js` + `verificar-perdas.sh` (F8) |
| **Caos** | Vídeos parado enquanto chegam resultados (F8) | Pod morto no meio do job; mensagem envenenada → DLQ (F8) | — | — | `scripts/caos.sh` (F8) |

**Ferramentas:** JUnit 5, AssertJ, Mockito, Testcontainers, LocalStack 4.x, Cucumber-JVM, GreenMail, `swagger-request-validator` (respostas contra o OpenAPI), `networknt/json-schema-validator` (mensagens contra o JSON Schema 2020-12), JaCoCo; Vitest, Testing Library, MSW; k6.

## 2. Testes de contrato

Os contratos ficam neste repositório. Cada serviço **copia** os arquivos de que precisa para `src/test/resources/contratos/` com um script, que grava o commit de origem num arquivo `VERSAO`. Uma mudança de contrato começa por um PR aqui (regra 4 do [versionamento](../contratos/eventos.md#8-versionamento)).

| Contrato | Produtor testa | Consumidor testa |
|---|---|---|
| `VideoProntoParaProcessar` v1 | Vídeos: a mensagem gerada pelo caso de uso valida contra o schema | Processador: o exemplo é desserializado e inicia o job |
| `ProcessamentoIniciado`, `Concluido` e `Falhou` v1 | Processador: cada mensagem gerada valida contra o schema | Vídeos: cada exemplo aplica a transição esperada |
| `VideoFalhou` v1 | Vídeos: valida contra o schema (e, portanto, sem `email`) | Notificação: o exemplo gera exatamente um e-mail |
| `ObjectCreated` (S3) | — (AWS) | Vídeos: o exemplo leva o vídeo a `NA_FILA`; o `s3:TestEvent` é descartado |
| OpenAPI do Vídeos | Vídeos: os testes de API validam cada resposta contra o `videos.openapi.yaml` | Frontend: tipos gerados e mocks com os exemplos; o `tsc` quebra se o contrato mudar |

No próprio `fiapx-arquitetura`, o `scripts/validar-contratos.sh` garante que os exemplos continuam válidos e que os inválidos continuam recusados.

## 3. Cenários BDD (`processamento_video.feature`)

Os critérios de aceite dos [requisitos](requisitos.md#11-critérios-de-aceite) viram cenários. O Processador é **simulado** (um passo publica o evento de resultado na fila do Vídeos), e o relógio é injetado (`Clock`) para os prazos.

| Cenário | Critérios |
|---|---|
| Upload e processamento com sucesso | CA02.1, CA02.2, CA03.1 (simulado), CA05.1 |
| Formato, tamanho e limite de 10 em andamento | CA02.4, CA02.5, CA02.6 |
| Falha com `VideoFalhou` publicado e sem e-mail no evento | CA03.5 (simulado), CA06.1 (lado do Vídeos) |
| Reprocessar: aceito, fora de `FALHOU`, por violação de regra, original expirando | CA07.1, CA07.2, CA07.3, CA07.5, CA07.6 |
| Resultado atrasado da tentativa anterior é ignorado | CA07.4 |
| Isolamento entre usuários (detalhe, download e reprocessar) | CA04.1, CA04.2 |
| Tempo esgotado em `NA_FILA` e em `PROCESSANDO`; upload expirado | RP12 (T6, T7, T8) |
| Download antes de concluir e depois da retenção | CA05.2, CA05.3 |

O corte 4 do plano não afeta o BDD: ele reduz só o E2E.

## 4. Requisito → teste → fase

| Requisito | Teste que prova | Fase |
|---|---|---|
| RF01 Cadastro e login | `smoke-borda.sh` (401 sem token); testes do Resource Server com `jwt()`; Vitest do login com MSW; fluxo no navegador | F3 · F4 · F7 |
| RF02 Enviar vídeos | BDD (CA02.1 a CA02.6); integração do presigner; PoC do PUT de 500 MB e do tamanho assinado (CA02.7); Vitest do Dropzone com vários arquivos (CA02.3) | F3 · F4 · F7 |
| RF03 Extrair os frames | Integração do Processador com ffmpeg real e as fixtures (CA03.1 a CA03.5) | F5 |
| RF04 Listar os próprios vídeos | BDD de isolamento e paginação (CA04.1 a CA04.4); Vitest da lista | F4 · F7 |
| RF05 Baixar o pacote | BDD do download (CA05.1 a CA05.3) | F4 |
| RF06 E-mail de falha | Integração da Notificação com GreenMail (CA06.1 a CA06.3); e-mail real na janela | F6 |
| RF07 Reprocessar | BDD do reprocessamento (CA07.1 a CA07.6) | F4 |
| RNF01 Processamento concorrente | Janela da F5 (3 vídeos com logs sobrepostos); k6 com KEDA escalando | F5 · F8 |
| RNF02 Nenhuma perda em picos | k6 (50 uploads em 1 min) + `verificar-perdas.sh` = 0 | F8 |
| RNF03 API responsiva | Thresholds do k6 (p95 < 500 ms) | F8 |
| RNF04 Durabilidade | Caos: pod do Processador morto no meio; Vídeos reiniciado com resultados chegando | F8 |
| RNF05 Tempo de processamento | PoC T3.10 (vídeos de 1 e 5 min em 720p e 1080p); métrica `fiapx.processamento.duracao` | F3 · F5 |
| RNF06 Tempo de notificação | Diferença entre `VideoFalhou.occurredAt` e o registro `ENVIADA` (log e métrica) | F6 · F8 |
| RNF07 Segurança | Smoke de borda (401); BDD de isolamento (404); teste de 429; testes do [threat model](threat-model.md) (coluna "Como é testada") | F3 · F4 · F5 · F6 · F7 |
| RNF08 Escalabilidade | Manifestos (HPA, `ScaledObject`) e evidência de escala no pico | F3 · F5 · F8 |
| RNF09 Qualidade | CI de cada repositório: JaCoCo/Vitest ≥ 80%, QG do SonarCloud, BDD verde | F2 · F4–F7 |
| RNF10 Custo | Saldo do Lab antes e depois de cada janela | F3 em diante |
| RNF11 Observabilidade | Um trace com os 3 serviços; dashboard e monitores aplicados por script | F9 |
| RP03 e RP05 (5 min e 1080p) | CA03.2 a CA03.4 | F5 |
| RP09 e RP10 (limite e throttling) | BDD do limite (CA02.6); teste de 429 | F3 · F4 |
| RP12 (prazos) | Unitários da reconciliação com `Clock` fixo; BDD de tempo esgotado | F4 |
| Máquina de estados (ADR-H-09) | Unitário parametrizado com todas as células da matriz estado × gatilho | F4 |
| Idempotência (ADR-H-08) | Mesma mensagem entregue 2 vezes em cada consumidor: um efeito só (Vídeos, Notificação); Processador: zip na mesma chave | F4 · F5 · F6 |

## 5. Fixtures de vídeo

Os vídeos de teste são **gerados** pelo ffmpeg a partir de fontes sintéticas (`testsrc`), por um script versionado no `fiapx-processador` (`scripts/gerar-fixtures.sh`). Assim não há conteúdo de terceiros nem questão de licença: as fixtures seguem a licença MIT do repositório.

| Fixture | Como é gerada | Tamanho aproximado | Resultado esperado |
|---|---|---|---|
| `valido-3s.mp4` | `ffmpeg -f lavfi -i testsrc=duration=3:size=320x240:rate=10 -pix_fmt yuv420p` | < 100 KB | `CONCLUIDO`, 3 frames (± 1) |
| `corrompido.mp4` | Os primeiros 2 KB de `valido-3s.mp4` | 2 KB | `VIDEO_INVALIDO` |
| `sem-frames.mp4` | `valido-3s.mp4` com os bytes do `mdat` zerados (o `moov` fica íntegro). **Não há receita estável para `SEM_FRAMES`**: nos ffmpeg 4.4, 6.1 e 8.1 todas as variações testadas (mdat zerado ou truncado, `stsz` zerado, trilha vazia, NAL sem fatia) terminam com código ≠ 0 | < 100 KB | `VIDEO_INVALIDO` (o `SEM_FRAMES`, ffmpeg com saída 0 e nenhum PNG, é coberto no teste do adapter com um ffmpeg falso) |
| `longo-6min.mp4` | `testsrc` de 6 min em 160×120 a 1 fps | < 1 MB | `DURACAO_EXCEDIDA` sem extrair frames |
| `4k-2s.mp4` | `testsrc` de 2 s em 3840×2160 | < 2 MB | Frames em 1920×1080 (CA03.2) |
| `playlist-disfarcada.mp4` | Texto de uma playlist m3u8 apontando para um endereço local, salvo com extensão `.mp4` | < 1 KB | `VIDEO_INVALIDO`, sem conexão de rede (TM-08). O ffprobe sai com 1 sem informar o formato nas 3 versões (o 4.4 reconhece o HLS e é barrado pela `-protocol_whitelist file`; o 6.1 e o 8.1 nem o reconhecem com a extensão `.mp4`). O teste abre um `ServerSocket` no endereço da playlist e confere que ninguém conectou |

O teste de carga (F8) usa vídeos pequenos (alguns segundos) gerados da mesma forma: o objetivo é provar a fila, não o ffmpeg.

## 6. Metas de qualidade

| Meta | Valor | Onde é verificada |
|---|---|---|
| Cobertura de linhas por serviço Java | **≥ 80%** (JaCoCo; ficam fora só as classes `*Application` e de configuração pura) | CI (`servico-ci`) e Quality Gate |
| Cobertura do frontend | **≥ 80%** (Vitest, provider v8) | CI (`frontend-ci`) e Quality Gate |
| Quality Gate do SonarCloud | Verde e **bloqueante** no PR (check obrigatório do ruleset) | Ruleset da `main` (F2) |
| BDD | Todos os cenários da seção 3 verdes no CI do `fiapx-videos` | CI |
| Contratos | `validar-contratos.sh` verde no `fiapx-arquitetura`; testes de contrato verdes nos serviços | CI |
| Pico | 0 perdidos e p95 < 500 ms | Relatório do k6 (F8) |

## 7. Onde cada teste roda

| Momento | O que roda | Bloqueia? |
|---|---|---|
| PR (CI) | Unitário, integração (Testcontainers + LocalStack), contrato, BDD, cobertura, SonarCloud | **Sim**: check obrigatório do ruleset |
| Merge na `main` (CD) | Build da imagem, deploy no EKS (se ligado), smoke e E2E | Sim: o deploy falha visivelmente |
| Janela de integração | PoCs (F3), fluxo real (F4–F7), pico e caos (F8), trace (F9) | Evidência registrada no relatório da fase |
