#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# deploy_remote.sh: a parte do deploy que corre NO SERVIDOR.
#
# Não se corre à mão. O ./deploy.sh (na máquina de desenvolvimento) envia este
# ficheiro pelo SSH (stdin) e executa-o lá, com os argumentos abaixo. Assim a
# versão que corre é sempre a do seu repositório local, já revista.
#
# Argumentos: REMOTE_DIR SERVICE SERVICE_SCOPE HEALTH_URL DEPLOY_BRANCH DRY_RUN
#
# GARANTIAS (cada uma tem uma verificação explícita mais abaixo):
#   1. Só código entra. O .env, o data/ (credenciais encriptadas, hash da senha,
#      histórico) e o logs/ nunca são lidos, copiados nem enviados para fora.
#   2. Nada se perde. Se houver alterações locais em ficheiros versionados, o
#      deploy PÁRA (não as apaga). Antes de mudar código, faz-se uma cópia
#      consistente do trades.db numa pasta de backups local ao servidor.
#   3. O bot não fica parado com código partido. O código novo é testado ANTES
#      do restart. Se o serviço não voltar saudável, volta-se sozinho ao commit
#      anterior e reinicia-se de novo.
#   4. O servidor nunca faz push: só faz fetch/merge do GitHub.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

REMOTE_DIR="$1"; SERVICE="$2"; SERVICE_SCOPE="$3"
HEALTH_URL="$4"; DEPLOY_BRANCH="$5"; DRY_RUN="$6"

# "~/pasta" chega como texto literal; expande-se aqui, sem eval.
case "$REMOTE_DIR" in "~/"*) REMOTE_DIR="$HOME/${REMOTE_DIR#\~/}" ;; esac

BACKUP_DIR="$HOME/backups/bot-futures"
BACKUPS_TO_KEEP=30
HEALTH_TIMEOUT_S=30

say()  { printf '  [servidor] %s\n' "$*"; }
fail() { printf '  [servidor] ERRO: %s\n' "$*" >&2; exit 1; }

# ── systemctl conforme o tipo de unidade ─────────────────────────────────────
# "system" precisa de sudo. O deploy corre com terminal (ssh -t), por isso o
# sudo pode pedir a senha. Pede-se logo no início (passo 4b), antes de mudar
# qualquer coisa, e o sudo guarda-a por uns minutos para o restart/rollback.
svc() {
    if [ "$SERVICE_SCOPE" = "user" ]; then
        systemctl --user "$@" "$SERVICE"
    else
        sudo /usr/bin/systemctl "$@" "$SERVICE"
    fi
}

# ── 0. Pasta e repositório ───────────────────────────────────────────────────
cd "$REMOTE_DIR" 2>/dev/null || fail "pasta $REMOTE_DIR não existe."
[ -d .git ] || fail "$REMOTE_DIR ainda não é um clone Git. Veja a secção 'Deploy' do README."

# ── 1. Segredos nunca rastreados pelo Git ────────────────────────────────────
# Se algum destes caminhos estivesse versionado, um pull poderia substituí-lo.
# Com esta verificação, o deploy recusa-se a continuar nesse caso.
tracked_secrets="$(git ls-files -- .env data logs '*.db' '*.sqlite' '*.sqlite3' '*.key' '*.pem' deploy.conf)"
[ -z "$tracked_secrets" ] || fail "ficheiros sensíveis estão rastreados pelo Git: $tracked_secrets"
for p in .env data/trades.db; do
    if [ -e "$p" ] && ! git check-ignore -q "$p"; then
        fail "$p existe mas NÃO está ignorado pelo .gitignore. Corrija antes de continuar."
    fi
done

# ── 2. Branch certo e sem alterações locais em ficheiros versionados ─────────
current_branch="$(git rev-parse --abbrev-ref HEAD)"
[ "$current_branch" = "$DEPLOY_BRANCH" ] \
    || fail "o servidor está no branch '$current_branch', esperado '$DEPLOY_BRANCH'."

if [ -n "$(git status --porcelain --untracked-files=no)" ]; then
    say "Há alterações LOCAIS no servidor em ficheiros versionados:"
    git status --short --untracked-files=no | sed 's/^/      /'
    fail "deploy cancelado para não as perder. Traga-as para o repositório (ver README) e tente de novo."
fi

# ── 3. O que vai mudar ───────────────────────────────────────────────────────
PREV="$(git rev-parse HEAD)"
git fetch --quiet origin "$DEPLOY_BRANCH"
TARGET="$(git rev-parse "origin/$DEPLOY_BRANCH")"

if [ "$PREV" = "$TARGET" ]; then
    say "Já está na versão mais recente ($(git log -1 --format='%h %s')). Nada a fazer."
    exit 0
fi

# Só avança se for fast-forward: o servidor não pode ter commits próprios.
git merge-base --is-ancestor "$PREV" "$TARGET" \
    || fail "o histórico do servidor divergiu do GitHub. Nada foi alterado. Resolva à mão."

say "Commits que vão entrar:"
git log --oneline "$PREV..$TARGET" | sed 's/^/      /'
say "Ficheiros alterados:"
git diff --stat "$PREV" "$TARGET" | sed 's/^/      /'

if [ "$DRY_RUN" = "1" ]; then
    say "DRY-RUN: nenhuma alteração feita no servidor."
    exit 0
fi

# ── 4a. Senha do sudo ANTES de mudar qualquer coisa ──────────────────────────
# Se a senha falhar aqui, o deploy para com o servidor exatamente como estava.
if [ "$SERVICE_SCOPE" = "system" ]; then
    say "Senha do sudo (para reiniciar o serviço):"
    sudo -v || fail "sudo recusado. Nada foi alterado."
fi

# ── 4b. Backup do trades.db (fica NO servidor) ───────────────────────────────
# Usa a API de backup do SQLite, que faz uma cópia consistente mesmo com o bot
# a escrever na base nesse momento (copiar o ficheiro com cp não é seguro).
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
if [ -f data/trades.db ]; then
    stamp="$(date +%Y%m%d_%H%M%S)"
    dest="$BACKUP_DIR/trades_${stamp}_${PREV:0:7}.db"
    ( umask 077
      .venv/bin/python - "$dest" <<'PY'
import sqlite3, sys
src = sqlite3.connect("data/trades.db")
dst = sqlite3.connect(sys.argv[1])
with dst:
    src.backup(dst)
src.close(); dst.close()
PY
    ) || fail "backup do trades.db falhou. Nada foi alterado."
    say "Backup da base: $dest"
    # Mantém só os N backups mais recentes.
    ls -1t "$BACKUP_DIR"/trades_*.db 2>/dev/null | tail -n +$((BACKUPS_TO_KEEP + 1)) | xargs -r rm -f --
fi

# ── Rollback: volta ao commit anterior ───────────────────────────────────────
# reset --keep recusa-se a descartar alterações locais (que aqui não existem,
# verificado no passo 2). O branch continua o mesmo, por isso o próximo deploy
# volta a avançar normalmente.
rollback() {
    say "A voltar ao commit anterior ${PREV:0:7}..."
    git reset --quiet --keep "$PREV"
}

# ── 5. Aplicar o código novo ─────────────────────────────────────────────────
git merge --quiet --ff-only "$TARGET"
say "Código atualizado: ${PREV:0:7} → ${TARGET:0:7}"

# Dependências: só reinstala se o requirements.txt mudou.
if ! git diff --quiet "$PREV" "$TARGET" -- requirements.txt; then
    say "requirements.txt mudou. A instalar dependências..."
    if ! .venv/bin/pip install --quiet -r requirements.txt; then
        rollback
        fail "pip install falhou. Código revertido, serviço NÃO reiniciado (continua a correr a versão antiga)."
    fi
fi

# ── 6. Teste antes do restart ────────────────────────────────────────────────
# Compila todo o código e importa a aplicação (o import valida o APP_SECRET e
# apanha erros de sintaxe/imports). Se falhar, o bot que está a correr nem
# chega a ser tocado.
if ! .venv/bin/python -m compileall -q bot api tools >/dev/null \
   || ! .venv/bin/python -c "import api.main" >/dev/null 2>&1; then
    say "Erro no código novo:"
    .venv/bin/python -c "import api.main" 2>&1 | tail -n 15 | sed 's/^/      /' || true
    rollback
    fail "teste falhou. Código revertido, serviço NÃO reiniciado (continua a correr a versão antiga)."
fi
say "Teste de import OK."

# ── 7. Restart e verificação de saúde ────────────────────────────────────────
healthy() {
    local i code
    for i in $(seq 1 "$HEALTH_TIMEOUT_S"); do
        sleep 1
        svc is-active --quiet || continue
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "$HEALTH_URL" || true)"
        [ "$code" = "200" ] && return 0
    done
    return 1
}

say "A reiniciar o serviço $SERVICE..."
restart_at="$(date '+%Y-%m-%d %H:%M:%S')"
svc restart || { rollback; fail "não consegui reiniciar o serviço (sudo pediu senha?). Código revertido."; }

if healthy; then
    say "Serviço ativo e painel a responder em $HEALTH_URL."
else
    say "O serviço não ficou saudável em ${HEALTH_TIMEOUT_S}s."
    rollback
    svc restart || true
    if healthy; then
        fail "versão nova revertida. O bot voltou a correr a versão anterior (${PREV:0:7})."
    fi
    fail "versão nova revertida, mas o serviço também não respondeu com a anterior. Verifique já: systemctl status $SERVICE"
fi

# ── 8. O motor de trading voltou a ligar? ────────────────────────────────────
# O painel a responder não quer dizer que o bot está a operar: o motor só liga
# sozinho com BOT_AUTOSTART=true. Lê-se apenas essa flag do .env (com grep, sem
# mostrar nem copiar nada) e confirma-se no log que o motor arrancou.
journal() {
    if [ "$SERVICE_SCOPE" = "user" ]; then
        journalctl --user -u "$SERVICE" --no-pager "$@" 2>/dev/null
    else
        sudo journalctl -u "$SERVICE" --no-pager "$@" 2>/dev/null
    fi
}
if grep -qiE '^BOT_AUTOSTART=(true|1|yes|sim)' .env 2>/dev/null; then
    started=0
    for _ in $(seq 1 20); do
        if journal --since "$restart_at" | grep -q "Motor ligado automaticamente"; then started=1; break; fi
        sleep 1
    done
    if [ "$started" = "1" ]; then
        say "Motor de trading ligado (BOT_AUTOSTART)."
    else
        say "AVISO: o painel está no ar, mas não vi o motor ligar em 20s. Veja o log abaixo ou ligue pelo painel."
    fi
else
    say "AVISO: BOT_AUTOSTART não está ativo no .env. O motor está PARADO até clicar 'Iniciar' no painel."
fi

# ── 9. Últimas linhas do log ─────────────────────────────────────────────────
say "Últimas linhas do log:"
journal -n 15 | sed 's/^/      /' || true
say "Deploy concluído: $(git log -1 --format='%h %s')"
