#!/usr/bin/env bash
# Start the private pilot only. Do not publish any HTTP/HTTPS ports.
set -euo pipefail
umask 077
unset GROQ_API_KEY OURCLASS_LLM_PRIMARY OURCLASS_LLM_FALLBACK
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
env_file="$HOME/.config/ourclass/milesweb.env"
if [[ ! -f "$env_file" || -L "$env_file" || "$(stat -c '%a' "$env_file")" != 600 ]]; then
  echo 'Private environment is missing or requires permission mode 600.' >&2
  exit 1
fi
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
echo 'Building OurClass. This may take several minutes.'
if ! "${c[@]}" build app > /var/log/ourclass-build.log 2>&1; then
  echo 'Build failed. The private build log is /var/log/ourclass-build.log.' >&2
  exit 1
fi
echo 'Image built. Starting the private database and classroom app.'
if [[ -f "$tts_env" ]]; then
  "${c[@]}" up -d --no-deps --wait --wait-timeout 300 kokoro
fi
"${c[@]}" up -d --wait --wait-timeout 360 postgres app
"${c[@]}" ps
"${c[@]}" exec -T app node -e "fetch('http://127.0.0.1:3000/api/health').then(async r=>{const j=await r.json();if(!r.ok||!j.success||!j.accessCodeConfigured)process.exit(1);console.log('OurClass health and private access gate verified.')}).catch(()=>process.exit(1))"
echo 'OurClass is running privately. Public HTTPS has not been enabled.'
