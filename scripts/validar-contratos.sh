#!/usr/bin/env bash
# Valida os contratos do FIAP X (DoD 4 e 5 da F1):
#   1. lint do OpenAPI do Vídeos (Redocly, regras em redocly.yaml);
#   2. cada exemplo docs/contratos/exemplos/<Tipo>.v1.json contra o seu schema (que inclui o envelope);
#   3. cada exemplo em exemplos/invalidos/ precisa ser RECUSADO pelo schema do tipo.
# Uso: scripts/validar-contratos.sh   (precisa de Node 20+ e acesso ao registro do npm)
set -euo pipefail
cd "$(dirname "$0")/.."

CONTRATOS=docs/contratos
AJV=(npx -y -p ajv-cli@5 -p ajv-formats@3 ajv)
AJV_OPTS=(--spec=draft2020 -c ajv-formats --strict=false -r "$CONTRATOS/envelope.schema.json")
falhas=0

echo "== OpenAPI"
npx -y @redocly/cli@2 lint "$CONTRATOS/videos.openapi.yaml" || falhas=$((falhas + 1))

echo "== Exemplos válidos"
for schema in "$CONTRATOS"/*.schema.json; do
  nome=$(basename "$schema" .schema.json)
  [ "$nome" = envelope ] && continue
  exemplo="$CONTRATOS/exemplos/$nome.json"
  if [ ! -f "$exemplo" ]; then
    echo "FALTA exemplo para $nome"; falhas=$((falhas + 1)); continue
  fi
  "${AJV[@]}" validate "${AJV_OPTS[@]}" -s "$schema" -d "$exemplo" || falhas=$((falhas + 1))
done

echo "== Exemplos inválidos (devem ser recusados)"
for exemplo in "$CONTRATOS"/exemplos/invalidos/*.json; do
  tipo=$(basename "$exemplo" | cut -d. -f1-2)
  if "${AJV[@]}" validate "${AJV_OPTS[@]}" -s "$CONTRATOS/$tipo.schema.json" -d "$exemplo" >/dev/null 2>&1; then
    echo "ACEITO POR ENGANO: $exemplo"; falhas=$((falhas + 1))
  else
    echo "recusado, como esperado: $(basename "$exemplo")"
  fi
done

if [ "$falhas" -gt 0 ]; then
  echo "== $falhas falha(s)"; exit 1
fi
echo "== Contratos OK"
