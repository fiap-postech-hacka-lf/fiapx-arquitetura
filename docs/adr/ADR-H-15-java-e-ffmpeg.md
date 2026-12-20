# ADR-H-15: Processador em Java chamando o binário do ffmpeg

- **Status:** Aceita
- **Data:** 2026-12-05 (F1, T1.17). Revisões: 2026-12-19 (F5, T5.01 e T5.11: aceita; imagem Alpine)
- **Escopo:** `fiapx-processador`
- **Origem:** decisão #3 do plano, anti-padrões 7, 10 e 15 do [projeto base](../discovery/projeto-base.md), [contextos](../discovery/contextos.md) (R8)

## Contexto

O protótipo é em Go e chama o ffmpeg sem timeout, devolvendo o stderr ao cliente; o Dockerfile roda `go run` como root numa imagem de build. O resto do sistema é Java 21 + Spring Boot, com template, CI, JaCoCo e SonarCloud prontos para Java. O processamento precisa de timeout, classificação de erros e isolamento de uma ferramenta nativa que lê arquivos não confiáveis (TM-07, TM-08).

## Decisão

- **Java 21** no Processador, com o mesmo template de serviço dos outros.
- O **ffmpeg e o ffprobe como binários**, chamados por `ProcessBuilder` atrás do **`ExtratorFramesPort`** (camada anticorrupção): `ffprobe` em JSON antes de extrair (formato, duração, resolução), depois `ffmpeg -vf fps=1,scale=…` com o teto de 1080p, sempre com `-protocol_whitelist file`.
- **Timeout** do job (10 min) com `waitFor` e `destroyForcibly`; o código de saída e o stderr viram **códigos de erro do domínio**, e o stderr vai só para o log.
- **Imagem multi-stage**: `eclipse-temurin:21-jre-alpine` + `apk add ffmpeg` (**ffmpeg 8.1.4**), usuário não root (10001), `readOnlyRootFilesystem`, healthcheck; o ffmpeg existe só nesta imagem. Mesma base do template, com **565 MB** medidos (a base Noble da PoC da F3 tinha 981 MiB, com o ffmpeg 6.1.1).
- **Ambiente limpo:** `ProcessBuilder` só com `PATH`, `-nostdin` no ffmpeg, stdout e stderr redirecionados para arquivos do diretório do job (nunca bloqueiam) e stdin fechado. O ffprobe não leva `-nostdin` (no 4.4 ele engole a opção seguinte).
- **Timeouts:** 30 s no ffprobe e 10 min no ffmpeg, com `destroyForcibly` nos descendentes. O stderr vai para o log truncado em 4 KB, nunca para o evento.
- **Classificação da saída:** ffprobe sem `format_name` aceito → `FORMATO_NAO_SUPORTADO`; duração acima de 5 min + 1 s → `DURACAO_EXCEDIDA` (sem duração no ffprobe, extrai com `-t 301` e mais de 300 frames dá o mesmo código); sem faixa de vídeo, ffprobe ou ffmpeg com saída ≠ 0 → `VIDEO_INVALIDO`; ffmpeg com saída 0 e nenhum PNG → `SEM_FRAMES`. São transitórios só o `No space left on device` no stderr e a morte por sinal (137 e 143).

## Alternativas consideradas

| Alternativa | Por que não |
|---|---|
| Manter o Go do projeto base | Uma segunda linguagem para 1 pessoa: o template, a mensageria, o outbox, os testes e o pipeline teriam de ser refeitos em Go. O que vale aproveitar do protótipo é a regra (fps 1, PNG, zip), não o código |
| JavaCV / bytedeco (FFmpeg por JNI) | Bibliotecas nativas de centenas de MB na imagem; um crash no código nativo derruba a JVM inteira; timeout e isolamento ficam mais difíceis do que matar um processo; menos transparente que o comando do ffmpeg |
| AWS Lambda com uma layer do ffmpeg | Tiraria o core do EKS e do KEDA (ADR-H-05), com limites de 15 min e de disco, e outro modelo de deploy e de teste |

## Consequências

- **Positivas:** uma linguagem só; o comando do ffmpeg é o mesmo que se testa no terminal; um vídeo que trava ou derruba o ffmpeg não derruba a JVM; erros traduzidos para o domínio.
- **Negativas e riscos:** depender da versão do ffmpeg da distribuição (atualizar a imagem base; hoje 4.4 local, 6.1 no CI e 8.1 na imagem, com as mesmas contagens de frames nas fixtures); custo de criar processos (irrelevante perto da duração do job); parsing da saída do ffprobe; a imagem tem o shell do busybox (**risco aceito** do TM-07, compensado por não root, `readOnlyRootFilesystem`, `drop ALL` e seccomp).
- **Validação:** PoC do ffmpeg no EKS (T3.10). **F5:** testes de integração com o ffmpeg real e as 6 fixtures, nas 3 versões (4.4, 6.1 e 8.1); TM-07 (timeout) e TM-08 (playlist sem nenhuma conexão de rede) verdes no CI; na janela, 1 min em 720p levou 7,6 s de ponta a ponta e o pior caso (5 min em 1080p) 80,4 s, contra a meta de 300 s.
