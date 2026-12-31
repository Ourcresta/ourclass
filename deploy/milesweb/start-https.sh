#!/usr/bin/env bash
# Publish only the existing healthy private OurClass instance behind HTTPS.
set -euo pipefail
umask 077
unset GROQ_API_KEY OURCLASS_LLM_PRIMARY OURCLASS_LLM_FALLBACK
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
domain=classrooms.ourshiksha.com
env_file="$HOME/.config/ourclass/milesweb.env"
if [[ ! -f "$env_file" || -L "$env_file" || "$(stat -c '%a' "$env_file")" != 600 ]]; then
  echo 'Private environment is missing or requires permission mode 600.' >&2
  exit 1
fi
ip="$(ip -4 -o addr show dev eth0 scope global | awk 'NR==1 {split($4,a,"/"); print a[1]}')"
resolved="$(getent ahostsv4 "$domain" | awk '{print $1}' | sort -u || true)"
if [[ -z "$ip" || "$resolved" != "$ip" ]]; then
  echo "DNS is not yet resolving $domain exclusively to this VPS. No services changed." >&2
  exit 1
fi
echo "DNS verified: $domain -> $ip"
c=(docker compose --env-file "$env_file" -f deploy/milesweb/compose.yaml)
tts_env="$HOME/.config/ourclass/local-tts.env"
if [[ -e "$tts_env" || -L "$tts_env" ]]; then
  if [[ ! -f "$tts_env" || -L "$tts_env" || "$(stat -c '%a' "$tts_env")" != 600 ]]; then
    echo 'Local TTS environment requires permission mode 600.' >&2
    exit 1
  fi
  c+=(--env-file "$tts_env" -f deploy/milesweb/compose.tts.yaml)
fi
groq_env="$HOME/.config/ourclass/groq.env"
if [[ -e "$groq_env" || -L "$groq_env" ]]; then
  if [[ ! -f "$tts_env" || ! -f "$groq_env" || -L "$groq_env" || "$(stat -c '%a' "$groq_env")" != 600 ]]; then
    echo 'Groq requires the local TTS profile and a private Groq environment (mode 600).' >&2
    exit 1
  fi
  c+=(--env-file "$groq_env" -f deploy/milesweb/compose.groq.yaml)
fi
"${c[@]}" config --quiet
if ! "${c[@]}" exec -T app node -e "fetch('http://127.0.0.1:3000/api/health').then(async r=>{const j=await r.json();process.exit(r.ok&&j.success&&j.accessCodeConfigured?0:1)}).catch(()=>process.exit(1))"; then
  echo 'App health or private access code configuration could not be verified. No proxy started.' >&2
  exit 1
fi
echo 'Healthy app and private access code configuration verified.'
echo 'Starting HTTPS reverse proxy (Caddy) only; app and database are not restarted.'
"${c[@]}" up -d --no-deps caddy
echo 'Waiting for a trusted TLS certificate and public health check.'
for attempt in $(seq 1 24); do
  if curl --noproxy '*' --proto '=https' --fail --silent --max-time 8 "https://$domain/api/health" |
     python3 -c 'import json,sys; j=json.load(sys.stdin); sys.exit(0 if j.get("success") and j.get("accessCodeConfigured") else 1)' 2>/dev/null; then
    echo "HTTPS health and access code configuration verified: https://$domain"
    "${c[@]}" ps
    exit 0
  fi
  sleep 5
done
echo 'HTTPS not yet verified. Caddy is running; do not enter credentials until valid HTTPS works.' >&2
"${c[@]}" ps caddy
exit 1
