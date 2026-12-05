# Subdomínios e comprar × construir

> **Pergunta que este documento responde:** em que parte do problema a FIAP X precisa escrever código próprio, e em que parte basta usar um serviço pronto?
> **Base:** o [event storming](event-storming.md), a [linguagem ubíqua](linguagem-ubiqua.md) e a A2 do plano.
> **Tipos (DDD):** *core* é o diferencial do negócio; *supporting* é necessário e específico do negócio, mas não diferencia; *generic* é um problema resolvido igual em qualquer empresa.

## 1. Subdomínios

| Subdomínio | Tipo | Diferencial para a FIAP X? | Comprar ou construir | Solução | Justificativa |
|---|---|---|---|---|---|
| **Processamento de vídeo** (analisar o arquivo original, extrair os frames e gerar o pacote de frames) | **Core** | **Sim** | **Construir** | Serviço `fiapx-processador` (Java chamando o binário do ffmpeg, atrás do `ExtratorFramesPort`) | É o que os investidores viram e o que vai evoluir. As regras (fps, formato de saída, limites, erros permanentes) são da FIAP X; o ffmpeg é só a ferramenta |
| **Gestão de vídeos** (pedido de upload, status, histórico, download, reprocessamento e reconciliação) | Supporting | Não | **Construir** | Serviço `fiapx-videos` (Spring Boot + PostgreSQL) | A máquina de estados do vídeo é específica deste produto e nenhum serviço pronto a oferece. Mas é CRUD com estados: necessária, sem ser o diferencial |
| **Identidade e acesso** (cadastro, confirmação de e-mail, login e emissão de tokens) | Generic | Não | **Comprar** | Amazon Cognito (user pool) + JWT authorizer do API Gateway | Problema resolvido e sensível. Construir (como o Identity da Fase 4) traria código e risco de segurança sem valor para o produto (ADR-H-04) |
| **Armazenamento de arquivos** (arquivo original e pacote de frames) | Generic | Não | **Comprar** | Amazon S3 (bucket privado, URLs pré-assinadas, lifecycle de 7 dias) | Durável, barato e aceita upload direto do navegador, o que tira os 500 MB de dentro da API (ADR-H-03, ADR-H-16) |
| **Notificação** (avisar o dono quando o vídeo falha) | Generic | Não | **Construir uma camada fina sobre um serviço comprado** | Serviço `fiapx-notificacao` com o envio pelo SMTP do Gmail atrás do `EnvioEmailPort` | O envio de e-mail é comprado (Gmail). O que se constrói é pouco e específico: consumir `VideoFalhou`, buscar o e-mail do dono, montar o texto e não enviar duas vezes (ADR-H-11) |
| **Observabilidade** (logs, métricas, traces, alertas) | Generic | Não | **Comprar** | Datadog + OpenTelemetry (plano B: Prometheus + Grafana) | Nenhum valor em construir. O que se escreve são só os dashboards e monitores como código (ADR-H-13) |

**Não são subdomínios** (são infraestrutura, sem linguagem de negócio própria): a mensageria (SNS + SQS, ADR-H-02), o cluster (EKS + KEDA) e o CI/CD. O frontend também não é um subdomínio: é um cliente da Gestão de vídeos e da Identidade.

## 2. Por que o core é o processamento

O protótipo apresentado aos investidores é, na prática, só o processamento: recebe um vídeo e devolve os frames num zip. É isso que a FIAP X vende, e é ali que o produto vai mudar: taxa de extração configurável, outros formatos de saída (JPG, WebP), thumbnails, extração por trecho, vídeos maiores. Também é ali que estão os riscos técnicos: uso intenso de CPU e disco, vídeos malformados e o tempo de processamento.

A gestão de vídeos é indispensável (sem ela não há usuário, status nem download), mas é o tipo de sistema que existe em qualquer produto com pedidos assíncronos. Por isso ela recebe um desenho correto e simples, e o esforço de qualidade e de escala se concentra no processamento.

**Consequência para o desenho:** o core fica num serviço próprio, que escala pela fila, isola as falhas do ffmpeg e pode mudar sem tocar na API. Os subdomínios genéricos são comprados sempre que existe um serviço gerenciado que o AWS Academy permite usar.

## 3. Decisões de comprar × construir

| Item | Decisão | Alternativa descartada | Por quê |
|---|---|---|---|
| Identidade | Comprar: **Cognito** | Construir (Identity + Lambda Authorizer da Fase 4); Keycloak no cluster | Menos código e menos risco; o JWT authorizer é nativo do HTTP API. O plano B (modelo da Fase 4) fica na ADR-H-04, caso o Cognito não funcione no Academy |
| Armazenamento | Comprar: **S3** | Volume persistente no cluster (EBS/EFS); banco de dados | O S3 é a única opção que aceita upload direto do navegador e expira objetos sozinho |
| Envio de e-mail | Comprar: **SMTP do Gmail** | SES; SNS com assinatura de e-mail; servidor SMTP próprio | O SES de uma conta nova fica em sandbox (só envia para endereços verificados); o SNS por e-mail exige que cada usuário confirme a assinatura. O Gmail com senha de app funciona sem isso (ADR-H-11) |
| Extração de frames | Comprar: **ffmpeg** (binário) | Biblioteca Java (JavaCV/bytedeco); reimplementar | O ffmpeg é o padrão e já é o que o protótipo usa; chamá-lo pelo binário mantém a imagem e o código simples (ADR-H-15) |
| Mensageria | Comprar: **SNS + SQS** | RabbitMQ ou Kafka no cluster; MSK | Gerenciado, sem pod para operar, com DLQ nativa e já usado na Fase 4 (ADR-H-02) |
| Observabilidade | Comprar: **Datadog** | Prometheus + Grafana no cluster | Menos pods no cluster pequeno; já usado na Fase 4 (ADR-H-13) |
