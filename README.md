> 📈 **free trading signals — daily picks** — [subscribe here](https://194-242-56-10.sslip.io/m/gh)

# smc-trading-bot

> Self-hosted crypto futures trading bot for Binance USD-M, with a regime-based strategy engine, a local web dashboard and a backtesting suite. Testnet and backtest only. Educational project. Not financial advice.

> ## ⚠️ Important notice
>
> This is an **educational and experimental project**, developed and tested in a **simulation environment (testnet)** and in **backtests with historical data**.
>
> - **It is not financial advice**, nor an investment recommendation.
> - **There is no guarantee of results.** Past backtest performance does not predict future performance — the difference between the two is often substantial.
> - Trading futures with leverage can **result in the total loss of capital**, and in some cases in losses greater than the amount deposited.
> - If you use it with a real account, **the responsibility is entirely yours**.
>
> The author accepts no liability for losses arising from the use of this software.

---

## What it does

The bot scans a set of pairs every hour, classifies the market regime from the daily chart and routes the decision to the corresponding strategy:

| Daily regime | Strategy | Logic |
|---|---|---|
| Sideways | `lateral_breakout` | Breakout from a consolidated range, with an early exit if the breakout fails |
| Bullish | `bull_smc` | Liquidity sweep followed by a break of structure, filtered by the BTC regime |
| Bearish | `bear_breakout` | Loss of consolidated support, with a stop at structure |

Open positions are managed automatically: breakeven, ATR trailing, market close when the target is reached, and invalidation of failed breakouts.

**Other features:**

- Web dashboard with candlestick chart, open positions, history and real-time event log
- Authentication with cookie session and **optional 2FA** (TOTP, compatible with Google Authenticator)
- Exchange credentials **encrypted in the database** (Fernet/AES), never in plain text
- Startup reconciliation — re-adopts open positions on the exchange and restores protective orders
- Backtesting suite with out-of-sample validation

---

## Stack

- **Python 3.12+**
- **FastAPI** + **Uvicorn** — REST API and WebSocket
- **ccxt** — connection to Binance USD-M Futures
- **pandas** / **numpy** — indicators and backtests
- **APScheduler** — hourly scan and position management every 30 s
- **SQLite** — trade history and credentials
- **cryptography** — credential encryption (Fernet) and password hashing (scrypt)
- **Lightweight Charts** — dashboard chart

---

## How to run

### 1. Requirements

- Python 3.12 or higher
- A [Binance Futures Testnet](https://testnet.binancefuture.com/) account (free)

### 2. Installation

```bash
git clone https://github.com/RHakan/smc-trading-bot.git
cd smc-trading-bot
pip install -r requirements.txt
```

### 3. Configuration

```bash
cp .env.example .env     # no Windows: copy .env.example .env
```

### 4. Generate your `APP_SECRET` (required)

`APP_SECRET` is the key that encrypts the exchange credentials in the database.
**The application will refuse to start until this step has been completed.**

Generate your own value:

```bash
python -c "import secrets; print(secrets.token_hex(32))"
```

Paste the result into `.env`, on the `APP_SECRET=` line.
> **Porque é obrigatório:** o valor que vem no `.env.example` é público — está neste
> repositório e qualquer pessoa o pode ler. Se o deixasse lá, as credenciais da exchange
> ficariam encriptadas com uma chave conhecida por todos, o que é pior do que não as
> encriptar: dá uma falsa sensação de proteção.
>
> Por isso o arranque é bloqueado se o `APP_SECRET` estiver em falta, for o valor de
> exemplo, ou tiver menos de 32 caracteres. A mensagem de erro diz exatamente o que fazer.

> **Se mudar o `APP_SECRET` mais tarde**, as credenciais já guardadas deixam de poder ser
> decifradas e têm de ser reintroduzidas pelo painel. Guarde-o em lugar seguro.

### 5. Restante configuração

No mesmo `.env`:

- **`DASHBOARD_USER` e `DASHBOARD_PASSWORD`** — usados apenas no primeiro arranque para
  semear o utilizador. Depois disso a senha vive na base de dados em hash scrypt, e pode
  remover as duas linhas do ficheiro.
- **`TRADING_MODE=testnet`** — confirme que está assim antes do primeiro arranque.

### 6. Arranque

```bash
python -m uvicorn api.main:app --host 127.0.0.1 --port 8080
```

No Windows existe também o atalho `start.bat`, que valida o ambiente e abre o navegador.

O painel fica em `http://localhost:8080`.

> **Por omissão o painel só aceita ligações desta máquina** (`127.0.0.1`). É deliberado:
> o painel dá acesso a ordens reais e às credenciais da exchange, por isso não deve estar
> acessível a mais ninguém sem que seja uma decisão consciente.

#### Expor na rede local (opcional)

Se quiser abrir o painel noutro dispositivo da sua rede — o telemóvel, por exemplo —
troque o endereço:

```bash
python -m uvicorn api.main:app --host 0.0.0.0 --port 8080
```

Ou defina `API_HOST=0.0.0.0` no `.env`. O painel passa a responder no IP local da máquina
(algo como `http://192.168.1.50:8080`).

> ⚠️ **Antes de o fazer, perceba o que está a abrir.** Com `0.0.0.0` qualquer dispositivo
> da rede chega ao painel, e com ele às suas ordens e à configuração do bot.
>
> - Em rede doméstica de confiança, e só com `TRADING_MODE=testnet`, o risco é limitado.
> - **Nunca exponha o painel diretamente à internet.** Se precisar de acesso remoto, use
>   uma VPN, ou ponha um proxy reverso com HTTPS (Caddy, nginx) à frente.
> - Ao servir por HTTPS, defina também **`SECURE_COOKIES=true`** no `.env`. Sem isso o
>   cookie de sessão viaja sem a marca `Secure` e pode ser enviado em ligações HTTP —
>   o que permitiria a alguém na mesma rede capturá-lo e entrar na sua sessão.
> - Ative o **2FA** (passo 8) antes de abrir o acesso a qualquer rede.

### 7. Ligar à exchange

No painel, abra as definições e introduza a chave e o segredo da API da testnet. Ficam
encriptados na base de dados com o `APP_SECRET`.

> Ao criar a chave na Binance, conceda apenas permissão de **Futuros**. Nunca ative
> levantamentos.

### 8. Activar o 2FA (recomendado)

No cabeçalho do painel há um ícone de cadeado. Ao clicar, aparece um código QR para
adicionar ao autenticador e oito códigos de recuperação — guarde-os.

Se perder o acesso, com o bot parado:

```bash
python -m tools.reset_auth --disable-2fa
python -m tools.reset_auth --set-password NOVA_SENHA
```

---

## Backtests

Os scripts vivem em `backtests/`. Cada um é autónomo:

```bash
python backtests/backtest_sistema_v3.py
```

No primeiro arranque descarregam as velas da Binance e guardam-nas em `backtests/cache/`
(não versionado, cerca de 200 MB quando completo).

**Metodologia usada em todos os testes:**

- Período de desenvolvimento de 5 anos + período de **validação fora da amostra** separado
- Custos de transação e derrapagem modelados em cada operação
- Entradas sempre na abertura da vela seguinte ao sinal — sem antecipação de informação
- Stop verificado antes do alvo dentro da mesma vela, e preenchimento ao preço de abertura
  quando há gap — a leitura conservadora
- Candidatos aprovados passam ainda por uma bateria de confirmação: estabilidade da
  vizinhança de parâmetros, sub-períodos, consistência ano a ano e mês a mês

---

## Desenvolver numa máquina, correr noutra (deploy)

O fluxo pensado para este projeto: **edita-se e testa-se (backtests) na máquina de
desenvolvimento**, o código vai para o GitHub, e um servidor na rede local (Linux, com
systemd) corre o bot. O `deploy.sh` liga as duas pontas.

```
máquina de dev ──git push──► GitHub ──git fetch/merge──► servidor ──► systemctl restart
```

> ⚠️ **Não corra o bot (uvicorn) nas duas máquinas com as mesmas chaves da exchange.**
> As duas abririam ordens na mesma conta, em duplicado. Na máquina de dev correm só
> os backtests.

### O que o deploy garante

- **Só viaja código, e só no sentido GitHub → servidor.** O `.env`, o `data/`
  (credenciais encriptadas, hash da senha, histórico de trades) e o `logs/` do servidor
  nunca são lidos, copiados nem enviados. O servidor nunca faz push.
- **Nada se perde.** Se o servidor tiver alterações locais em ficheiros versionados, o deploy
  para e mostra-as, sem as apagar. Antes de cada atualização é feita uma cópia consistente do
  `trades.db` em `~/backups/bot-futures/` **no próprio servidor** (ficam as 30 mais recentes).
- **O bot não fica com código partido.** O código novo é compilado e importado *antes* do
  restart. Se falhar, volta ao commit anterior e o serviço nem é tocado. Se depois do restart
  o painel não responder em 30 s, volta sozinho à versão anterior e reinicia.
- As ordens de stop/alvo vivem na exchange e continuam ativas durante os poucos segundos do
  restart. No arranque, a reconciliação readota as posições abertas.

### Configuração (uma vez)

Na máquina de desenvolvimento:

```bash
cp deploy.conf.example deploy.conf     # endereço do servidor, nome do serviço (não versionado)
git config core.hooksPath githooks     # ativa o bloqueio de segredos nos commits
```

No servidor: o projeto tem de ser um clone deste repositório, com o seu próprio `.env` e
`.venv`, e o serviço systemd configurado.

**Senhas:** o deploy funciona com login por senha. Ele pede a senha do SSH **uma vez**
(abre uma ligação e reutiliza-a em todos os passos) e, se o serviço for de sistema, a
senha do `sudo` **uma vez**, logo no início e antes de alterar qualquer coisa. Se alguma
falhar, o servidor fica exatamente como estava. Com chave SSH também funciona, sem mudar nada.

### Uso

```bash
./deploy.sh --dry-run   # mostra o que entraria no servidor, sem mudar nada
./deploy.sh             # publica o main e reinicia o bot
```

### Testar uma estratégia nova

1. `git switch -c estrategia/<nome>`
2. Código em `bot/strategies/`, registo em `bot/strategies/__init__.py`, descrição em
   `bot/strategies/meta.py`, backtest em `backtests/`.
3. Corra o backtest. Se passar nos critérios (fora da amostra, ver *Backtests*), faça merge no
   `main` e `./deploy.sh`.
4. Para escolher a estratégia ativa no servidor basta usar o painel. Não precisa de deploy.

Para desfazer uma versão publicada: `git revert <commit>` + `./deploy.sh`.

### Segredos e o hook `pre-commit`

O repositório é público. O hook em `githooks/pre-commit` bloqueia commits com `.env`, bases de
dados, chaves, logs, `deploy.conf`, e linhas que pareçam segredos (APP_SECRET real, chaves de
API, tokens do GitHub, chaves privadas).

---

## Limitações conhecidas

- **Só Binance USD-M Futures.** Não há abstração para outras exchanges.
- **Timeframe de entrada fixo em 1 hora**, definido no motor e não configurável por ficheiro.
- `MAX_TRADES_PER_DAY` é lido da configuração mas **ainda não é aplicado**.
- **Sem autenticação multiutilizador.** Foi desenhado para uma única pessoa, na sua própria
  máquina ou rede local.
- **Não exponha o painel à internet** sem colocar HTTPS à frente (proxy reverso) e definir
  `SECURE_COOKIES=true`. Por omissão escuta apenas em `127.0.0.1`; abrir à rede ou à
  internet é uma decisão consciente — ver [Expor na rede local](#expor-na-rede-local-opcional).
- Em ambientes de simulação, **as ordens condicionais da exchange nem sempre executam**.
  O bot compensa fechando a mercado ao atingir o alvo, mas convém ter isto presente ao
  interpretar resultados de testnet.
- A reconciliação no arranque depende da exchange responder; se não responder dentro do
  tempo limite, o servidor arranca na mesma e a reconciliação continua em segundo plano.

---

## Estrutura

```
bot/            motor, estratégias, indicadores, ligação à exchange, gestão de risco
api/            FastAPI — endpoints REST, WebSocket, base de dados, autenticação
dashboard/      painel web (HTML, CSS, JS)
backtests/      scripts de backtest, um por hipótese testada
config/         parâmetros de estratégias em JSON
tools/          utilitários de linha de comandos (reposição de credenciais)
scripts/        parte do deploy que corre no servidor (enviada pelo deploy.sh)
githooks/       hook pre-commit que bloqueia segredos
deploy.sh       publica o main no servidor (ver "Desenvolver numa máquina, correr noutra")
```

---

## Licença

MIT — ver `LICENSE`.


---

### 📡 Follow

free trading signals — daily picks → https://194-242-56-10.sslip.io/m/gh
