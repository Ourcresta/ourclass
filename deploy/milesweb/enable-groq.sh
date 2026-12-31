#!/usr/bin/env bash
# Add one Groq text model to the live private pilot, preserving Kokoro and data.
set -Eeuo pipefail
umask 077
unset GROQ_API_KEY OURCLASS_LLM_PRIMARY OURCLASS_LLM_FALLBACK
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
conf="$HOME/.config/ourclass"
env_file="$conf/milesweb.env"
tts_env="$conf/local-tts.env"
groq_env="$conf/groq.env"
mode="${1:-fallback}"
case "$mode" in fallback|primary|disable) ;; *) echo 'Usage: enable-groq.sh [fallback|primary|disable]' >&2; exit 2 ;; esac
private_file() { [[ -f "$1" && ! -L "$1" && "$(stat -c '%a' "$1")" == 600 ]]; }
private_file "$env_file" && private_file "$tts_env" || { echo 'First configure OurClass and enable local Kokoro speech (private mode 600 files required).' >&2; exit 1; }
# Share the speech configuration lock, so TTS cannot be disabled during activation.
exec 9>"$conf/local-tts.lock"
flock -n 9 || { echo 'Another provider enable/disable is running.' >&2; exit 1; }
base=(docker compose --env-file "$env_file" --env-file "$tts_env" -f deploy/milesweb/compose.yaml -f deploy/milesweb/compose.tts.yaml)
app_health='fetch("http://127.0.0.1:3000/api/health").then(async r=>{const j=await r.json();process.exit(r.ok&&j.success&&j.accessCodeConfigured&&j.capabilities?.tts?0:1)}).catch(()=>process.exit(1))'
speech_health='fetch("http://kokoro:8880/v1/audio/voices",{headers:{Authorization:"Bearer "+process.env.OURCLASS_TTS_API_KEY},signal:AbortSignal.timeout(15000)}).then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))'
verify() {
  "$@" exec -T app node -e "$app_health" &&
  "$@" exec -T app node -e "$speech_health" &&
  public_health
}
public_health() {
  local attempt
  for attempt in $(seq 1 12); do
    if curl --noproxy '*' --proto '=https' --silent --fail --max-time 8 https://classrooms.ourshiksha.com/api/health |
        python3 -c 'import json,sys; j=json.load(sys.stdin); sys.exit(0 if j.get("success") and j.get("accessCodeConfigured") and j.get("capabilities",{}).get("tts") else 1)' 2>/dev/null; then
      return 0
    fi
    sleep 5
  done
  return 1
}
recreate() { "$@" up -d --no-build --no-deps --force-recreate --wait --wait-timeout 360 app; }
"${base[@]}" config --quiet

if [[ "$mode" == disable ]]; then
  private_file "$groq_env" || { echo 'No valid private Groq configuration found.' >&2; exit 1; }
  previous=("${base[@]}" --env-file "$groq_env" -f deploy/milesweb/compose.groq.yaml)
  echo 'Restoring the Gemini + Kokoro application profile.'
  if recreate "${base[@]}" && verify "${base[@]}"; then
    rm -- "$groq_env"
    echo 'Groq disabled; Gemini, Kokoro, courses and database retained.'
    exit 0
  fi
  echo 'Disable failed; restoring the previous Groq profile.' >&2
  recreate "${previous[@]}" && verify "${previous[@]}" || echo 'Rollback could not verify health; private configuration retained.' >&2
  exit 1
fi
if [[ -e "$groq_env" || -L "$groq_env" ]]; then
  echo 'Groq is already configured. Disable it first if you want to change the mode or key.' >&2
  exit 1
fi
if ! verify "${base[@]}"; then
  echo 'Existing OurClass HTTPS or Kokoro health check failed. Nothing changed.' >&2
  exit 1
fi
echo 'Groq activation will briefly restart only the classroom app. Finish any active course generation first.'
read -r -p 'Confirm Groq Free plan, no paid billing, and no active generation (type YES): ' confirmed
[[ "$confirmed" == YES ]] || { echo 'Cancelled. Nothing changed.'; exit 1; }
read -r -s -p 'Paste your Groq API key (input hidden), then press Enter: ' key
printf '\n'
if [[ ! "$key" =~ ^gsk_[A-Za-z0-9_-]{16,256}$ ]]; then
  echo 'Invalid or empty Groq API key. Nothing changed.' >&2
  exit 1
fi

echo 'Testing the Groq model from the existing application container (one small synthetic tool call).'
# The key travels over stdin, not in command arguments or output. Do not print provider bodies.
if ! printf '%s' "$key" | "${base[@]}" exec -T app node -e '
const fs = require("node:fs");
const key = fs.readFileSync(0,"utf8");
const body = {
  model:"openai/gpt-oss-120b",
  messages:[{role:"user",content:"Call confirm_integration with status OK."}],
  tools:[{type:"function",function:{name:"confirm_integration",description:"Confirm a test integration",parameters:{type:"object",properties:{status:{type:"string"}},required:["status"],additionalProperties:false}}}],
  tool_choice:"required", max_completion_tokens:512
};
fetch("https://api.groq.com/openai/v1/chat/completions",{
  method:"POST",redirect:"error",signal:AbortSignal.timeout(45000),
  headers:{Authorization:"Bearer "+key,"Content-Type":"application/json"},body:JSON.stringify(body)
}).then(async r=>{
  if(!r.ok){console.error("Groq test HTTP "+r.status);process.exit(1);}
  const j = await r.json();
  const calls = j.choices?.[0]?.message?.tool_calls || [];
  if (!calls.some(c=>c.function?.name==="confirm_integration" && JSON.parse(c.function.arguments).status==="OK")) throw Error();
  console.log("Groq authentication and tool calling verified.");
}).catch(()=>{console.error("Groq model did not return the expected tool call, or the connection failed.");process.exit(1);});
'; then
  unset key
  echo 'Groq test failed. Existing classroom remains unchanged.' >&2
  exit 1
fi

candidate="$(mktemp "$conf/groq.pending.XXXXXX")"
activating=0
committed=0
cleanup() {
  rc=$?
  trap - EXIT
  if (( ! committed )); then
    if (( activating )); then
      echo 'Activation failed; restoring Gemini + Kokoro.' >&2
      if ! recreate "${base[@]}" || ! verify "${base[@]}"; then
        echo "Automatic rollback health check failed. Temporary private configuration retained at $candidate (mode 600)." >&2
        exit 1
      fi
      echo 'Previous app profile restored.' >&2
    fi
    rm -f -- "$candidate"
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
primary=gemini:gemini-3.5-flash-lite
fallback=groq:openai/gpt-oss-120b
if [[ "$mode" == primary ]]; then
  primary=groq:openai/gpt-oss-120b
  fallback=gemini:gemini-3.5-flash-lite
fi
printf 'GROQ_API_KEY=%s\nOURCLASS_LLM_PRIMARY=%s\nOURCLASS_LLM_FALLBACK=%s\n' "$key" "$primary" "$fallback" > "$candidate"
unset key
overlay=("${base[@]}" --env-file "$candidate" -f deploy/milesweb/compose.groq.yaml)
"${overlay[@]}" config --quiet
"${overlay[@]}" config --format json | python3 -c '
import json, sys
c = json.load(sys.stdin)
app = c["services"]["app"]
mounts = [v for v in app["volumes"] if v["target"] == "/app/openmaic.yml"]
assert len(mounts) == 1 and mounts[0]["source"].endswith("/openmaic.gemini-groq-kokoro.example.yml") and mounts[0]["read_only"]
assert set(app["networks"]) == {"default", "speech-private"} and not app.get("ports")
assert c["networks"]["speech-private"]["internal"] is True
assert app["environment"].get("GROQ_API_KEY")
assert {app["environment"]["OURCLASS_LLM_PRIMARY"], app["environment"]["OURCLASS_LLM_FALLBACK"]} == {"gemini:gemini-3.5-flash-lite","groq:openai/gpt-oss-120b"}
for name, service in c["services"].items():
    if name != "app":
        assert "GROQ_API_KEY" not in service.get("environment", {})
assert not c["services"]["kokoro"].get("ports") and not c["services"]["postgres"].get("ports")
print("Private Groq configuration and unchanged network topology verified.")
'
activating=1
echo 'Restarting only OurClass app to load Groq. PostgreSQL, Kokoro and Caddy are not restarted.'
recreate "${overlay[@]}"
verify "${overlay[@]}"
"${overlay[@]}" exec -T app node -e 'const fs=require("node:fs");if(!process.env.GROQ_API_KEY||!fs.readFileSync("/app/openmaic.yml","utf8").includes("https://api.groq.com/openai/v1"))process.exit(1)'
mv -- "$candidate" "$groq_env"
committed=1
echo "Groq enabled. Primary: $primary; fallback: $fallback."
echo 'Public HTTPS, access gate and authenticated Kokoro connection verified. Test a short classroom using non-sensitive text.'
