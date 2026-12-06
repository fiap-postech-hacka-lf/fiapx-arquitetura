# ADR-H-14: Tópicos SNS no `fiapx-infra`, filas com o consumidor e parâmetros no SSM

- **Status:** Aceita
- **Data:** 2026-12-05 (F1, T1.17). Revisões: 2026-12-06 (F3, aceita)
- **Escopo:** `fiapx-infra` (stack `mensageria`) e o `infra/` de cada serviço
- **Origem:** A5 do plano, ADR-F4-03 e ADR-F4-14 (adaptadas), [RFC-H-02](../rfc/RFC-H-02-catalogo-de-eventos.md) (D5)

## Contexto

Cada serviço tem o próprio Terraform (`infra/`) e o próprio state. Os serviços trocam eventos nos **dois sentidos**: o Vídeos publica para o Processador, e o Processador publica para o Vídeos. Alguém precisa ser dono dos tópicos, das filas e das assinaturas, e os repositórios precisam descobrir os ARNs uns dos outros sem cópia manual a cada conta nova do Academy.

## Decisão

- **Os 2 tópicos SNS são o contrato** e ficam no `fiapx-infra` (stack `mensageria`), que sobe **antes** dos serviços (ordem B3 do plano).
- **Cada consumidor** cria, no próprio `infra/`, a fila, a DLQ, a queue policy e a **assinatura com filtro** no tópico que consome. A notificação do bucket para a fila de uploads fica no `fiapx-videos`, dono dos dois.
- **Parâmetros SSM** em `/fiapx/<origem>/<nome>`: quem cria o recurso publica o identificador (ex.: `/fiapx/mensageria/video-eventos-arn`, `/fiapx/mensageria/processamento-eventos-arn`, `/fiapx/cluster/nome`), e quem consome lê com `data "aws_ssm_parameter"` no momento do `plan`. A falta de um parâmetro obrigatório falha o `plan`.
- O bucket de state não é parametrizado: é sempre `fiapx-tfstate-<accountId>`.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Tópico no repositório do produtor (como na Fase 4) | Cria uma **dependência circular**: o `infra/` do Vídeos criaria o `fiapx-video-eventos` e precisaria do `fiapx-processamento-eventos` para assinar a fila de resultados; o do Processador criaria o `fiapx-processamento-eventos` e precisaria do `fiapx-video-eventos` para assinar a fila de processamento. Nenhum dos dois consegue subir primeiro numa conta vazia. A Fase 4 contornou isso com duas exceções de propriedade (F4-a, F5-b), difíceis de explicar |
| `terraform_remote_state` entre repositórios | Acopla ao layout do state de outro repositório |
| GitHub Variables com os ARNs | Precisam ser regravadas a cada conta ou ambiente novo |

## Consequências

- **Positivas:** ordem de subida linear (infra → serviços em qualquer ordem); a regra "o consumidor é dono da assinatura" não tem exceção; trocar de conta não exige editar variável.
- **Negativas e riscos:** adicionar um tipo de evento a um tópico novo exige um PR no `fiapx-infra`; os nomes dos parâmetros são um contrato entre repositórios e ficam documentados no [catálogo de eventos](../contratos/eventos.md#61-tópicos-sns).
- **Validação:** confirmada em 2026-12-06 em duas subidas do zero, na ordem cluster → mensageria → borda, a primeira numa conta nova, sem cópia manual de ARN e sem órfãos na destruição. A borda lê os parâmetros do cluster e da identidade pelo SSM. As filas e assinaturas dos consumidores entram com os serviços (F4–F6).
