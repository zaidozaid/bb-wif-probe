#!/usr/bin/env bash
# Mints a GitHub OIDC token, prints its claims (never the token), and tries the Datadog exchange.
# Any Datadog credential that comes back is masked; only its type, field names and expiry are printed.
set -u
AUD="${AUDIENCE:-}"; [ -n "$AUD" ] || AUD="datadog/$ORG_UUID"
ENC=$(python3 -c 'import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1], safe=""))' "$AUD")
TOK=$(curl -fsS -H "Authorization: Bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=$ENC" | jq -r .value)
echo "::add-mask::$TOK"
echo "== claims"
python3 - "$TOK" <<'PY'
import sys, json, base64
p = sys.argv[1].split(".")[1]
d = json.loads(base64.urlsafe_b64decode(p + "=" * (-len(p) % 4)))
keep = ["iss","aud","sub","repository","repository_owner","repository_owner_id","repository_id","ref","ref_type",
        "environment","workflow","workflow_ref","job_workflow_ref","event_name","actor","actor_id",
        "repository_visibility","runner_environment"]
print(json.dumps({k: d.get(k) for k in keep}, indent=1))
PY
for path in /api/v2/delegated-token /api/v2/intake-key; do
  code=$(curl -sS -o resp.json -w '%{http_code}' -X POST "https://api.datadoghq.com$path" -H "Authorization: Delegated ${PREFIX:-}$TOK" || true)
  echo "== exchange $path -> HTTP $code"
  cred=$(jq -r '.data.attributes.access_token // .data.attributes.api_key // empty' resp.json 2>/dev/null || true)
  if [ -n "$cred" ]; then
    echo "::add-mask::$cred"
    jq '{type: .data.type, fields: (.data.attributes | keys), expires: .data.attributes.expires}' resp.json
    if [ "$path" = /api/v2/delegated-token ]; then
      echo "== who the token acts as"
      curl -sS https://api.datadoghq.com/api/v2/current_user -H "Authorization: Bearer $cred" \
        | jq '{handle: .data.attributes.handle, service_account: .data.attributes.service_account, org: (.data.relationships.org.data.id // null)}' || true
    fi
  else
    head -c 600 resp.json; echo
  fi
done
