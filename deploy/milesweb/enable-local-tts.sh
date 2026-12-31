#!/usr/bin/env bash
# Enable or disable local speech without changing DNS, PostgreSQL or Caddy.
set -Eeuo pipefail
umask 077
unset OURCLASS_TTS_API_KEY
cd "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
conf="$HOME/.config/ourclass"
env_file="$conf/milesweb.env"
tts_env="$conf/local-tts.env"
mode="${1:-enable}"
[[ "$mode" == enable || "$mode" == disable ]] || { echo 'Usage: enable-local-tts.sh [enable|disable]' >&2; exit 2; }
private_file() { [[ -f "$1" && ! -L "$1" && "$(stat -c '%a' "$1")" == 600 ]]; }
private_file "$env_file" || { echo 'Missing private deployment environment (mode 600).' >&2; exit 1; }
exec 9>"$conf/local-tts.lock"
flock -n 9 || { echo 'Another TTS enable/disable is running.' >&2; exit 1; }

base=(docker compose --env-file "$env_file" -f deploy/milesweb/compose.yaml)
app_health='fetch("http://127.0.0.1:3000/api/health").then(async r=>{const j=await r.json();process.exit(r.ok&&j.success&&j.accessCodeConfigured?0:1)}).catch(()=>process.exit(1))'
"${base[@]}" config --quiet
if [[ "$mode" == disable ]]; then
  if [[ -e "$conf/groq.env" || -L "$conf/groq.env" ]]; then
    echo 'Disable Groq first with enable-groq.sh disable; Groq uses the Kokoro profile.' >&2
    exit 1
  fi
  private_file "$tts_env" || { echo 'Local speech is not enabled (no private TTS environment).'; exit 1; }
  overlay=("${base[@]}" --env-file "$tts_env" -f deploy/milesweb/compose.tts.yaml)
  echo 'Reverting only the OurClass application to the text-only profile.'
  "${base[@]}" up -d --no-build --no-deps --force-recreate --wait --wait-timeout 360 app
  "${base[@]}" exec -T app node -e "$app_health"
  "${overlay[@]}" stop kokoro
  rm -- "$tts_env"
  echo 'Local TTS disabled. Existing generated audio and database volumes retained.'
  exit 0
fi

if [[ -e "$tts_env" || -L "$tts_env" ]]; then
  echo 'Local TTS environment already exists. Use start-private.sh for future updates, or disable first.' >&2
  exit 1
fi
if ! "${base[@]}" exec -T app node -e "$app_health"; then
  echo 'Existing OurClass app is not healthy. No changes made.' >&2
  exit 1
fi
# Avoid pulling a large image or competing for RAM when the VPS is under pressure.
available_kb="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
disk_kb="$(df -Pk "$(docker info --format '{{.DockerRootDir}}')" | awk 'END {print $4}')"
if (( available_kb < 3500000 || disk_kb < 6000000 )); then
  echo 'Insufficient free memory or Docker disk space for this pilot. No changes made.' >&2
  exit 1
fi

candidate="$(mktemp "$conf/local-tts.pending.XXXXXX")"
printf 'OURCLASS_TTS_API_KEY=%s\n' "$(openssl rand -hex 32)" > "$candidate"
overlay=("${base[@]}" --env-file "$candidate" -f deploy/milesweb/compose.tts.yaml)
started=0
activating=0
committed=0
cleanup() {
  rc=$?
  trap - EXIT
  if (( ! committed )); then
    if (( activating )); then
      echo 'Activation failed; restoring the previously working text-only app profile.' >&2
      if ! "${base[@]}" up -d --no-build --no-deps --force-recreate --wait --wait-timeout 360 app ||
         ! "${base[@]}" exec -T app node -e "$app_health"; then
        echo 'Automatic rollback health check failed. Inspect the OurClass app privately; database and proxy were not changed.' >&2
        echo "Temporary local TTS environment retained at $candidate (mode 600)." >&2
        exit 1
      fi
      echo 'Previous app profile restored.' >&2
    fi
    if (( started )); then "${overlay[@]}" stop kokoro || true; fi
    rm -f -- "$candidate"
  fi
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

"${overlay[@]}" config --quiet
# Examine resolved topology without printing any private configuration values.
"${overlay[@]}" config --format json | python3 -c '
import json, sys
c = json.load(sys.stdin)
app = c["services"]["app"]
speech = c["services"]["kokoro"]
config_mounts = [v for v in app["volumes"] if v["target"] == "/app/openmaic.yml"]
assert len(config_mounts) == 1 and config_mounts[0]["source"].endswith("/openmaic.gemini-kokoro.example.yml") and config_mounts[0]["read_only"]
assert set(app["networks"]) == {"default", "speech-private"}
assert set(speech["networks"]) == {"speech-private"} and not speech.get("ports")
assert c["networks"]["speech-private"]["internal"] is True
assert set(speech["environment"]).isdisjoint({"GOOGLE_API_KEY", "DATABASE_URL", "ACCESS_CODE", "OPENMAIC_SECRET_KEY", "POSTGRES_PASSWORD"})
print("Private speech network and application config mount verified.")
'
echo 'Downloading the pinned Kokoro CPU image. The live classroom is still running.'
"${overlay[@]}" pull kokoro
started=1
"${overlay[@]}" up -d --no-deps --wait --wait-timeout 300 kokoro
echo 'Testing authorization, three voices and MP3 output before changing the app.'
"${overlay[@]}" exec -T kokoro python - <<'PY'
import json, os, time, urllib.request, urllib.error
base = "http://127.0.0.1:8880/v1/audio"
key = json.loads(os.environ["API_KEYS"])[0]
try:
    urllib.request.urlopen(base + "/voices", timeout=15).close()
except urllib.error.HTTPError as exc:
    if exc.code != 401:
        raise RuntimeError("Unexpected authentication response") from None
else:
    raise RuntimeError("Speech API does not enforce the private key")
print("Unauthenticated speech catalogue denied.", flush=True)
headers = {"Authorization": "Bearer " + key, "Content-Type": "application/json"}
with urllib.request.urlopen(urllib.request.Request(base + "/voices", headers=headers), timeout=15) as response:
    if response.status != 200:
        raise RuntimeError("Voice catalogue unavailable")
for voice in ("am_michael", "am_adam", "af_heart"):
    start = time.monotonic()
    payload = {"model": "kokoro", "input": "Welcome to OurClass. Today we will learn how an array stores a sequence of values.", "voice": voice, "speed": 1.0, "response_format": "mp3"}
    request = urllib.request.Request(base + "/speech", data=json.dumps(payload).encode(), headers=headers)
    with urllib.request.urlopen(request, timeout=180) as response:
        audio = response.read(2_000_000)
        content_type = response.headers.get_content_type()
    mp3_header = audio.startswith(b"ID3") or (len(audio) > 1 and audio[0] == 255 and (audio[1] & 224) == 224)
    if content_type != "audio/mpeg" or len(audio) < 1000 or not mp3_header:
        raise RuntimeError("Expected valid-looking MP3 for " + voice)
    print(f"{voice}: MP3 received, {len(audio)} bytes, {time.monotonic()-start:.1f}s", flush=True)
PY

echo 'All speech tests passed. Restarting only the OurClass app to load local voices.'
activating=1
"${overlay[@]}" up -d --no-build --no-deps --force-recreate --wait --wait-timeout 360 app
"${overlay[@]}" exec -T app node -e "$app_health"
# Validate the exact operator-configured endpoint from the application's network.
"${overlay[@]}" exec -T app node -e 'fetch("http://kokoro:8880/v1/audio/voices",{headers:{Authorization:"Bearer "+process.env.OURCLASS_TTS_API_KEY},signal:AbortSignal.timeout(15000)}).then(r=>{if(!r.ok)throw Error("Voice endpoint unavailable");console.log("App-to-Kokoro authenticated connection verified.")}).catch(()=>process.exit(1))'
# The already-live HTTPS route should still be healthy after the app restart.
for attempt in $(seq 1 12); do
  if curl --noproxy '*' --proto '=https' --silent --fail --max-time 8 https://classrooms.ourshiksha.com/api/health |
      python3 -c 'import json,sys; j=json.load(sys.stdin); sys.exit(0 if j.get("success") and j.get("accessCodeConfigured") else 1)' 2>/dev/null; then
    echo 'Public HTTPS health and private access gate verified.'
    break
  fi
  if [[ "$attempt" == 12 ]]; then
    echo 'Public HTTPS health did not recover.' >&2
    exit 1
  fi
  sleep 5
done
mv -- "$candidate" "$tts_env"
committed=1
docker compose --env-file "$env_file" --env-file "$tts_env" -f deploy/milesweb/compose.yaml -f deploy/milesweb/compose.tts.yaml ps
echo 'Local speech enabled. Reopen the existing classroom and generate narration audio.'
