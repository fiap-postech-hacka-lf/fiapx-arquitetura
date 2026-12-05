# ADR-H-01: Decomposição em 3 serviços e 6 repositórios

- **Status:** Aceita
- **Data:** 2026-12-05 (F1, T1.06)
- **Escopo:** transversal
- **Origem:** A2 do plano (hipótese), [subdomínios](../discovery/subdominios.md), [contextos](../discovery/contextos.md), pergunta QD-02

## Contexto

O protótipo é um binário só, que recebe o vídeo, processa dentro da requisição e serve página, API e arquivos ([projeto base](../discovery/projeto-base.md), anti-padrão 20). O PRD pede microsserviços, mensageria, processamento concorrente e nenhuma perda em picos. O discovery achou 3 contextos construídos (Vídeos, Processamento e Notificação) e 2 comprados (Cognito e S3). A equipe é **1 pessoa + Claude Code**, então cada serviço a mais custa um repositório, um pipeline, um pod e um Terraform. A dúvida era se a Notificação merece um serviço próprio (QD-02) e se a API deve ser dividida.

## Decisão

- **3 serviços**, um por contexto construído:
  - `fiapx-videos`: ciclo de vida do vídeo, API REST, fonte da verdade do status (RDS PostgreSQL);
  - `fiapx-processador`: core, worker que consome a fila, chama o ffmpeg e grava no S3 (**sem banco**);
  - `fiapx-notificacao`: consome `VideoFalhou` e envia o e-mail (DynamoDB para idempotência).
- **Comprados, não construídos:** identidade (Cognito) e armazenamento (S3).
- **Comunicação entre serviços só por mensagens** (SNS + SQS) e pelo S3. Não há chamada HTTP síncrona entre serviços.
- **O Processador não fala com o Cognito:** o `usuarioId` chega na mensagem só para montar a chave do S3.
- **6 repositórios** na org `fiap-postech-hacka-lf`: `fiapx-arquitetura`, `fiapx-infra`, `fiapx-videos`, `fiapx-processador`, `fiapx-notificacao` e `fiapx-frontend`.

**Matriz de decisão** (nota de 0 a 2 × peso; máximo 28):

| Critério (peso) | A: 3 serviços | B: 2 serviços (Notificação dentro do Vídeos) | C: 4 serviços (Upload separado de Consulta) |
|---|---|---|---|
| Escala independente (3) | 2: o Processador escala pela fila (KEDA); a Notificação tem volume baixo | 2: o Processador, que é quem precisa escalar, continua separado | 2: escalam separados, mas os dois são HTTP leves e não ganham nada com isso |
| Isolamento de falha (3) | 2: Gmail fora do ar, senha errada ou limite diário não tocam a API; o segredo SMTP fica num pod sem tráfego da internet | 1: a fila isola a lentidão, mas um bug no envio (conexões, OOM) derruba a API, e o segredo fica no pod exposto | 2: igual à A; Upload e Consulta caem juntos porque dependem do mesmo RDS |
| Propriedade de dados (2) | 2: cada serviço com o próprio armazenamento | 2: a tabela de notificações no RDS do Vídeos, com dono claro | 0: dois serviços escrevendo na tabela `videos` (banco compartilhado ou CQRS com projeção) |
| Ritmo de mudança (1) | 2: texto e canal do aviso mudam sem deploy da API | 1: todo ajuste de e-mail exige deploy da API | 0: mesmo agregado, deploys sempre coordenados |
| Custo para 1 pessoa (3) | 1: um repositório, um pipeline, um pod (250m/384Mi) e um Terraform a mais; o template da F2 reduz | 2: um de cada a menos | 0: quatro serviços e um banco compartilhado |
| Aderência ao PRD (2) | 2: microsserviços e fan-out (`fiapx-video-eventos` com 2 consumidores) | 1: mensageria sem fan-out e só 2 microsserviços | 2: microsserviços e mensageria |
| **Total** | **25** | **22** | **16** |

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| B: 2 serviços (Notificação dentro do Vídeos) | 22 pontos. Economiza um pipeline, mas junta o segredo SMTP e as falhas do Gmail à API e perde o fan-out. Fica como **saída** (corte 9 do plano) se faltar tempo antes da F6 |
| C: 4 serviços (Upload e Consulta separados) | 16 pontos. Divide um agregado só: força banco compartilhado ou CQRS sem ganho de escala |
| Monólito modular (1 serviço com módulos) | Não atende "microsserviços" do PRD e põe o ffmpeg (CPU, disco, vídeos malformados) no mesmo processo da API, o que repete o anti-padrão 1 do projeto base |

## Consequências

- **Positivas:** o core (Processador) escala e falha sozinho; cada serviço tem dados próprios; a Notificação demonstra o fan-out por SNS e isola a credencial do Gmail.
- **Negativas e riscos:** um repositório, um pipeline e um pod a mais (a Notificação), num cluster de 3× t3.medium. Mitigação: o template da F2 e o envio atrás do `EnvioEmailPort`, que deixa barato juntar a Notificação ao Vídeos se o corte 9 for aplicado.
- **Validação:** os 3 serviços no ar com CI/CD verde (F4, F5 e F6); na F8, com a Notificação parada, a API e o processamento continuam funcionando, e os e-mails saem quando ela volta (teste de caos).
