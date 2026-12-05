# ADR-H-04: Cognito e JWT authorizer no lugar do modelo da Fase 4

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16)
- **Escopo:** `fiapx-infra` (identidade e borda), `fiapx-videos`, `fiapx-notificacao`, `fiapx-frontend`
- **Origem:** decisão #4 do plano, [subdomínios](../discovery/subdominios.md), pergunta QD-03

## Contexto

O PRD exige acesso protegido por usuário e senha. Na Fase 4, a identidade era construída (serviço Identity emitindo JWT RS256 e um Lambda Authorizer na borda): código próprio, sensível e sem valor para o produto. Identidade é um subdomínio genérico. O HTTP API tem um JWT authorizer nativo, e o Cognito faz cadastro, confirmação de e-mail e login prontos. O risco é o Cognito ter alguma restrição no AWS Academy.

## Decisão

- **User pool do Cognito** com autocadastro por e-mail e senha, confirmação por código e política de senha; provisionado no `fiapx-infra` e **persistente** entre janelas.
- O frontend usa o fluxo SRP (Amplify, sem client secret) e envia o **access token** como Bearer.
- **Na borda:** JWT authorizer nativo do HTTP API em `/api/*` (assinatura, `iss`, `exp` e `client_id`, porque o access token não tem `aud`).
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
- **Validação:** PoC T3.05 (cadastro, confirmação, login e `AdminGetUser`); smoke da borda na janela 1 (T3.08); testes do Resource Server (F4).
