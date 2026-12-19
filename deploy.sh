#!/usr/bin/env bash
# 📡 free trading signals — daily picks: https://194-242-56-10.sslip.io/m/gh
# ─────────────────────────────────────────────────────────────────────────────
# deploy.sh: publica no servidor o código que já está no GitHub.
#
# Uso:
#   ./deploy.sh            publica o branch de deploy (main) no servidor
#   ./deploy.sh --dry-run  mostra o que entraria, sem mudar nada no servidor
#
# Fluxo:
#   1. Aqui: confirma que está no branch certo, sem alterações por commitar,
#      e envia os commits para o GitHub (git push).
#   2. No servidor (por SSH): corre scripts/deploy_remote.sh, que faz pull só
#      do código, testa, reinicia o serviço e volta atrás sozinho se algo falhar.
#
# O que este script NUNCA faz: ler, copiar ou enviar o .env, o data/ ou os logs
# do servidor. A única coisa que viaja é código, sempre na direção
# GitHub → servidor.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

cd "$(dirname "$0")"

say()  { printf '[deploy] %s\n' "$*"; }
fail() { printf '[deploy] ERRO: %s\n' "$*" >&2; exit 1; }

# ── Opções ───────────────────────────────────────────────────────────────────
DRY_RUN=0
case "${1:-}" in
    "")         ;;
    --dry-run)  DRY_RUN=1 ;;
    -h|--help)  sed -n '2,12p' "$0"; exit 0 ;;
    *)          fail "opção desconhecida: $1 (use --dry-run ou --help)" ;;
esac

# ── Configuração ─────────────────────────────────────────────────────────────
[ -f deploy.conf ] || fail "falta o deploy.conf. Crie-o com: cp deploy.conf.example deploy.conf"
# shellcheck source=deploy.conf.example
. ./deploy.conf
: "${SSH_HOST:?defina SSH_HOST no deploy.conf}"
: "${REMOTE_DIR:?defina REMOTE_DIR no deploy.conf}"
: "${SERVICE:?defina SERVICE no deploy.conf}"
SERVICE_SCOPE="${SERVICE_SCOPE:-system}"
HEALTH_URL="${HEALTH_URL:-http://127.0.0.1:8080/login}"
DEPLOY_BRANCH="${DEPLOY_BRANCH:-main}"
case "$SERVICE_SCOPE" in system|user) ;; *) fail "SERVICE_SCOPE tem de ser 'system' ou 'user'." ;; esac

# ── 1. Verificações locais ───────────────────────────────────────────────────
branch="$(git rev-parse --abbrev-ref HEAD)"
[ "$branch" = "$DEPLOY_BRANCH" ] \
    || fail "está no branch '$branch'. Só se publica o '$DEPLOY_BRANCH' (faça merge primeiro)."

# Alterações por commitar não chegariam ao servidor e criariam confusão
# ("testei isto, mas o servidor corre outra coisa").
if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    git status --short --untracked-files=no
    fail "há alterações por commitar. Faça commit (ou stash) antes do deploy."
fi

git fetch --quiet origin "$DEPLOY_BRANCH"
local_head="$(git rev-parse HEAD)"
remote_head="$(git rev-parse "origin/$DEPLOY_BRANCH")"

if [ "$local_head" != "$remote_head" ]; then
    if git merge-base --is-ancestor "$remote_head" "$local_head"; then
        if [ "$DRY_RUN" = "1" ]; then
            say "DRY-RUN: há commits locais por enviar ao GitHub. O servidor só vê o que já está no GitHub."
        else
            say "A enviar commits para o GitHub..."
            git push origin "$DEPLOY_BRANCH"
        fi
    else
        fail "o '$DEPLOY_BRANCH' local está atrás ou divergiu do GitHub. Faça 'git pull' primeiro."
    fi
fi

# ── 2. Execução no servidor ──────────────────────────────────────────────────
# Login por senha: abre-se UMA ligação "mestra" (pede a senha do SSH uma vez) e
# os passos seguintes reutilizam-na, sem voltar a pedir. O socket da ligação
# fica numa pasta temporária só deste utilizador e é apagado no fim.
args="$(printf '%q ' "$REMOTE_DIR" "$SERVICE" "$SERVICE_SCOPE" "$HEALTH_URL" "$DEPLOY_BRANCH" "$DRY_RUN")"

ctl_dir="$(mktemp -d)"            # mktemp -d cria com permissão 700
ctl="$ctl_dir/ssh.sock"
remote_tmp=""
cleanup() {
    if [ -S "$ctl" ]; then
        [ -n "$remote_tmp" ] && ssh -S "$ctl" "$SSH_HOST" "rm -f $remote_tmp" 2>/dev/null || true
        ssh -S "$ctl" -O exit "$SSH_HOST" 2>/dev/null || true
    fi
    rm -rf "$ctl_dir"
}
trap cleanup EXIT

say "A ligar a $SSH_HOST (senha do SSH)..."
ssh -o ConnectTimeout=10 -M -S "$ctl" -fN "$SSH_HOST" || fail "não consegui ligar a $SSH_HOST."

# Envia o script remoto para um ficheiro temporário no servidor.
remote_tmp="$(ssh -S "$ctl" "$SSH_HOST" 'tmp=$(mktemp) && cat > "$tmp" && echo "$tmp"' \
              < scripts/deploy_remote.sh)" || fail "não consegui enviar o script ao servidor."
remote_tmp="$(printf '%q' "$remote_tmp")"

# Executa com terminal (-t), para que o sudo do restart possa pedir a senha.
# O próprio comando apaga o ficheiro temporário no fim, aconteça o que acontecer.
ssh -t -S "$ctl" "$SSH_HOST" "bash $remote_tmp $args; rc=\$?; rm -f $remote_tmp; exit \$rc"
