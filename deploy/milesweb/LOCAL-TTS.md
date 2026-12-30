# Local speech pilot (Kokoro CPU)

This is an opt-in change for the dedicated OurClass Linux VPS only. It uses
Kokoro-FastAPI's versioned CPU image (v0.11.1), existing OpenAI-compatible
speech adapter, and a separately generated shared API key. The speech container
has no host ports, runs on an internal Docker network shared only with the
app, and receives no Gemini, database, or classroom access credentials.
Only English voices are advertised in this initial profile.

## Enable

Stop active classroom generation before the maintenance window. From the VPS
console, logged in as the existing deployment administrator:

```bash
cd /opt/ourclass
git pull --ff-only
bash deploy/milesweb/enable-local-tts.sh
```

The script validates the live app, available disk and memory, downloads the
pinned CPU image, verifies that unauthenticated requests fail, and synthesizes
short MP3 samples using three configured voices. Only if those checks pass
does it recreate the application container (brief downtime); PostgreSQL,
Caddy, DNS, existing classroom data and unrelated sites are not changed.
It verifies app health and the authorized connection to Kokoro; on activation
failure it attempts to restore the prior app profile. Do not share private
environment files, container inspection output or unredacted logs.

After successful activation, reopen the existing course in the same browser
profile. In the classroom assistant, request:

> List available local speech voices. Keep all existing slides, narration
> text, quizzes and interactions unchanged. Assign Michael to Prof. Sharma,
> Adam to Aarav and Heart to Priya where those roster members exist. Generate
> missing narration audio for the first page, verify playback, then generate
> audio for the other existing pages in small batches. Recheck missing audio.
> Do not recreate the classroom or regenerate slides.

Playback and the classroom tool path still need a real browser test.
Do not promise a specific speed or simultaneous student capacity: the service
is capped at one CPU and 3 GiB RAM; a long lesson may take several minutes.
Kokoro has no paid speech API calls; existing VPS and Gemini costs/quotas remain.

## Future updates and disabling

When enabled, the private `local-tts.env` marker/key makes the manual
`start-private.sh` and `start-https.sh` scripts use the speech overlay.
For routine code updates use the manual VPS scripts, not the old SSH deployment
workflow (which only uses the original compose file). Prefer an idle window:
building the app on the small VPS while speech is active competes for RAM.
The private environment must be backed up securely off-server.

To return to text-only:

```bash
bash deploy/milesweb/enable-local-tts.sh disable
```

That restores the original app profile, stops only the speech service, and
removes the generated TTS key file. Previously generated audio and classroom
data remain on their existing volumes. Never use `docker compose down -v`.
