#!/usr/bin/env bash
# Import the one-time encrypted setup envelope from the verified GitHub run.
# Never print the API key, put it in shell history, or overwrite existing settings.
set -euo pipefail
umask 077

if [[ $# -ne 1 || ! "$1" =~ ^[0-9]{8,20}$ ]]; then
  echo 'Usage: bash deploy/milesweb/import-gemini.sh <transfer-run-id>' >&2
  exit 1
fi
run_id="$1"
env_dir="$HOME/.config/ourclass"
identity="$env_dir/gemini-transfer.key"
env_file="$env_dir/milesweb.env"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -e "$env_file" ]]; then
  echo 'Existing private settings found. They have not been changed.' >&2
  exit 1
fi
if [[ ! -f "$identity" || -L "$identity" ]]; then
  echo 'The VPS transfer key is missing. Do not generate a replacement for this envelope.' >&2
  exit 1
fi
chmod 700 "$env_dir"
chmod 600 "$identity"
envelope="$(mktemp "$env_dir/gemini-envelope.XXXXXX")"
trap 'rm -f -- "$envelope"; unset google_key' EXIT
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --max-time 90 \
  "https://github.com/Ourcresta/ourclass/releases/download/ourclass-gemini-transfer-$run_id/ourclass-gemini.age" \
  -o "$envelope"
google_key="$(age -d -i "$identity" "$envelope")"
printf '%s\n' "$google_key" | bash "$script_dir/setup-env.sh"
unset google_key
test -s "$env_file"
test "$(stat -c '%a' "$env_file")" = 600
# This key was generated for this one-time envelope only. Retire it after success.
rm -f -- "$identity"
echo 'Gemini key imported securely. Private VPS environment is ready.'
