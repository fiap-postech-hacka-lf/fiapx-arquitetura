# ADR-H-04: Cognito e JWT authorizer no lugar do modelo da Fase 4

- **Status:** Aceita
- **Data:** 2026-12-05 (F1, T1.16). Revisões: 2026-12-06 (F3, T3.05 e T3.08); 2026-12-19 (F4, T4.16: aceita com o Resource Server real; F5, T5.11: nota sobre o Processador)
- **Escopo:** `fiapx-infra` (identidade e borda), `fiapx-videos`, `fiapx-notificacao`, `fiapx-frontend`
- **Origem:** decisão #4 do plano, [subdomínios](../discovery/subdominios.md), pergunta QD-03

## Contexto

O PRD exige acesso protegido por usuário e senha. Na Fase 4, a identidade era construída (serviço Identity emitindo JWT RS256 e um Lambda Authorizer na borda): código próprio, sensível e sem valor para o produto. Identidade é um subdomínio genérico. O HTTP API tem um JWT authorizer nativo, e o Cognito faz cadastro, confirmação de e-mail e login prontos. O risco é o Cognito ter alguma restrição no AWS Academy.

## Decisão

- **User pool do Cognito** com autocadastro por e-mail e senha, confirmação por código e política de senha; provisionado no `fiapx-infra` e **persistente** entre janelas.
- O frontend usa o fluxo SRP (Amplify, sem client secret) e envia o **access token** como Bearer.
- **Na borda:** JWT authorizer nativo do HTTP API em `/api/*` (assinatura, `iss`, `exp` e `client_id`, porque o access token não tem `aud`). As rotas protegidas exigem o escopo `aws.cognito.signin.user.admin`, que só o access token tem: o **ID token é recusado já na borda** (403).
- **No serviço:** Spring Security Resource Server valida de novo pelo JWKS do pool (defesa em profundidade e ambiente local sem borda). O `usuarioId` é o `sub`; o Vídeos não tem tabela de usuários nem guarda e-mail.
- A Notificação lê o e-mail pelo `AdminGetUser` (QD-03). O Processador não fala com o Cognito.
- **Plano B:** se o Cognito não funcionar no Academy (PoC T3.05), voltar ao modelo da Fase 4 (Identity com usuário, e-mail e senha + Lambda Authorizer). O contrato usa `bearerAuth` genérico, então a API não muda.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Modelo da Fase 4 (Identity + Lambda Authorizer) | Mais um serviço e uma Lambda para manter, com cadastro, hash de senha, confirmação de e-mail e rotação de chave próprios. Fica como plano B |
| Keycloak no cluster | Mais um pod com banco num cluster pequeno e destruído a cada janela; os usuários se perderiam a cada janela, ou exigiriam um RDS a mais |
| Mandar o ID token como Bearer | O ID token não é feito para autorizar chamadas a uma API (QD-03) |

## Consequências

- **Positivas:** nenhuma linha de código de senha ou token; a borda recusa o token inválido sem chamar o cluster; o pool persistente mantém os usuários entre janelas; menos um serviço que na Fase 4.
- **Negativas e riscos:** dependência do Academy permitir o Cognito e o `AdminGetUser` com a LabRole; o LocalStack Community não tem Cognito, então o ambiente local usa tokens de teste e um adapter local na Notificação; tokens no `localStorage` (TM-22).
- **Aceitos:** o trecho API Gateway → NLB é **HTTP**, e o NLB responde a quem chamar direto, sem passar pela borda (como na ADR-F4-06). A mitigação é a validação do token no próprio serviço, **provada na F4**: o NLB direto, sem token, responde 401 do Vídeos.
- **Validação:** PoC T3.05, smoke da borda e **Resource Server do Vídeos na janela da F4** (abaixo). O plano B (modelo da Fase 4) não foi necessário.

## Resultados (2026-12-06)

| Verificação | Resultado |
|---|---|
| Autocadastro e confirmação por código | código recebido em segundos |
| Access token | `scope=aws.cognito.signin.user.admin`, sem `aud` e sem `email`, validade de 1 h |
| `AdminGetUser` de dentro de um pod (LabRole) | usuário `CONFIRMED` retornado |
| Login e JWKS com a sessão do Lab encerrada | continuam respondendo |
| Borda: sem token ou outra chave · ID token · access token | 401 · 403 · 200 |

## Resultados da janela da F4 (2026-12-19)

| Verificação | Resultado |
|---|---|
| `POST /api/videos` sem token, pela borda | 401 |
| `GET /api/videos` direto no NLB, sem token | **401 do Vídeos** em `problem+json`: o risco aceito da F3 passa a ser mitigado |
| ID token na borda | 403 (escopo ausente), no `smoke-borda.sh` |
| Access token do usuário 01 | 201; o `usuarioId` é o `sub`; o usuário 02 não vê o vídeo do 01 (404 nos 4 casos do DoD) |
| Testes do serviço (`SegurancaIT`) | ID token, `client_id` fora da lista, outro emissor, token expirado, assinatura de outra chave e texto que não é JWT: todos 401 em `problem+json` |

## Nota da F5: o Processador não expõe API

O `fiapx-processador` é um worker: não tem Resource Server do Cognito, nem `IngressRoute`, nem springdoc. O actuator (probes de liveness e readiness) só é alcançável **dentro do cluster** (o smoke do CD usa `port-forward` no `svc`). O Processador não fala com o Cognito, e por isso o `app_config` dele não tem nenhum `COGNITO_*`.
