# ADR-H-11: Notificação por SMTP do Gmail atrás de uma porta

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.17)
- **Escopo:** `fiapx-notificacao`
- **Origem:** decisão #7 do plano, RF06, [subdomínios](../discovery/subdominios.md), hot spot HS-15, pergunta QD-03

## Contexto

O PRD pede que o usuário seja notificado em caso de erro. Na Fase 4, a notificação era só um log (ADR-F4-12), o que não atende. O destinatário é qualquer pessoa que se cadastrou, com e-mail não verificado no provedor de envio. O AWS Academy limita os serviços de e-mail da AWS.

## Decisão

- E-mail pelo **SMTP do Gmail** (porta 587, STARTTLS) com **senha de app**, guardada no Secrets Manager (persistente) e entregue ao pod como Secret do K8s.
- O envio fica atrás do **`EnvioEmailPort`**: adapter SMTP (Spring Mail) na AWS, **Mailpit** no ambiente local, GreenMail nos testes. O e-mail do dono vem do **`DiretorioUsuariosPort`** (`AdminGetUser` no Cognito; adapter local para o Mailpit), conforme a QD-03.
- Texto montado pela Notificação a partir do `codigoErro` e do `reprocessavel`, com o nome do arquivo escapado.
- Falha de envio: a mensagem não é apagada; depois de 3 recebimentos vai para a DLQ, com o registro `FALHOU` (`NotificacaoNaoEnviada`) e o alarme de DLQ.
- Envio uma única vez por `messageId` (ADR-H-08).

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Amazon SES | Uma conta nova fica em **sandbox**: só envia para endereços verificados um a um, e a saída do sandbox depende de pedido à AWS, fora do alcance do Academy. Fica como plano B se a porta 587 estiver bloqueada (para endereços de teste verificados) |
| SNS com assinatura de e-mail | Cada usuário teria de confirmar uma assinatura antes de receber; o texto é fixo do SNS; o endereço passaria a ficar no SNS |
| Adapter de log (como a Fase 4) | Não notifica ninguém: não atende o PRD |

## Consequências

- **Positivas:** e-mail real para qualquer usuário, sem verificação prévia; troca de provedor sem mexer no domínio; o segredo fica isolado num pod sem tráfego da internet (ADR-H-01).
- **Negativas e riscos:** limite de cerca de 500 e-mails por dia do Gmail (HS-15); risco de o Gmail bloquear o envio automatizado ou de a porta 587 estar fechada no Academy; senha de app vinculada a uma conta pessoal (TM-12).
- **Validação:** PoC do SMTP a partir de um pod (T3.11); e-mail real recebido e teste de duplicidade na F6.
