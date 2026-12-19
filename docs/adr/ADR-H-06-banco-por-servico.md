# ADR-H-06: Banco por serviço (PostgreSQL, DynamoDB e Processador sem banco)

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16). Revisões: 2026-12-19 (F4, T4.16: revisada com o RDS real; continua Proposta até a F6)
- **Escopo:** `fiapx-videos`, `fiapx-notificacao`, `fiapx-processador`
- **Origem:** A2 do plano, [modelo de dados](../discovery/modelo-de-dados.md), [contextos](../discovery/contextos.md), ADR-F4-05

## Contexto

Cada contexto tem dados próprios, e nenhum serviço pode ler o banco de outro (ADR-H-01). O PRD sugere PostgreSQL + Redis, "ou preferência". Cada RDS custa dinheiro e cerca de 10 min de subida por janela. Os padrões de acesso são muito diferentes: o Vídeos precisa de transação e consultas por dono; a Notificação só de "já enviei esta mensagem?"; o Processador não guarda nada entre mensagens.

## Decisão

- **Vídeos: RDS PostgreSQL** (`db.t3.micro`, banco `videos`): vídeo, histórico, outbox e mensagens processadas na mesma transação; Flyway (`V1__mensageria.sql` do template, `V2__videos.sql`).
- **Notificação: DynamoDB** (`fiapx-notificacoes`, on-demand, TTL de 30 dias): registro de idempotência por `messageId`. Acesso só por chave.
- **Processador: sem banco.** O estado de negócio é do Vídeos; o que o job precisa vem na mensagem; os arquivos ficam no S3; o número de entregas vem do SQS.
- **S3** para os arquivos, com um único contexto escrevendo em cada prefixo.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| 1 RDS compartilhado, um schema por serviço | Economiza um RDS que não existe (só o Vídeos usa RDS). E abre a porta para um serviço ler o schema do outro |
| RDS também para a Notificação | Mais ~10 min por janela e custo por hora para uma tabela de chave-valor com TTL, que o DynamoDB faz nativamente |
| Processador com banco (estado do job) | Duplicaria o estado do Vídeos e criaria duas fontes da verdade. A reentrega e a chave determinística do zip já cobrem o que o banco cobriria |
| DynamoDB também no Vídeos | A lista paginada por dono, a contagem de vídeos em andamento e o `UPDATE` em lote da reconciliação são naturais em SQL; o outbox já existe em SQL no template |

## Consequências

- **Positivas:** um só RDS no ambiente (custo e tempo de subida); cada serviço com o armazenamento que cabe no seu acesso; o Processador fica stateless e escala livre.
- **Negativas e riscos:** dois modelos de persistência para manter (SQL e DynamoDB); a Notificação depende do LocalStack DynamoDB nos testes.
- **Validação:** **F4, feita:** na janela de 2026-12-19 o Flyway aplicou V1 e V2 num RDS PostgreSQL 17.9 `db.t3.micro` (banco `videos`, aceito pelo RDS: QF4-03; sem acesso público, criptografado), com 2 réplicas e o lock otimista. **Pendente:** tabela e teste de duplicidade na F6; "script de criação do banco" do PRD em `docs/scripts-recursos.md` (F10).
