# OurClass pilot on a dedicated Linux VPS

Target: **https://classrooms.ourshiksha.com**. This is independent of the
existing Our Shiksha and Our Udyog cPanel applications. Do not run this stack in
their hosting account. A Linux VPS with 2 vCPU and 8 GB RAM is an initial sizing
recommendation, not a load-tested capacity guarantee.

## Prerequisites

- Dedicated VPS with a supported Linux distribution, Docker Engine and Docker
  Compose v2 (use the official installation instructions for the selected OS).
- A stable public IPv4 address and inbound TCP 80/443 available to Caddy.
  Restrict SSH to authorized administrators; do not expose PostgreSQL or port 3000.
- Repository checkout and an eligible Gemini API key supplied securely by the
  owner. The GitHub preview secret is not transferred automatically.
- Keep the AI project on a free tier with billing disabled if zero AI spend is
  essential. Provider quotas remain outside this deployment's control.

## Start privately first

From the repository root, after Docker is installed:

```bash
bash deploy/milesweb/setup-env.sh
docker compose --env-file "$HOME/.config/ourclass/milesweb.env" -f deploy/milesweb/compose.yaml config --quiet
docker compose --env-file "$HOME/.config/ourclass/milesweb.env" -f deploy/milesweb/compose.yaml up -d --build postgres app
docker compose --env-file "$HOME/.config/ourclass/milesweb.env" -f deploy/milesweb/compose.yaml ps
```

The app and database have no host-published ports. Wait for both to be healthy.
Do not share unredacted logs, resolved compose configuration or the private
environment file. Never commit secrets. Re-running the setup script refuses to
replace existing secrets, since replacing the database password or instance
secret may break persistent data.

## Point only the new subdomain to the VPS

Once the application is healthy, verify the current authoritative DNS zone.
Create or update only the `classrooms` A record to the dedicated VPS IPv4 and
remove an obsolete conflicting record for that hostname only if authorized.
Do not change root-domain, mail, nameserver or other site records.

Start the TLS reverse proxy after DNS resolves correctly:

```bash
docker compose --env-file "$HOME/.config/ourclass/milesweb.env" -f deploy/milesweb/compose.yaml up -d caddy
curl --fail --silent --show-error https://classrooms.ourshiksha.com/api/health
```

Confirm the HTTPS certificate, the access-code prompt, that a fresh browser
cannot generate without authenticating, and a complete generation of a small
text-only classroom. The health response must report `accessCodeConfigured: true`.
Then verify a classroom remains saved after restarting the app.

## Pilot limits and operation

- The shared access code is a private beta gate, not student account
  authentication. The application's default anonymous owner cookie separates
  browser libraries, but a cleared cookie creates a new owner and may make
  earlier work inaccessible. Do not admit real student data until identity,
  authorization, privacy and retention requirements have been reviewed.
- Only Gemini is configured; audio, video, image generation, web search and
  external providers are disabled in the pinned profile. Classroom jobs and
  agent sessions are bounded to one active worker each. These limits do not
  constitute a per-user API budget; check Google's quota and billing.
- The database and application asset volumes survive restarts. Configure
  protected, off-VPS backups of PostgreSQL, application data and the instance
  secret before onboarding testers. Do not use `docker compose down -v`.
- Before a public launch: implement and test proper student accounts, usage
  caps and cost controls, backup/restore, and monitoring; load-test and size the
  server for concurrency.

This configuration is intentionally scoped to a single private pilot, not
production high availability. It must be validated on the provisioned VPS
before claiming a live deployment.
