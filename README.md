# FIAP X: arquitetura do sistema de processamento de vídeos

> **Discovery concluído (F1).** As ADRs H-01 e H-14 estão Aceitas; as demais são validadas nas fases seguintes. Este repositório é o ponto de entrada da entrega do Hackathon SOAT Fase 5. Ele guarda a documentação de arquitetura. O código fica nos repositórios listados no fim desta página.

## O que é o FIAP X

A FIAP X apresentou aos investidores um protótipo que recebe um vídeo, extrai 1 frame por segundo com o ffmpeg e devolve as imagens num `.zip`. Os investidores querem uma versão em que o usuário envie vídeos e baixe esses zips.

Esta versão reconstrói o protótipo com boas práticas de arquitetura:

- **Usuários autenticados**, cada um vendo só os próprios vídeos.
- **Vários vídeos processados ao mesmo tempo**, sem perder pedidos em picos.
- **Processamento assíncrono por fila**: a API responde na hora e o trabalho pesado roda num worker que escala pela fila.
- **E-mail ao usuário** quando o processamento falha.
- **Qualidade e entrega contínua**: testes, cobertura, análise estática e deploy automatizado.

## Como ler esta documentação

Sugestão de ordem: do problema para a solução.

| # | Documento | O que responde |
|---|---|---|
| 1 | [Projeto base](docs/discovery/projeto-base.md) | O que o protótipo faz e o que precisa mudar |
| 2 | [Event storming](docs/discovery/event-storming.md) | Quais fatos acontecem no domínio, quem os provoca e como o sistema reage |
| 3 | [Linguagem ubíqua](docs/discovery/linguagem-ubiqua.md) | O significado de cada termo, usado igual em documentos e código |
| 4 | [Subdomínios](docs/discovery/subdominios.md) | O que é core e o que é comprado pronto |
| 5 | [Contextos e context map](docs/discovery/contextos.md) | Onde ficam as fronteiras e como os contextos se relacionam |
| 6 | [Requisitos](docs/discovery/requisitos.md) | RF e RNF com critérios de aceite e metas, e a matriz PRD → requisito |
| 7 | [C4: níveis 1 e 2](docs/diagramas/c4.md) | Visão do sistema e dos contêineres |
| 8 | [ADRs](docs/adr/README.md) | Cada decisão de arquitetura, com alternativas e consequências |

Para aprofundar:

- **Comportamento:** [estados do vídeo](docs/discovery/estados-do-video.md) e [diagramas de sequência](docs/diagramas/sequencias.md).
- **Contratos:** [OpenAPI do Vídeos](docs/contratos/videos.openapi.yaml), [catálogo de eventos](docs/contratos/eventos.md) e [RFC-H-02](docs/rfc/RFC-H-02-catalogo-de-eventos.md).
- **Capacidade e custo:** [RFC-H-01](docs/rfc/RFC-H-01-capacidade-e-custo.md).
- **Dados:** [modelo de dados e propriedade](docs/discovery/modelo-de-dados.md).
- **Riscos e qualidade:** [threat model](docs/discovery/threat-model.md) e [estratégia de testes](docs/discovery/estrategia-de-testes.md).

## Estrutura

```text
docs/
  discovery/   # entendimento do problema: projeto base, event storming, glossário, requisitos, estados, dados, ameaças, testes
  diagramas/   # C4 e sequências (Mermaid)
  contratos/   # OpenAPI, catálogo de eventos, JSON Schemas e exemplos
  adr/         # decisões de arquitetura (ADR-H-NN)
  rfc/         # propostas maiores (RFC-H-NN)
scripts/
  validar-contratos.sh   # lint do OpenAPI e validação dos exemplos de mensagem
```

## Validar os contratos

```bash
scripts/validar-contratos.sh
```

Roda o lint do OpenAPI (Redocly, regras em [`redocly.yaml`](redocly.yaml)) e valida os exemplos de mensagem contra os JSON Schemas, inclusive os exemplos que precisam ser recusados. Precisa de Node 20+.

## Convenções

- Documentação em pt-BR. Identificadores de domínio em português sem acento (`VideoProntoParaProcessar`, `NA_FILA`); JSON em camelCase.
- Diagramas em Mermaid dentro dos `.md`. Linha cheia: chamada síncrona. Linha tracejada: mensagem assíncrona ou telemetria.
- ADRs no formato descrito em [docs/adr/README.md](docs/adr/README.md).

## Repositórios

Organização [`fiap-postech-hacka-lf`](https://github.com/fiap-postech-hacka-lf).

| Repositório | Conteúdo | Link |
|---|---|---|
| `fiapx-arquitetura` | Esta documentação | [fiapx-arquitetura](https://github.com/fiap-postech-hacka-lf/fiapx-arquitetura) |
| `fiapx-infra` | Terraform do cluster, mensageria, Cognito, API Gateway; workflows reutilizáveis; ambiente local | [fiapx-infra](https://github.com/fiap-postech-hacka-lf/fiapx-infra) |
| `fiapx-videos` | Serviço Vídeos (API, estado do vídeo, upload e download) | [fiapx-videos](https://github.com/fiap-postech-hacka-lf/fiapx-videos) |
| `fiapx-processador` | Worker que extrai os frames com o ffmpeg e gera o zip | [fiapx-processador](https://github.com/fiap-postech-hacka-lf/fiapx-processador) |
| `fiapx-notificacao` | Serviço que envia o e-mail de falha | [fiapx-notificacao](https://github.com/fiap-postech-hacka-lf/fiapx-notificacao) |
| `fiapx-frontend` | Aplicação web (React) | [fiapx-frontend](https://github.com/fiap-postech-hacka-lf/fiapx-frontend) |

> A lista de serviços e repositórios foi decidida na [ADR-H-01](docs/adr/ADR-H-01-servicos-e-repositorios.md).

## Licença

[MIT](LICENSE).
