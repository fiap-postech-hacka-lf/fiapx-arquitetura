# ADR-H-16: Retenção de 7 dias pelo lifecycle do S3

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.17)
- **Escopo:** `fiapx-videos` (bucket e API)
- **Origem:** decisão #8 do plano, anti-padrão 18 do [projeto base](../discovery/projeto-base.md), hot spot HS-12, RP06

## Contexto

O protótipo acumula zips em `outputs/` para sempre, e cada falha deixa o vídeo original em `uploads/`. Os arquivos ocupam espaço, custam e são conteúdo privado do usuário. A decisão #8 fixou 7 dias para o original e o pacote de frames, sem exclusão pelo usuário. O lifecycle do S3 não apaga no instante exato: pode levar até cerca de 1 dia a mais.

## Decisão

- **Regra de lifecycle** no bucket: expirar os objetos com **7 dias** nos prefixos `videos/` e `zips/`; abortar upload em partes incompleto depois de 1 dia.
- **A API decide pela data, sem consultar o S3:** `expiraEm` = `concluido_em` + 7 dias para o pacote, `criado_em` + 7 dias para o original. Depois disso, o download responde **410** `ARQUIVO_EXPIRADO`, e o reprocessamento é recusado quando faltam menos de 3 h (HS-11).
- **O status não muda:** um vídeo `CONCLUIDO` continua `CONCLUIDO` depois da retenção. O registro do vídeo e o histórico ficam no banco (não há exclusão de vídeo).
- Prazo configurável (`fiapx.videos.retencao`) e igual no Terraform e no serviço.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Job de limpeza próprio (agendado no Vídeos) | Código, agendamento e permissão de exclusão a mais para fazer o que o S3 faz de graça; mais uma coisa que pode falhar em silêncio |
| Sem retenção | Custo crescente e conteúdo privado guardado para sempre, que é o anti-padrão 18 |
| Status `ARQUIVO_EXPIRADO` mudado por job quando os 7 dias passam | Um sétimo status e uma transição por relógio só para refletir uma data que a API já calcula |

## Consequências

- **Positivas:** limpeza automática e sem custo; a resposta 410 é determinística e testável com um relógio fixo, sem depender do momento em que o S3 apaga.
- **Negativas e riscos:** o objeto pode existir por até ~1 dia depois do `expiraEm` (invisível ao usuário, porque a API já responde 410); a retenção vale para todos os vídeos, sem exceção por usuário.
- **Validação:** regra de lifecycle conferida no `terraform plan` e no console (F4); cenário BDD do download depois da retenção (CA05.3, F4).
