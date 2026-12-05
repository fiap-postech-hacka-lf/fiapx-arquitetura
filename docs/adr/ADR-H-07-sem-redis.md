# ADR-H-07: Sem Redis

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.16)
- **Escopo:** `fiapx-videos`
- **Origem:** stack recomendada do PRD ("PostgreSQL + Redis, ou preferência"), [modelo de dados](../discovery/modelo-de-dados.md#23-padrões-de-acesso)

## Contexto

O PRD sugere Redis. O único candidato a cache é a lista "Meus vídeos", consultada pelo frontend a cada 5 s enquanto houver vídeo em andamento. O volume é pequeno (milhares de linhas no pior caso da demonstração), e a lista muda justamente enquanto é consultada.

## Decisão

- **Não usar Redis nem outro cache.** A lista e o detalhe vêm do PostgreSQL pelo índice `(usuario_id, criado_em desc, id desc)` e pela PK.
- O polling é limitado no frontend: só com vídeos em andamento, a cada 5 s.
- Se o teste de pico (F8) mostrar p95 acima de 500 ms por causa do banco, a primeira medida é ajustar o índice ou o pool de conexões, antes de considerar cache.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Redis / ElastiCache para a lista | Mais um recurso pago e lento de subir por janela, com invalidação a cada mudança de status, para uma consulta indexada de milissegundos |
| Cache em memória no Vídeos | Com 2 réplicas, cada uma teria um cache diferente: o usuário veria o status ir e voltar. Invalidar entre réplicas exigiria o Redis de novo |

## Consequências

- **Positivas:** menos um componente; nenhum dado desatualizado na tela; sem custo.
- **Negativas e riscos:** o banco recebe todas as leituras do polling; com muitos usuários simultâneos isso precisaria ser revisto. A justificativa da troca da sugestão do PRD fica registrada aqui para a banca.
- **Validação:** RNF03 (p95 < 500 ms em `GET /api/videos` durante o pico) na F8.
