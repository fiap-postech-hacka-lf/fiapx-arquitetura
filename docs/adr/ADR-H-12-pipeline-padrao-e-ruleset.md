# ADR-H-12: Pipeline padrão com reusable workflows e ruleset

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.17)
- **Escopo:** os 6 repositórios; workflows no `fiapx-infra`
- **Origem:** decisão #14 do plano, ADR-F4-11 (adaptada), anti-padrões 16 e 19 do [projeto base](../discovery/projeto-base.md), RNF09

## Contexto

O protótipo não tem teste nem CI/CD. O PRD pede qualidade e CI/CD. São 5 repositórios de código mantidos por 1 pessoa: copiar o pipeline em cada um multiplica a manutenção. Sem revisor humano, a garantia de qualidade precisa vir dos checks.

## Decisão

- **Reusable workflows** no `fiapx-infra`, com a tag móvel **`@v1`**: `servico-ci` (build, testes, JaCoCo, SonarCloud), `servico-cd` (imagem no ECR, `terraform apply` do `infra/` do serviço, deploy no EKS), `frontend-ci` (lint, Vitest com cobertura, build, SonarCloud) e `terraform-ci`. Cada repositório tem um `ci.yml` e um `cd.yml` curtos que só chamam esses workflows.
- **Quality Gate do SonarCloud bloqueante** e cobertura ≥ 80% ([estratégia de testes](../discovery/estrategia-de-testes.md#6-metas-de-qualidade)).
- **Ruleset `main`** nos 6 repositórios: PR obrigatório com **0 aprovações**, checks obrigatórios (CI e SonarCloud), merge por squash, sem bypass. O merge é feito pelo Lenilson.
- O CD verifica se o ambiente está ligado (parâmetro do cluster no SSM, ADR-H-14) e termina verde com aviso quando o EKS está desligado.
- Mudança compatível nos workflows: validada num repositório e só então a tag `v1` é movida; incompatível vira `v2`.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Monorepo com path filters | Um único repositório tiraria a independência de deploy que os microsserviços pedem (decisão #11 e ADR-H-01). Os checks obrigatórios do ruleset não combinam com workflows pulados por path filter (o PR fica esperando um check que nunca roda), e cada serviço precisaria de um projeto SonarCloud com escopo por pasta |
| Workflows copiados em cada repositório | 5 cópias para manter; uma correção vira 5 PRs |
| 1 aprovação com uma segunda conta | Aprovação de fachada; a garantia real vem dos checks |

## Consequências

- **Positivas:** uma correção de pipeline vale para todos; o PR com teste vermelho ou QG reprovado não entra; padrão já provado na Fase 4.
- **Negativas e riscos:** todos os repositórios dependem da tag `v1` (um erro nela quebra todos); a primeira análise de cada projeto no SonarCloud sai com gate `NONE` e precisa de rerun (lição da Fase 4).
- **Validação:** PR com check falhando bloqueado nos 6 repositórios (DoD da F2); CI e CD verdes em cada serviço (F4–F7).
