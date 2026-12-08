#!/usr/bin/env bash
# Lancement G-mix sur macOS (équivalent de start.ps1) : setup au premier lancement, Docker, infrastructure,
# Ollama, compte admin, API + workers en arrière-plan, puis le jeu Godot.
#   ./scripts/start.sh [--lan] [--no-game] [--stop-infra]
#     --lan         API ouverte au réseau de la salle
#     --no-game     sans client Godot (Ctrl+C pour arrêter)
#     --stop-infra  arrête aussi les conteneurs Docker à la sortie
# Port : API_PORT du .env (8000 par défaut), ou API_PORT=8001 ./scripts/start.sh
# À la sortie (jeu fermé ou Ctrl+C) : API et workers arrêtés. Journaux : /tmp/gmix_logs/
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKEND="$ROOT/backend"
PY="$BACKEND/.venv/bin/python"
LOGS=/tmp/gmix_logs
export PYTHONUTF8=1
mkdir -p "$LOGS"

LAN=0; GAME=1; STOP_INFRA=0
for a in "$@"; do
  case "$a" in
    --lan) LAN=1 ;; --no-game) GAME=0 ;; --stop-infra) STOP_INFRA=1 ;;
    *) echo "Option inconnue : $a" >&2; exit 2 ;;
  esac
done

step() { printf '\n\033[36m==> %s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m[OK]\033[0m %s\n' "$1"; }
die()  { printf '  \033[31m[KO]\033[0m %s\n' "$1" >&2; exit 1; }
dotenv() { sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$ROOT/.env" 2>/dev/null | tail -1; }
wait_until() {  # wait_until <secondes> <quoi> <commande...>
  local t=$1 what=$2; shift 2
  for ((i = 0; i < t; i += 2)); do "$@" >/dev/null 2>&1 && return 0; sleep 2; done
  die "$what ne répond pas après ${t}s"
}

PIDS=()
cleanup() {
  [ ${#PIDS[@]} -gt 0 ] && { step 'Arrêt API et workers'; kill "${PIDS[@]}" 2>/dev/null || true; wait 2>/dev/null || true; ok 'arrêtés'; }
  [ $STOP_INFRA = 1 ] && docker compose -f "$ROOT/docker-compose.yml" down >/dev/null && ok 'conteneurs arrêtés (données conservées)'
  return 0
}
trap cleanup EXIT
trap 'exit 130' INT TERM

step 'Installation (premier lancement)'
if [ ! -f "$ROOT/.env" ]; then
  printf 'JWT_SECRET=%s\nGODOT_CONSOLE_EXE=%s\n' "$(openssl rand -base64 48 | tr '+/' '-_' | tr -d '\n')" "$(command -v godot || true)" > "$ROOT/.env"
  ok '.env créé (secret JWT aléatoire)'
fi
if [ ! -x "$PY" ]; then
  python3.14 -m venv "$BACKEND/.venv"
  "$PY" -m pip install -q --upgrade pip
  "$PY" -m pip install -q -e "$BACKEND[dev]"
  ok 'venv Python + dépendances'
fi
ok 'environnement prêt'

step 'Docker'
if ! docker version --format '{{.Server.Version}}' >/dev/null 2>&1; then
  open -a Docker
  wait_until 180 'Docker Desktop' docker version --format '{{.Server.Version}}'
fi
ok 'Docker démarré'

step 'Infrastructure (Kafka, PostgreSQL, stockage)'
docker compose -f "$ROOT/docker-compose.yml" up -d --quiet-pull 2>&1 | grep -iE 'error' || true
for c in gmix-kafka gmix-postgres gmix-storage; do
  wait_until 180 "$c" sh -c "[ \"\$(docker inspect -f '{{.State.Health.Status}}' $c)\" = healthy ]"
  ok "$c healthy"
done
(cd "$BACKEND" && "$PY" -m gmix.bootstrap > "$LOGS/bootstrap.log" 2>&1) || die "bootstrap en échec : $LOGS/bootstrap.log"
ok 'topics, buckets, migrations, domaines'

step 'Ollama'
OLLAMA_URL="$(dotenv OLLAMA_BASE_URL)"; OLLAMA_URL="${OLLAMA_URL:-http://localhost:11434}"
if ! curl -sf "$OLLAMA_URL/api/version" >/dev/null; then
  open -a Ollama
  wait_until 60 'Ollama' curl -sf "$OLLAMA_URL/api/version"
fi
for tag in $(cd "$BACKEND" && "$PY" -c "from gmix.llm.catalog import load_catalog; print('\n'.join(sorted({m.tag for m in load_catalog().models.values() if m.required})))"); do
  curl -sf "$OLLAMA_URL/api/tags" | grep -q "\"name\":\"$tag\"" || ollama pull "$tag"
done
ok "Ollama ($OLLAMA_URL), modèles requis présents"

step 'Compte administrateur'
set +e
created="$(cd "$BACKEND" && "$PY" -m gmix.tools.create_user --username admin --role admin --provisional 2>/dev/null)"
code=$?
set -e
case $code in
  0) printf '\033[33m%s\033[0m\n' "$created"; printf '  \033[33m[!!]\033[0m Notez ce mot de passe provisoire : il ne sera plus affiché.\n' ;;
  3) ok 'compte admin déjà présent' ;;  # code 3 : l'identifiant existe déjà
  *) die "création du compte admin en échec (code $code)" ;;
esac

step 'API et workers'
PORT="${API_PORT:-$(dotenv API_PORT)}"; PORT="${PORT:-8000}"
HOST=127.0.0.1; [ $LAN = 1 ] && HOST=0.0.0.0
if lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1; then
  die "port $PORT déjà occupé (lsof -nP -iTCP:$PORT) : arrêtez ce processus ou lancez API_PORT=8001 ./scripts/start.sh"
fi
cd "$BACKEND"
"$PY" -m uvicorn gmix.api.main:app --host "$HOST" --port "$PORT" > "$LOGS/api.log" 2>&1 & PIDS+=($!)
"$PY" -m gmix.workers.generation > "$LOGS/worker-generation.log" 2>&1 & PIDS+=($!)
"$PY" -m gmix.workers.rag > "$LOGS/worker-rag.log" 2>&1 & PIDS+=($!)
cd "$ROOT"
API="http://127.0.0.1:$PORT"
wait_until 90 'API' curl -sf "$API/docs"
ok "API prête : $API/docs (journaux : $LOGS)"
if [ $LAN = 1 ]; then
  for ip in $(ipconfig getifaddr en0 2>/dev/null) $(ipconfig getifaddr en1 2>/dev/null); do
    echo "  Joueurs : adresse http://$ip:$PORT à l'écran de connexion"
  done
fi

if [ $GAME = 1 ]; then
  step 'Client Godot'
  command -v godot >/dev/null || die 'godot introuvable (brew install --cask godot)'
  # Premier lancement : sans import, les class_name globales ne sont pas résolues
  [ -f "$ROOT/godot/.godot/global_script_class_cache.cfg" ] || godot --headless --path "$ROOT/godot" --import > "$LOGS/godot-import.log" 2>&1
  ok "jeu lancé : serveur $API, identifiant admin (fermer le jeu arrête tout)"
  godot --path "$ROOT/godot" -- --api="$API" > "$LOGS/godot.log" 2>&1
else
  echo "  Ctrl+C pour arrêter."
  wait
fi
