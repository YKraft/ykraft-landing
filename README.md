# YKraft Landing

YKraft Landing is a self-hosted landing page builder: a visual drag-and-drop
editor with 30+ landing blocks (heroes, features, pricing, FAQ, team, gallery,
forms, layout primitives), per-block animations, a form builder whose
submissions arrive by email, a media library with image and video handling,
markdown pages and a theme system — all with **no database**: every page,
form and setting is a JSON document under `./data`, so your whole site is
one directory you can back up and move. One container, one admin password,
your own server. The public Docker image lives at
`docker.io/ykraft/ykraft-landing`.

## Install

Requires a Linux host with Docker — the installer sets Docker up for you if
it is missing.

### Option 1 — one-liner

```bash
curl -fsSL https://raw.githubusercontent.com/YKraft/ykraft-landing/main/install.sh | bash
```

The installer shows the license and asks you to accept it and declare your
usage mode, pulls the image from Docker Hub, asks for the admin password,
generates the secret keys, writes `.env` (chmod 600), starts the container
and waits until it is healthy. Re-running it is safe — a complete `.env` is
reused and nothing is asked again.

### Option 2 — manual

```bash
git clone https://github.com/YKraft/ykraft-landing.git
cd ykraft-landing
cp .env.example .env    # then edit .env — at least ADMIN_PASSWORD and SESSION_SECRET
docker compose up -d
```

Wait for the container to report healthy:

```bash
watch docker compose ps   # STATUS should become "healthy" (up to ~30 s)
```

Then open <http://localhost:3000/edit/login> and log in with the
`ADMIN_PASSWORD` you set in `.env`.

## Environment

Configuration lives in `.env` next to `docker-compose.yml` (compose reads it
automatically). `install.sh` writes and fills it for you.

| Variable | Required | Purpose |
|---|---|---|
| `ADMIN_PASSWORD` | yes | admin password for the editor login at `/edit/login`. |
| `SESSION_SECRET` | yes | HMAC key for the session cookie, min 32 chars (`openssl rand -hex 32`); the server refuses to start without it. **install.sh generates it automatically**; set one yourself for manual installs. |
| `SECRETS_KEY` | once a credential is stored | encrypts the SMTP password / AI provider keys kept in `data/settings.json` (`openssl rand -hex 32`). A fresh install runs without it; **install.sh pre-generates one**. Keep it out of whatever backs up `./data`. |
| `PORT` | no | host port the site is published on (default `3000`). |
| `IMAGE_TAG` | no | Docker Hub tag to deploy (default `1.0.2`). |
| `PUBLIC_ORIGIN` | no | the site's public URL when it is served behind a domain / reverse proxy (e.g. `https://landing.example.com`). |
| `TRUST_PROXY_HOPS` | no | how many reverse proxies sit in front of the app; set `1` behind a single nginx/Traefik/Caddy (default `0` = do not trust `X-Forwarded-For`). |
| `LICENSE_KEY` | no | a commercial license key; you can also activate it later in the editor (Settings → License). |
| `SMTP_HOST` … | no | SMTP fallbacks (`SMTP_PORT`, `SMTP_USER`, `SMTP_PASS`, `SMTP_FROM`, …). The recommended way is the admin UI's Email tab (values saved there win). To use the env fallbacks, add them to the `environment:` block in `docker-compose.yml`. |
| `REDIS_URL` | no | a Redis instance for captcha state (default: in-memory). Add it to the compose `environment:` block to use. |
| `OIDC_*` | no | single sign-on for the editor (`OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, and role/e-mail claim vars). Add them to the compose `environment:` block to use. |
| `STORAGE_SERVER_URL` | no | serves media through a `@ykraft/storage-server` sidecar (S3) instead of the local disk. Add it to the compose `environment:` block to use. |

## License

- **Free for personal and non-commercial use** — build and host sites for
  yourself, hobbies and non-profits. Public pages carry a small "Built with
  YKraft Landing" attribution badge.
- **Commercial use requires a license** — see
  <https://ykraft.online/pricing>. A commercial key removes the attribution
  badge and unlocks the custom theme editor; keys are verified offline, can
  be bound to your domain, and have an expiry date.
- You own your content — everything you build lives in `./data` of your
  installation, and every form submission can be piped to your own
  database, CRM or sheet via signed webhooks (no database to run —
  that is the point).

## Support

- Email: [yaroslav.kraft@ykraft.online](mailto:yaroslav.kraft@ykraft.online)
- Facebook: <https://www.facebook.com/profile.php?id=61596947437258>
- Discord community coming soon.

## Upgrading

Set the new tag in `.env` (find available tags on
<https://hub.docker.com/r/ykraft/ykraft-landing/tags>) and pull +
restart:

```bash
# edit .env: IMAGE_TAG=<new tag>   (e.g. IMAGE_TAG=1.0.2)
docker compose pull
docker compose up -d
```

Your data survives every upgrade — it lives in `./data`, which the container
only mounts and never resets. Back it up before upgrading anyway.
