# OurClass Groq text pilot (opt-in)

Prerequisites: the existing healthy dedicated VPS with public HTTPS, local Kokoro speech, and a Groq **Free** account without paid billing enabled. The API key is supplied directly in the existing SSH terminal, never committed or required in GitHub Actions. A key belongs only to OurClass, not the Meeting Companion or other sites.

1. Finish current classroom generation. At the Ubuntu SSH prompt, inside `/opt/ourclass`, update the repository with `git pull --ff-only`.
2. Create a key at https://console.groq.com/keys and verify your account plan and limits in the Groq console.
3. Run `bash deploy/milesweb/enable-groq.sh` for Gemini primary / Groq GPT-OSS 120B fallback. To deliberately test Groq first instead, run `bash deploy/milesweb/enable-groq.sh primary`. Type YES when prompted, then paste the key at the hidden input.
4. The script tests a synthetic function call from the app container before changing services. It checks the resolved Compose configuration, recreates only the application (no rebuild), verifies public HTTPS, the access gate and authenticated local Kokoro connectivity, and rolls back on activation failure. It stores the key in `~/.config/ourclass/groq.env` (mode 600).
5. Open https://classrooms.ourshiksha.com and use a new, short text-only test classroom. In fallback mode, normal successful Gemini requests will not use Groq; the activation test is a direct Groq call, not an end-to-end classroom test.

Both modes keep one approved model per text provider, all user provider configuration locked, and optional image/video/ASR/web/document slots disabled as before. Groq's selected model accepts text, not image input. Existing audio and courses remain stored. Only compatible retryable failures can switch to the fallback; completed or partially emitted work is not automatically replayed. Calls may include course prompts and content, so use synthetic non-sensitive material during testing. Provider rate limits can be much lower than the model context window; a long prompt or full classroom may exhaust free quota. The script does not enable billing, and does not enforce a monetary spending cap. Check Groq's actual account limits and avoid adding paid billing during the pilot. No additional external tools or paid Groq services are enabled.

Disable with `bash deploy/milesweb/enable-groq.sh disable`; this returns to Gemini + Kokoro and removes the local Groq environment only after successful health checks. To change mode or rotate the key, disable and re-enable with the desired mode and key. Revoke old keys in the Groq console. Do not share terminal output containing credentials or the contents of private environment files.

Normal future `start-private.sh` and `start-https.sh` commands recognize a configured Groq profile. Disable Groq before disabling local Kokoro speech. There are no DNS changes, new host ports, database migrations or modifications to other websites.
