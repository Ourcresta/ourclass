#!/usr/bin/env bash
# Run interactively on the dedicated VPS, not in Actions or a public terminal log.
set -euo pipefail
umask 077
env_dir="$HOME/.config/ourclass"
env_file="$env_dir/milesweb.env"
mkdir -p "$env_dir"
chmod 700 "$env_dir"
if [[ -e "$env_file" ]]; then
  printf 'Refusing to overwrite existing secrets: %s\n' "$env_file" >&2
  exit 1
fi
IFS= read -rsp 'Gemini API key (input hidden): ' google_key
google_key="${google_key%$'\r'}"
printf '\n'
if [[ ! "$google_key" =~ ^[A-Za-z0-9._+/=-]{20,4096}$ ]]; then
  printf 'Invalid or empty key. Nothing written.\n' >&2
  exit 1
fi
db_password="$(openssl rand -hex 32)"
access_code="$(openssl rand -hex 24)"
instance_secret="$(openssl rand -hex 32)"
(
  set -o noclobber
  printf 'GOOGLE_API_KEY=%s\nPOSTGRES_PASSWORD=%s\nACCESS_CODE=%s\nOPENMAIC_SECRET_KEY=%s\n' \
    "$google_key" "$db_password" "$access_code" "$instance_secret" > "$env_file"
)
unset google_key db_password access_code instance_secret
printf 'Private settings saved to %s (mode 600). Store a protected backup.\n' "$env_file"
printf 'Retrieve the access code locally in your private terminal when needed.\n'
