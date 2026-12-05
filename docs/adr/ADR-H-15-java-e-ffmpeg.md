# ADR-H-15: Processador em Java chamando o binário do ffmpeg

- **Status:** Proposta
- **Data:** 2026-12-05 (F1, T1.17)
- **Escopo:** `fiapx-processador`
- **Origem:** decisão #3 do plano, anti-padrões 7, 10 e 15 do [projeto base](../discovery/projeto-base.md), [contextos](../discovery/contextos.md) (R8)

## Contexto

O protótipo é em Go e chama o ffmpeg sem timeout, devolvendo o stderr ao cliente; o Dockerfile roda `go run` como root numa imagem de build. O resto do sistema é Java 21 + Spring Boot, com template, CI, JaCoCo e SonarCloud prontos para Java. O processamento precisa de timeout, classificação de erros e isolamento de uma ferramenta nativa que lê arquivos não confiáveis (TM-07, TM-08).

## Decisão

- **Java 21** no Processador, com o mesmo template de serviço dos outros.
- O **ffmpeg e o ffprobe como binários**, chamados por `ProcessBuilder` atrás do **`ExtratorFramesPort`** (camada anticorrupção): `ffprobe` em JSON antes de extrair (formato, duração, resolução), depois `ffmpeg -vf fps=1,scale=…` com o teto de 1080p, sempre com `-protocol_whitelist file`.
- **Timeout** do job (10 min) com `waitFor` e `destroyForcibly`; o código de saída e o stderr viram **códigos de erro do domínio**, e o stderr vai só para o log.
- **Imagem multi-stage**: JRE 21 slim + ffmpeg do pacote da distribuição, usuário não root, `readOnlyRootFilesystem`, healthcheck; o ffmpeg existe só nesta imagem.

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Manter o Go do projeto base | Uma segunda linguagem para 1 pessoa: o template, a mensageria, o outbox, os testes e o pipeline teriam de ser refeitos em Go. O que vale aproveitar do protótipo é a regra (fps 1, PNG, zip), não o código |
| JavaCV / bytedeco (FFmpeg por JNI) | Bibliotecas nativas de centenas de MB na imagem; um crash no código nativo derruba a JVM inteira; timeout e isolamento ficam mais difíceis do que matar um processo; menos transparente que o comando do ffmpeg |
| AWS Lambda com uma layer do ffmpeg | Tiraria o core do EKS e do KEDA (ADR-H-05), com limites de 15 min e de disco, e outro modelo de deploy e de teste |

## Consequências

- **Positivas:** uma linguagem só; o comando do ffmpeg é o mesmo que se testa no terminal; um vídeo que trava ou derruba o ffmpeg não derruba a JVM; erros traduzidos para o domínio.
- **Negativas e riscos:** depender da versão do ffmpeg da distribuição (atualizar a imagem base); custo de criar processos (irrelevante perto da duração do job); parsing da saída do ffprobe.
- **Validação:** PoC do ffmpeg no EKS (T3.10); testes de integração com ffmpeg real e as fixtures (F5); tamanho da imagem medido (T5.01).
