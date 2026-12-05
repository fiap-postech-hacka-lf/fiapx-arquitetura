# ADR-H-10: Frontend React servido por nginx no EKS, na mesma origem da API

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.17)
- **Escopo:** `fiapx-frontend`, `fiapx-infra` (borda)
- **Origem:** decisão #9 do plano, anti-padrões 13 e 14 e achado E2 do [projeto base](../discovery/projeto-base.md)

## Contexto

O protótipo embute HTML, CSS e JavaScript numa string do Go, com CORS `*` e mensagens jogadas no `innerHTML` (XSS pelo nome do arquivo). O usuário precisa de cadastro e login (Cognito), envio de vários vídeos com progresso, lista com status atualizando e download. O Lenilson é de backend: a stack precisa de componentes prontos e de um padrão único de tela.

## Decisão

- **React + Vite + TypeScript + Mantine** (core, form, dropzone, notifications), React Router e **TanStack Query** (leitura com polling de 5 s só com vídeo em andamento). Autenticação pelo Amplify (`<Authenticator>`, fluxo SRP).
- Build estático servido por **`nginx-unprivileged`** num pod do EKS, com fallback da SPA e os cabeçalhos de segurança (CSP, `frame-ancestors 'none'`, `nosniff`, `Referrer-Policy`) do [threat model](../discovery/threat-model.md).
- Exposto numa rota **pública** (`/*`) do **mesmo API Gateway** que serve `/api/*`: HTTPS e **mesma origem**, então a API não precisa de CORS. Só o bucket tem CORS, restrito a essa origem.
- Tipos da API gerados do OpenAPI; testes com Vitest, Testing Library e MSW alimentado pelos exemplos do contrato.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| S3 static website | O endpoint de website do S3 é só HTTP; HTTPS exigiria CloudFront (mais um recurso lento de criar e destruir por janela). E seria outra origem, com CORS na API |
| Thymeleaf no Vídeos | Põe a interface dentro do serviço de API (de novo o anti-padrão 14); upload com progresso e polling ficam mais trabalhosos; o PRD e a decisão #9 pedem um frontend separado com pipeline próprio |
| Amplify Hosting | Fora do controle do Terraform do projeto e de disponibilidade incerta no Academy |

## Consequências

- **Positivas:** HTTPS e mesma origem sem custo extra; o frontend tem pipeline, imagem e deploy próprios; React escapa o nome do arquivo por padrão (TM-15).
- **Negativas e riscos:** stack nova para o Lenilson (trilha de onboarding na F7); mais um pod no cluster (50m/64Mi); o frontend só existe com o EKS ligado.
- **Validação:** fluxo completo no navegador pela URL do API Gateway (T7.10); imagem com menos de 50 MB; cobertura ≥ 80%.
