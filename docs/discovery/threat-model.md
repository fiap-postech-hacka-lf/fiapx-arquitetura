# Threat model (STRIDE leve)

> **Pergunta que este documento responde:** o que pode ser atacado ou abusado no FIAP X, o que impede cada ataque, em que repositório e fase a defesa é implementada e como ela é testada.
> **Base:** o [modelo de dados](modelo-de-dados.md), o [catálogo de eventos](../contratos/eventos.md), o [OpenAPI](../contratos/videos.openapi.yaml), os achados E1 e E2 do [projeto base](projeto-base.md) e as perguntas QD-01, QD-03 e QD-08.
> **Método:** STRIDE por fluxo de dados que cruza uma fronteira de confiança. **S**poofing (falsificação de identidade), **T**ampering (adulteração), **R**epudiation (negação de autoria), **I**nformation disclosure (vazamento), **D**enial of service (negação de serviço) e **E**levation of privilege (elevação de privilégio).
> **Revisão:** 👤 o Lenilson revisa as linhas "aceito" (seção 4).

## 1. Fluxo de dados e fronteiras de confiança

```mermaid
flowchart LR
  subgraph Z0["Z0: Internet (não confiável)"]
    NAV["Navegador<br/>(frontend + usuário)"]
  end
  subgraph Z1["Z1: Borda AWS (pública)"]
    APIGW["API Gateway<br/>JWT authorizer"]
    COG["Cognito"]
    S3["S3 (bucket privado)"]
  end
  subgraph Z2["Z2: Cluster EKS (privado)"]
    ING["NLB + Traefik"]
    VID["Vídeos"]
    PROC["Processador<br/>(ffmpeg)"]
    NOT["Notificação"]
  end
  subgraph Z3["Z3: Serviços gerenciados (IAM)"]
    RDS[("RDS")]
    DDB[("DynamoDB")]
    MQ{{"SNS + SQS"}}
    SM["Secrets Manager"]
  end
  subgraph Z4["Z4: Terceiros"]
    GM["Gmail"]
  end

  NAV -- "F1: senha, tokens" --> COG
  NAV -- "F2: JWT + pedidos" --> APIGW --> ING --> VID
  NAV -- "F3: arquivo original (URL assinada)" --> S3
  S3 -- "F4: pacote de frames (URL assinada)" --> NAV
  VID -- "F5: estado, outbox" --> RDS
  S3 -. "F6: ObjectCreated" .-> MQ
  VID -. "F7: eventos" .-> MQ
  MQ -. "F8: VideoProntoParaProcessar" .-> PROC
  PROC -- "F9: original → zip" --> S3
  MQ -. "F10: VideoFalhou" .-> NOT
  NOT -- "F11: AdminGetUser" --> COG
  NOT -- "F12: senha SMTP" --> SM
  NOT -- "F13: e-mail" --> GM
  NOT --> DDB
```

**Fronteiras que importam:**

- **Z0 → Z1/Z2:** tudo o que vem do navegador é não confiável: o token, o corpo do pedido, o **nome do arquivo** e o **conteúdo do arquivo original**.
- **Z1 (S3) → Z2 (Processador):** o arquivo original atravessa a fronteira sem ser inspecionado pela API. Quem o lê primeiro é o ffprobe, dentro do pod do Processador: é a superfície de ataque mais perigosa do sistema.
- **Z2 → Z3:** no AWS Academy, todos os pods usam a **mesma LabRole** (não há IRSA nem roles por serviço). A separação entre serviços é por convenção e por queue policy, não por IAM (TM-19).

## 2. Ativos

| Ativo | Por que importa |
|---|---|
| Arquivos originais e pacotes de frames | Conteúdo privado do usuário |
| Estado do vídeo e histórico | O que o usuário vê; prova de quem pediu o quê |
| E-mail do usuário | Dado pessoal (fica só no Cognito) |
| Tokens do Cognito | Dão acesso aos vídeos do usuário |
| Senha de app do Gmail | Permite enviar e-mail em nome da conta |
| Credenciais da sessão do Academy (LabRole) | Dão acesso a toda a conta AWS do Lab |
| Capacidade (CPU, disco, fila) e crédito do Lab | Um abuso atrasa todos os usuários e consome o saldo (US$ 43) |

## 3. Ameaças

| # | Ameaça | STRIDE | Ativo | Mitigação | Onde (repositório, fase) | Como é testada |
|---|---|---|---|---|---|---|
| TM-01 | Token forjado, expirado ou de outro user pool | S | API, vídeos | JWT authorizer do API Gateway (assinatura, `iss`, `exp`, `client_id`) e validação de novo no Vídeos (Resource Server: JWKS do pool, RS256, `iss`, `exp`, `token_use = access`, `client_id`) | `fiapx-infra` (borda, F3); `fiapx-videos` (F4) | `smoke-borda.sh`: 401 sem token, com token expirado e com token de outro pool (F3). Testes de segurança com `jwt()` (CA01.4, F4) |
| TM-02 | Ver, baixar ou reprocessar o vídeo de outro usuário (IDOR) | I · E | Vídeos e arquivos | Toda consulta filtra por `usuario_id` do `sub` **na própria consulta**; vídeo alheio responde **404**, igual ao inexistente; as chaves do S3 são montadas no servidor | `fiapx-videos` (F4) | Cenário BDD de isolamento (CA04.2), cobrindo detalhe, download e reprocessar (F4) **Feito na F4:** cenário BDD "Cada usuário só enxerga os próprios vídeos" e, na janela de 2026-12-19, usuário 02 em detalhe, download e reprocessar do vídeo do 01 mais um UUID aleatório: 404 nos 4 (`smoke-videos.sh`, item 15). |
| TM-03 | Enumeração de ids de vídeo | I | Vídeos | `videoId` UUID aleatório; 404 indistinto; throttling | `fiapx-videos` (F4); borda (F3) | Teste com UUID aleatório → 404 (F4) **Feito na F4:** UUID aleatório → 404 na janela (item 15); o controller recebe o `id` como texto, e um que não é UUID também responde 404. |
| TM-04 | URL pré-assinada vazada (log, histórico do navegador, proxy) | I | Arquivos | Validade ≤ 15 min (RP11); emitida só ao dono, depois da checagem; **a URL nunca é registrada em log** (só a chave); download com `Content-Disposition: attachment`; `Referrer-Policy: no-referrer` no nginx | `fiapx-videos` (F4); `fiapx-frontend` (F7) | Teste unitário do presigner (expiração ≤ 900 s) e teste de log sem `X-Amz-Signature` (F4) **Feito na F4:** URL com `X-Amz-Expires=900` (item 7 do smoke); nenhuma URL assinada, token ou e-mail nas 243 linhas de log da janela (item 17); download com `frames-<videoId>.zip`, sem o nome do usuário. |
| TM-05 | Upload acima de 500 MB ou de outro tipo | T · D | Bucket, custo, disco do worker | Tamanho declarado ≤ 500 MB na API; tamanho e `Content-Type` **assinados** (PUT) ou `content-length-range` (POST); o ffprobe confere o contêiner real e a duração antes de extrair | `fiapx-videos` (F4); `fiapx-processador` (F5) | CA02.5 (F4); CA02.7 na PoC T3.09 (F3); CA03.4 e CA03.5 (F5) |
| TM-06 | Reenvio pela mesma URL, enquanto ela vale, trocando o arquivo original depois do `ObjectCreated` (HS-14) | T | Arquivo original | O `ObjectCreated` fora de `AGUARDANDO_UPLOAD` é ignorado. O PUT assina `If-None-Match: *` (escrita condicional do S3): o reenvio é recusado com 412 (PoC T3.09 e janela da F4) | `fiapx-videos` (F4); PoC T3.09 | PoC T3.09: segundo PUT com a mesma URL é recusado (412) ou o risco é aceito com justificativa **Feito na F4:** `UploadIT` (LocalStack conferindo a assinatura: outro tamanho → 403 e reenvio → 412) e, na AWS, itens 8 e 10 do smoke (403 e 412). |
| TM-07 | Vídeo malicioso explorando uma falha do ffmpeg (execução de código no decoder) | E | Pod do Processador e a credencial da LabRole | Contêiner **não root**, `readOnlyRootFilesystem` com `emptyDir` só em `/trabalho`, `allowPrivilegeEscalation: false`, `capabilities: drop ALL`, seccomp `RuntimeDefault`; timeout do ffmpeg de 10 min e do ffprobe de 30 s; ambiente limpo (só `PATH`); ffmpeg de pacote atualizado na imagem. **Revisado na F5:** a imagem Alpine tem o shell do busybox, então o "sem shell na imagem final" virou risco aceito (seção 4) | `fiapx-processador` (F5) | Teste do manifesto (os campos de `securityContext` presentes) e teste de timeout com um processo que não termina (F5) **Feito na F5:** `ManifestosK8sTest` (`securityContext`, `emptyDir` com `sizeLimit`, recursos) e o teste do adapter com um processo que não termina, morto por `destroyForcibly`; ambos verdes no CI. |
| TM-08 | Arquivo que faz o ffmpeg **ler arquivos locais ou URLs** (playlist HLS ou `concat` disfarçado de `.mp4`): leitura de arquivo e SSRF, inclusive contra o endpoint de metadados da instância | I · E | Credenciais, rede interna | O ffprobe só aceita os `format_name` dos 5 contêineres (mp4/mov, avi, matroska/webm); ffprobe e ffmpeg rodam com `-protocol_whitelist file` sobre o arquivo local baixado. O endpoint de metadados **não** pode ser bloqueado no Academy (os pods dependem dele para a LabRole), por isso a defesa fica no ffmpeg | `fiapx-processador` (F5) | Fixture `playlist-disfarcada.mp4` (m3u8 apontando para um endereço local): termina sem nenhuma conexão de rede (F5) **Feito na F5:** o teste abre um `ServerSocket` no endereço da playlist e ninguém conecta; o ffprobe sai com 1 sem informar o formato, então o código é `VIDEO_INVALIDO` (QF5-01), e na janela da F5 o `playlist-disfarcada.mp4` terminou em `FALHOU` com `VIDEO_INVALIDO`. |
| TM-09 | "Zip bomb": vídeo pequeno que explode em frames, disco e CPU | D | Nó, disco, outros jobs | Duração ≤ 5 min verificada **antes** de extrair (RP03); teto de 1080p (RP05); `ephemeral-storage` limitado; 1 vídeo por pod; timeout de 10 min | `fiapx-processador` (F5) | CA03.4 (6 min → `DURACAO_EXCEDIDA` sem extrair) e CA03.2 (4K → 1080p) (F5); disco medido na PoC T3.10 |
| TM-10 | Flood de pedidos de upload | D | API, custo | Throttling por rota (RP10: 10 req/s, burst 50 no POST); limite de 10 vídeos em andamento por usuário (RP09); a URL expira em 15 min | `fiapx-infra` (borda, F3); `fiapx-videos` (F4) | Teste de 429 acima do limite (F3, F8); BDD do limite (CA02.6, F4) **Feito na F4:** cenário BDD "Limite de 10 vídeos em andamento" e `UploadIT` (o 11º é recusado); 429 na borda: `smoke-borda.sh`, item 10. |
| TM-11 | Muitos usuários enchendo a fila de processamento | D | Tempo de espera | A fila guarda tudo (14 dias), o KEDA escala até o limite do cluster, e a reconciliação tem prazo de fila de 2 h | `fiapx-processador` (F5); F8 | Teste de pico (RNF02, F8). Sem cota diária: **aceito** (seção 4) |
| TM-12 | Senha de app do Gmail vazada | I | Conta Gmail | Secrets Manager → Secret do K8s só no namespace `fiapx`; nunca em log, nem no repositório, nem em variável de workflow; senha de app revogável sem trocar a senha da conta | `fiapx-notificacao` (F6) | Revisão do PR e push protection do GitHub; análise do SonarCloud (F6) |
| TM-13 | Credenciais do Academy vazadas pelo CI | I | Conta AWS | GitHub Secrets; nenhum `echo` de credencial; sessão expira em 4 h | `fiapx-infra` (workflows, F2) | Revisão dos workflows (F2). Risco residual **aceito**: credencial de vida curta |
| TM-14 | E-mail com conteúdo injetado pelo nome do arquivo (HTML ou quebra de cabeçalho) | T | Usuário, reputação | Nome escapado no corpo HTML; CR e LF removidos do assunto; o e-mail não tem link com dados do usuário | `fiapx-notificacao` (F6) | CA06.3 (`<b>x</b>.mp4` escapado) e teste com `\r\n` no nome (F6) |
| TM-15 | XSS pelo nome do arquivo na tela (achado E2) | T · E | Sessão do usuário | React escapa por padrão; regra de lint que proíbe `dangerouslySetInnerHTML`; CSP no nginx (`default-src 'self'` mais os domínios do Cognito e do S3) | `fiapx-frontend` (F7) | Teste Vitest com `<img src=x onerror=alert(1)>.mp4` na lista; ESLint `react/no-danger` no CI (F7) |
| TM-16 | Dados pessoais em logs, filas e DLQs | I | E-mail do usuário | Eventos sem e-mail (QD-03; o schema do `VideoFalhou` **recusa** `email`); logs só com `usuarioId`; o e-mail não é gravado no `fiapx-notificacoes` | Contratos (F1); `fiapx-notificacao` (F6) | Exemplo inválido `VideoFalhou.v1.com-email.json` recusado (F1, feito); teste de contrato do produtor (F4) |
| TM-17 | Detalhe interno na resposta de erro (stack, stderr do ffmpeg: anti-padrão 10) | I | Servidor | `ProblemDetail` com `codigo` estável; handler global sem stack; stderr só no log do Processador; o evento não tem campo de detalhe técnico | `fiapx-videos` (F4); `fiapx-processador` (F5) | Teste do handler: um 500 não tem stack nem mensagem da exceção (F4) **Feito na F4:** `GlobalExceptionHandlerTest.erroInesperadoNaoVazaDetalheInterno` e `ErrosHttpIT`. **Feito na F5:** o Processador não tem API; o stderr do ffmpeg vai só para o log, truncado em 4 KB, e nenhum evento tem campo de detalhe técnico (`ContratoSchemaTest` valida os 3 eventos gerados). |
| TM-18 | Bucket público ou rota que serve arquivos (achado E1) | I | Todos os arquivos | Block Public Access (4 opções), `BucketOwnerEnforced`, política só HTTPS; a API não tem rota de arquivos | `fiapx-videos` (`infra/`, F4) | Na janela da F4: `GET` anônimo de um objeto → 403 **Feito na F4:** `GET` anônimo → 403 (item 16 do smoke); configuração do bucket conferida com `get-bucket-*` na janela de 2026-12-19. |
| TM-19 | Mensagem forjada ou alterada numa fila | S · T | Estado do vídeo | Queue policy aceita só o tópico ou o bucket de origem (`aws:SourceArn`); o consumidor valida o envelope e aplica as guardas de estado e de `tentativa`. **Residual aceito:** todos os pods usam a LabRole, então um pod comprometido pode publicar em qualquer fila | F3 a F6 | Revisão das queue policies no Terraform (F4–F6); aceito (seção 4) |
| TM-20 | Usuário nega ter enviado ou reprocessado um vídeo | R | Histórico | Histórico de status com `correlation_id`, tentativa e data; logs com `correlationId` e `usuarioId`; o vídeo é sempre do `sub` que o criou | `fiapx-videos` (F4) | BDD CA04.3 (histórico completo) (F4) **Feito na F4:** histórico de cada transição, com `correlation_id` e tentativa, gravado na mesma transação (`VideoRepositoryAdapterIT`, `UploadIT`, `ResultadosIT`); o detalhe do vídeo expirado na janela mostra o histórico. |
| TM-21 | Clickjacking e cabeçalhos ausentes no frontend | T | Sessão do usuário | nginx com `Content-Security-Policy` (`frame-ancestors 'none'`), `X-Content-Type-Options: nosniff` e `Referrer-Policy` | `fiapx-frontend` (F7) | Smoke da F7 confere os cabeçalhos com `curl -I` |
| TM-22 | Token roubado do navegador (o Amplify guarda no `localStorage`) | I | Sessão | Access token de 1 h; refresh token revogável; CSP sem scripts de terceiros (TM-15) | `fiapx-infra` (Cognito, F3); `fiapx-frontend` (F7) | **Aceito** (seção 4) |
| TM-23 | Dependência ou imagem com vulnerabilidade conhecida | E | Todos os serviços | Imagens base slim atualizadas; Dependabot nos 6 repositórios; SonarCloud | F2 | Alertas do Dependabot e QG do SonarCloud no PR (F2 em diante) |

## 4. Riscos aceitos

| # | Risco residual | Por que é aceito |
|---|---|---|
| TM-11 | Sem cota diária por usuário: muitos usuários legítimos podem atrasar a fila | O limite de 10 em andamento e o throttling cobrem o abuso de um usuário; a fila não perde nada; a cota está fora do escopo ([requisitos](requisitos.md#5-fora-do-escopo)) |
| TM-13 | Credencial do Academy nos secrets do GitHub | Vale por 4 h e é regravada pelo `atualizar-credenciais.sh`; não há alternativa (OIDC não é permitido no Academy) |
| TM-19 | LabRole única para todos os pods | Limitação do AWS Academy (sem IRSA nem criação de roles). Mitigado pelas queue policies e pela validação no consumidor; num ambiente real, cada serviço teria a própria role com o mínimo de permissões |
| TM-22 | Tokens no `localStorage` | Padrão do Amplify; trocar por cookies `HttpOnly` exigiria um backend de sessão. Mitigado pela validade curta e pela CSP |
| TM-07 (parte) | A imagem do Processador tem o shell do busybox (Alpine), contra o "sem shell" previsto | Mantém a base do template e é bem menor que a Noble da PoC (565 MB contra 981 MiB). Compensado por não root (10001), `readOnlyRootFilesystem`, `drop ALL` e seccomp; o pod não monta o token da service account (`automountServiceAccountToken: false`) e o ffmpeg só lê o arquivo local (TM-08). Decidido na F5 (F5-a) |
| TM-06 | Sobrescrita do original durante a validade da URL, se o `If-None-Match` não funcionar | A janela é de 15 min, só o dono tem a URL, e o efeito atinge só o próprio vídeo do dono |

## 5. De onde vieram as ameaças

| Origem | Ameaças |
|---|---|
| Lista mínima da T1.14 | TM-01, TM-02, TM-04, TM-05, TM-07, TM-09, TM-10, TM-12, TM-14, TM-16, TM-20 |
| Achados do projeto base | E1 → TM-18; E2 → TM-15; anti-padrão 5 → TM-02 e TM-03; anti-padrão 10 → TM-17 |
| Hot spots | HS-14 → TM-06 |
| Perguntas do discovery | QD-01 → TM-09; QD-03 → TM-16; QD-08 → TM-10 |
| Restrições do AWS Academy | TM-08 (metadados da instância), TM-13, TM-19 |
