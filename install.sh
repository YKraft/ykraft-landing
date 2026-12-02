#!/usr/bin/env bash
# YKraft Landing — installer for the public Docker Hub distribution.
#
# Displays the license and requires explicit acceptance, installs Docker when
# missing, pulls the prebuilt image from Docker Hub (or loads a local image
# tarball when one is present — the distribution-zip flow), writes .env
# (never echoing a secret back), starts the site with docker compose and
# waits for health. Re-running with a complete .env reuses everything and
# prompts for nothing.
set -Eeuo pipefail
IFS=$'\n\t'
umask 077

CR=$'\r'
SCRIPT_NAME=${0##*/}

COMPOSE_URL="https://raw.githubusercontent.com/YKraft/ykraft-landing/main/docker-compose.yml"
REGISTRY_IMAGE_DEFAULT="docker.io/yaroslav232323/ykraft-landing:1.0.0-rc1"

die() {
  printf '%s: error: %s\n' "$SCRIPT_NAME" "$*" >&2
  exit 1
}

usage() {
  printf 'Usage: %s [options]\n\n' "$SCRIPT_NAME"
  printf 'Installs YKraft Landing on this host: accepts the license, installs\n'
  printf 'Docker if missing, pulls the image from Docker Hub, writes .env and\n'
  printf 'starts the site on http://localhost:<port>.\n\n'
  printf 'Run it from the cloned https://github.com/YKraft/ykraft-landing repo,\n'
  printf 'or pipe it straight in:\n'
  printf '  curl -fsSL https://raw.githubusercontent.com/YKraft/ykraft-landing/main/install.sh | bash\n\n'
  printf 'Options:\n'
  printf '  --accept-license      accept the EULA non-interactively (it is still shown)\n'
  printf '  --personal            declare personal (non-commercial) use\n'
  printf '  --commercial          declare commercial use\n'
  printf '  --license-key <KEY>   commercial license key (requires --commercial)\n'
  printf '  --port <N>            host port to publish the site on (default 3000)\n'
  printf '  --help                show this help\n'
}

usage_error() {
  printf '%s: error: %s\n\n' "$SCRIPT_NAME" "$*" >&2
  usage >&2
  exit 2
}

MODE_USAGE_HINT="declare the usage mode: --personal (free, non-commercial use) or --commercial (paid use — buy a license key at https://ykraft.online)"

# ---------------------------------------------------------------- 1. flags --
ACCEPT_LICENSE=false
MODE_FLAG=""
LICENSE_KEY_FLAG=""
PORT=3000

while [ $# -gt 0 ]; do
  case $1 in
    --accept-license)
      ACCEPT_LICENSE=true
      shift
      ;;
    --personal)
      [ "$MODE_FLAG" != commercial ] || usage_error "declare exactly one usage mode; $MODE_USAGE_HINT"
      MODE_FLAG=personal
      shift
      ;;
    --commercial)
      [ "$MODE_FLAG" != personal ] || usage_error "declare exactly one usage mode; $MODE_USAGE_HINT"
      MODE_FLAG=commercial
      shift
      ;;
    --license-key)
      [ $# -ge 2 ] || usage_error "--license-key requires a value"
      LICENSE_KEY_FLAG=$2
      shift 2
      ;;
    --port)
      [ $# -ge 2 ] || usage_error "--port requires a value"
      PORT=$2
      case $PORT in '' | *[!0-9]*) usage_error "--port requires a number" ;; esac
      shift 2
      ;;
    --help)
      usage
      exit 0
      ;;
    *)
      usage_error "unknown option: $1"
      ;;
  esac
done

# Run from the directory the installer lives in (the cloned repo). When the
# script is piped in from curl it has no file of its own — stay in the
# caller's directory, which is where docker-compose.yml, .env and ./data
# belong.
if [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P) \
    || die "cannot locate the directory this installer lives in."
  cd -- "$SCRIPT_DIR"
fi

# ------------------------------------------------------------------ 2. EULA --
printf 'YKraft Landing installer\n'
printf '========================\n\n'

if [ -f LICENSE ]; then
  printf -- '--- license begin ---\n'
  cat LICENSE
  printf -- '\n--- license end ---\n\n'
else
  printf -- '--- license summary begin ---\n'
  cat <<'EULA_SUMMARY'
YKraft Landing — license in plain words:

- Personal / non-commercial use: FREE. Build and host sites for yourself,
  hobbies, and non-profits. Public pages carry a small "Built with
  YKraft Landing" attribution badge.
- Commercial use: paid. Running the product for a business, a client or
  any revenue-generating activity requires a commercial license key from
  https://ykraft.online. A commercial key removes the attribution badge
  and unlocks the custom theme editor. Keys are verified offline (no
  phone-home), can be bound to your domain, and have an expiry date.
- You own your content: everything you build lives in ./data of your
  installation — back it up, export it, it is yours.
- The software is distributed as a Docker image, without source code and
  without any warranty. The full license text ships with the product.
EULA_SUMMARY
  printf -- '--- license summary end ---\n\n'
fi

if [ "$ACCEPT_LICENSE" != true ]; then
  read -r -p "Do you accept the license? [yes/NO] " reply \
    || die "no input available — re-run interactively, or pass --accept-license."
  [ "$reply" = yes ] || die "license not accepted — installation aborted."
fi

# Usage declaration gate.
[ -z "$LICENSE_KEY_FLAG" ] || [ "$MODE_FLAG" = commercial ] \
  || usage_error "--license-key requires --commercial; $MODE_USAGE_HINT"

MODE=$MODE_FLAG
if [ -z "$MODE" ]; then
  read -r -p "Personal or commercial use? [personal/commercial] " mode_reply \
    || die "no input available — $MODE_USAGE_HINT"
  case $mode_reply in
    personal | commercial) MODE=$mode_reply ;;
    *) die "invalid choice '$mode_reply' — $MODE_USAGE_HINT" ;;
  esac
fi

LICENSE_KEY_PROMPT=""
if [ "$MODE" = commercial ] && [ -z "$LICENSE_KEY_FLAG" ]; then
  read -rs -p "License key (blank to activate later in the admin UI) " LICENSE_KEY_PROMPT \
    || die "no input available — pass --license-key, or run interactively."
  printf '\n'
fi

# ---------------------------------------------------------------- 3. docker --
has_nonroot_user() {
  awk -F: '$3 >= 1000 && $3 < 65534 { found = 1 } END { exit !found }' /etc/passwd
}

install_docker() {
  if [ "$(id -u)" -eq 0 ]; then
    if has_nonroot_user; then
      die "refusing to run the installer as root while non-root user accounts exist.
  Re-run it as your normal user (it uses sudo where needed), or install Docker
  manually and re-run: https://docs.docker.com/engine/install/"
    fi
    if [ -f /etc/debian_version ] || command -v apt-get >/dev/null 2>&1; then
      apt-get update && apt-get install -y docker.io docker-compose-v2 \
        || die "apt failed to install Docker — see https://docs.docker.com/engine/install/"
    elif command -v dnf >/dev/null 2>&1; then
      dnf install -y docker || die "dnf failed to install Docker — see https://docs.docker.com/engine/install/"
    else
      curl -fsSL https://get.docker.com | sh || die "get.docker.com failed — see https://docs.docker.com/engine/install/"
    fi
  else
    command -v sudo >/dev/null 2>&1 \
      || die "installing Docker needs root privileges, but sudo is not available.
  Install Docker manually and re-run: https://docs.docker.com/engine/install/"
    printf 'Installing Docker needs root — sudo will be used (you may be asked for your password).\n'
    if [ -f /etc/debian_version ] || command -v apt-get >/dev/null 2>&1; then
      sudo apt-get update && sudo apt-get install -y docker.io docker-compose-v2 \
        || die "apt failed to install Docker — see https://docs.docker.com/engine/install/"
    elif command -v dnf >/dev/null 2>&1; then
      sudo dnf install -y docker || die "dnf failed to install Docker — see https://docs.docker.com/engine/install/"
    else
      curl -fsSL https://get.docker.com | sudo sh || die "get.docker.com failed — see https://docs.docker.com/engine/install/"
    fi
  fi
}

if ! command -v docker >/dev/null 2>&1; then
  printf 'Docker is not installed — installing it now.\n'
  install_docker
fi
command -v docker >/dev/null 2>&1 || die "Docker is still not available — install it and re-run: https://docs.docker.com/engine/install/"

docker compose version >/dev/null 2>&1 \
  || die "Docker Compose v2 is required but not available.
  Install the compose plugin and re-run: https://docs.docker.com/compose/install/"

if ! docker info >/dev/null 2>&1; then
  {
    printf 'The Docker daemon is not running.\n'
    printf '  Start it now:   sudo systemctl start docker\n'
    printf '  Enable at boot: sudo systemctl enable docker\n'
    printf '  If you later get "permission denied" while running docker, add your\n'
    printf '  user to the docker group and log in again:\n'
    printf '    sudo usermod -aG docker "$USER"\n'
  } >&2
  die "the Docker daemon is unreachable."
fi

# ------------------------------------------------------------ 4. image load --
# Primary image source: the public Docker Hub pull (REGISTRY_IMAGE can be
# overridden, and IMAGE_TAG follows it). A local distribution-zip tarball, if
# present, wins — that keeps the unzipped-zip install path working.
shopt -s nullglob
IMAGE_TGZS=(image/ykraft-landing-*-linux-amd64.tar.gz)
shopt -u nullglob

case ${#IMAGE_TGZS[@]} in
  1)
    printf 'Loading image %s...\n' "${IMAGE_TGZS[0]}"
    docker load -i "${IMAGE_TGZS[0]}" || die "docker load failed on ${IMAGE_TGZS[0]}."
    ;;
  0)
    REGISTRY_IMAGE="${REGISTRY_IMAGE:-$REGISTRY_IMAGE_DEFAULT}"
    printf 'No local image tarball — pulling %s...\n' "$REGISTRY_IMAGE"
    docker pull "$REGISTRY_IMAGE" || die "docker pull failed for $REGISTRY_IMAGE."
    ;;
  *)
    die "expected exactly one image tarball in ./image, found ${#IMAGE_TGZS[@]}.
  Remove stale tarballs and re-run."
    ;;
esac

# --------------------------------------------------------------- 5. secrets --
env_value() {
  # env_value <KEY> → the value stored in .env (quotes stripped, empty if absent)
  local key=$1 line raw
  [ -f .env ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%"$CR"}
    case $line in
      "$key="*)
        raw=${line#"$key="}
        case $raw in
          \'*\') raw=${raw#\'}; raw=${raw%\'} ;;
          \"*\') raw=${raw#\"}; raw=${raw%\"} ;;
        esac
        printf '%s\n' "$raw"
        return 0
        ;;
    esac
  done <.env
  return 0
}

env_has_key() {
  local key=$1
  [ -f .env ] || return 1
  grep -q "^${key}=" .env
}

gen_hex32() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 32
  else
    head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n'
  fi
}

prompt_admin_password() {
  local pw1 pw2
  read -rs -p "Admin password (min 8 chars): " pw1 \
    || die "no input available — set ADMIN_PASSWORD in .env first, or run interactively."
  printf '\n'
  read -rs -p "Confirm admin password: " pw2 \
    || die "could not confirm the admin password."
  printf '\n'
  [ "$pw1" = "$pw2" ] || die "admin passwords do not match — re-run the installer."
  [ "${#pw1}" -ge 8 ] || die "admin password must be at least 8 characters."
  ADMIN_PASSWORD=$pw1
}

env_quote() {
  # env_quote <VALUE> → the KEY= line payload: raw when plain, single-quoted
  # (compose dotenv reads single quotes as literal) when it has specials.
  local v=$1
  case $v in
    *[!A-Za-z0-9._/@:+,~%=-]*)
      case $v in
        *\'*)
          die "a value contains a single quote, which cannot be stored safely in .env — choose a value without '"
          ;;
        *)
          printf "'%s'" "$v"
          ;;
      esac
      ;;
    *)
      printf '%s' "$v"
      ;;
  esac
}

write_env() {
  local tmp=.env.new line
  printf '# Generated by ykraft-landing install.sh — keep private\n' >"$tmp"
  if [ -f .env ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%"$CR"}
      case $line in
        '# Generated by ykraft-landing install.sh'*) ;;
        PORT=* | ADMIN_PASSWORD=* | SESSION_SECRET=* | SECRETS_KEY=* | PUBLIC_ORIGIN=* | LICENSE_KEY=*) ;;
        *) printf '%s\n' "$line" >>"$tmp" ;;
      esac
    done <.env
  fi
  printf 'PORT=%s\n' "$PORT" >>"$tmp"
  printf 'ADMIN_PASSWORD=%s\n' "$(env_quote "$ADMIN_PASSWORD")" >>"$tmp"
  printf 'SESSION_SECRET=%s\n' "$(env_quote "$SESSION_SECRET")" >>"$tmp"
  printf 'SECRETS_KEY=%s\n' "$(env_quote "$SECRETS_KEY")" >>"$tmp"
  printf 'PUBLIC_ORIGIN=%s\n' "$(env_quote "$PUBLIC_ORIGIN")" >>"$tmp"
  printf 'LICENSE_KEY=%s\n' "$(env_quote "$LICENSE_KEY")" >>"$tmp"
  mv -f "$tmp" .env
  chmod 600 .env
}

printf '\nConfiguring .env (secret values are never printed back).\n'

ADMIN_PASSWORD=$(env_value ADMIN_PASSWORD)
SESSION_SECRET=$(env_value SESSION_SECRET)
SECRETS_KEY=$(env_value SECRETS_KEY)

if [ -z "$ADMIN_PASSWORD" ]; then
  prompt_admin_password
else
  printf 'Reusing the existing ADMIN_PASSWORD from .env.\n'
fi

if [ -z "$SESSION_SECRET" ]; then
  SESSION_SECRET=$(gen_hex32) || die "failed to generate SESSION_SECRET (neither openssl nor /dev/urandom worked)."
  printf 'Generated SESSION_SECRET (openssl rand -hex 32).\n'
else
  printf 'Reusing the existing SESSION_SECRET from .env (sessions survive).\n'
fi

if [ -z "$SECRETS_KEY" ]; then
  SECRETS_KEY=$(gen_hex32) || die "failed to generate SECRETS_KEY (neither openssl nor /dev/urandom worked)."
  printf 'Generated SECRETS_KEY (openssl rand -hex 32).\n'
else
  printf 'Reusing the existing SECRETS_KEY from .env.\n'
fi

if env_has_key PUBLIC_ORIGIN; then
  PUBLIC_ORIGIN=$(env_value PUBLIC_ORIGIN)
  printf 'Keeping the existing PUBLIC_ORIGIN from .env.\n'
else
  printf "PUBLIC_ORIGIN is the site's public URL when it is served behind a\n"
  printf 'domain or reverse proxy (e.g. https://landing.example.com);\n'
  printf 'leave it empty for a plain local install.\n'
  read -r -p "Public origin [empty]: " PUBLIC_ORIGIN || PUBLIC_ORIGIN=""
fi

if [ -n "$LICENSE_KEY_FLAG" ]; then
  LICENSE_KEY=$LICENSE_KEY_FLAG
elif [ -n "$LICENSE_KEY_PROMPT" ]; then
  LICENSE_KEY=$LICENSE_KEY_PROMPT
elif env_has_key LICENSE_KEY; then
  LICENSE_KEY=$(env_value LICENSE_KEY)
else
  LICENSE_KEY=""
fi

write_env
printf 'Wrote .env (chmod 600).\n'

# ----------------------------------------------------------------- 6. start --
if [ ! -f docker-compose.yml ]; then
  printf 'docker-compose.yml not found here — downloading it from the deploy repo...\n'
  command -v curl >/dev/null 2>&1 \
    || die "docker-compose.yml is missing and curl is unavailable — clone https://github.com/YKraft/ykraft-landing and re-run ./install.sh from it."
  curl -fsSL "$COMPOSE_URL" -o docker-compose.yml \
    || die "could not download docker-compose.yml ($COMPOSE_URL) — clone https://github.com/YKraft/ykraft-landing and re-run ./install.sh from it."
fi

printf '\nStarting YKraft Landing...\n'
docker compose up -d || die "docker compose up -d failed — see 'docker compose logs web' for details."

# --------------------------------------------------------- 7. wait healthy --
container=$(docker compose ps -q web) || die "could not find the web container."
[ -n "$container" ] || die "the web container is not running — see 'docker compose logs web'."

HEALTHY=false
for ((i = 0; i < 60; i++)); do
  status=$(docker inspect --format '{{.State.Health.Status}}' "$container" 2>/dev/null || true)
  if [ "$status" = healthy ]; then
    HEALTHY=true
    break
  fi
  sleep 2
done

if [ "$HEALTHY" != true ]; then
  {
    printf 'The site did not report healthy within 120 seconds. Last logs:\n\n'
    docker compose logs --tail 50 web || true
    printf '\nProgress so far: license accepted, Docker ready, image loaded, .env written,\n'
    printf 'container started but not healthy. Re-run ./install.sh after fixing the cause\n'
    printf '(safe — nothing is lost), or ask for help: https://ykraft.online\n'
  } >&2
  die "health check timed out."
fi
printf 'Health check passed.\n'

# --------------------------------------------------------------- 8. summary --
URL="http://localhost:$PORT"
if [ "$MODE" = commercial ]; then
  LICENSE_LINE='commercial — verify in Settings → License'
else
  LICENSE_LINE='personal'
fi

printf '\n'
printf '✓ YKraft Landing is running\n'
printf '  URL:            %s\n' "$URL"
printf '  Admin UI:        %s/edit — log in with the admin password you set\n' "$URL"
printf '  License:         %s\n' "$LICENSE_LINE"
printf '  License later:   Settings → License in the admin UI (paste your key)\n'
printf '  Your data:       ./data (back this up — it is your whole site)\n'
printf '  Stop/start:      docker compose stop | docker compose up -d\n'
printf '  Logs:            docker compose logs -f web\n'
