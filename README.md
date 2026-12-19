# Auckland University VPN — reliable setup

[![tests](https://github.com/JavaGT/auckland-vpn/actions/workflows/tests.yml/badge.svg)](https://github.com/JavaGT/auckland-vpn/actions/workflows/tests.yml)

## Install

### Homebrew (recommended)

```bash
# CLI
brew install javagt/tap/auckland-vpn

# Menu bar app (macOS 14+, universal binary)
brew install --cask javagt/tap/auckland-vpn
```

### One-liner (without tapping)

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/JavaGT/auckland-vpn/main/install.sh)"
```

This installs Homebrew if needed, then `openconnect` and `auckland-vpn`.
Continue with one-time setup step 2 below. To install from a local checkout,
run `./install.sh` there instead.

This replaces your flakey manual command:

```
sudo openconnect --protocol=fortinet --user=YOUR_USERNAME "connectvpn.auckland.ac.nz/client"
```

with a single, dependable command: `auckland-vpn start`.

## Menu bar app (optional)

Prefer a GUI? The optional menu bar app wraps the same `auckland-vpn`
backbone script — connect/disconnect/restart, live status, logs, and setup
(username, TOTP secret, password, and the privileged helper) from the menu
bar. It needs macOS 14 or later, changes no VPN behaviour, and can launch
at login if you enable it.

Install via Homebrew Cask:

```bash
brew install --cask javagt/tap/auckland-vpn
```

Or get it directly from the GitHub Releases page (tags named `menubar-v…`): download
`AucklandVPN.zip`, verify it, unzip, and move **Auckland VPN.app** to
/Applications. Release downloads are universal binaries (Apple Silicon and
Intel):

```bash
shasum -a 256 -c AucklandVPN.zip.sha256   # run next to the downloaded files
```

The app checks GitHub for newer `menubar-v…` releases and verifies each
update against its published SHA-256 checksum (`AucklandVPN.zip.sha256`)
before installing it.

> **Gatekeeper:** builds downloaded from GitHub are ad-hoc signed unless
> built with a Developer ID, so macOS may warn on first launch.
> Right-click the app → **Open** once to allow it.

Build it yourself from a clone (universal binary by default; `--native`
for a faster host-only build):

```bash
cd menubar && ./package.sh --zip   # writes build/AucklandVPN.zip + .sha256
```

To cut a release: bump `CFBundleShortVersionString` in
`menubar/Info.plist`, then tag and push — CI fails if the tag and
Info.plist disagree, runs the app self-tests, and uploads the zip and
its SHA-256 to the release:

```bash
git tag menubar-v1.0.1 && git push origin menubar-v1.0.1
```

## Why the old way was flakey

- **You had to type a 2FA code by hand.** If it took too long, the code
  expired and the login failed. We fix this by letting openconnect *generate*
  the code itself from a secret (it acts as your authenticator app).
- **No auto-reconnect.** If the tunnel dropped, you had to notice and reconnect
  manually. We add `--reconnect-timeout` so it recovers on its own.
- **DNS was set up inconsistently** (the usual "connected but sites won't load"
  symptom). The Homebrew `vpnc-script` already on your Mac fixes DNS properly;
  this script makes sure it's used.
- **Certificate handling.** We rely on OpenConnect's default CA verification —
  for this Homebrew build that is GnuTLS with the Mozilla root store (Homebrew
  `ca-certificates`), not the macOS Keychain (the gateway cert is from
  DigiCert). We deliberately don't pin a specific cert, because the
  university's gateway cert rotates — pinning would just break later.

## Configuration (your username)

The script does **not** contain your VPN username — set it one of two ways
before running `auckland-vpn setup` / `start`:

- **environment variable:** `export VPN_USER=yourusername` (e.g. in your shell
  profile), or
- **a private file** `~/.config/auckland-vpn/config` containing a line
  `VPN_USER=yourusername` (that file is yours and is not part of this repo).

The config file is **parsed, not executed**: only blank lines, `#comments`,
and `VPN_USER=<username>` lines are accepted — anything else is rejected with
an error naming the file and line. (`setup` will offer to write the username
there for you if it isn't set yet.)

The username value itself is limited to letters, digits, and `@ . _ -` — no
spaces or quotes. The same rule is enforced wherever the username comes from,
with small parsing differences by source: the config file trims surrounding
whitespace and strips one pair of matching quotes (`"..."` or `'...'`); the
`setup` prompt trims whitespace but accepts no quotes; the `VPN_USER`
environment variable is used verbatim. Two conflicting `VPN_USER` lines in
the config file are also rejected.

## One-time setup

1. **Install the script** — use the one-liner above, or install manually
   (no sudo needed — use your Homebrew prefix: `/opt/homebrew` on Apple
   Silicon, `/usr/local` on Intel):

   ```bash
   cp auckland-vpn /opt/homebrew/bin/auckland-vpn   # /usr/local/bin/... on Intel
   chmod +x /opt/homebrew/bin/auckland-vpn
   ```

2. **Get your TOTP secret from the university.** You chose to re-enrol a token.
   Log in to the University of Auckland MFA / identity portal, add (or reset) a
   TOTP token, and the enrolment page will show a **secret key** — a string like
   `JBSWY3DPEHPK3PXP` (sometimes shown next to the QR code). Copy that string.
   (If you'd rather keep your phone working too, export the secret from your
   current authenticator app instead — same string, both can use it.)

3. **Run the setup wizard:**

   ```bash
   auckland-vpn setup
   ```

   It will ask for:
   - the **TOTP secret** you copied in step 2 (base32-checked at entry;
     interactively you can also verify it against a current authenticator
     code before it is saved — this must be the FortiToken/VPN enrolment
     secret, not a web-login authenticator seed),
   - your **University password** (saved to your macOS Keychain — you'll get a
     system prompt to allow it; entered twice interactively so a typo isn't
     stored; if Keychain can't prompt in your shell it falls back to a
     protected file).

   It also offers an *optional* one-liner that installs a restricted,
   root-owned helper so `auckland-vpn start` runs without typing your Mac
   password. That helper is what launches the tunnel, so `start` needs it:
   if you skip this step now, `start` will tell you to run `setup-sudo`
   before it can connect.

## Daily use

```bash
auckland-vpn start      # connect (auto 2FA + auto-reconnect); verifies the
                        # tunnel really came up before saying so
auckland-vpn status     # Connected as you (pid, tunnel IP) / Connecting... /
                        # Failed: authentication loop / Not connected.
auckland-vpn log        # last 50 log lines ('auckland-vpn log -f' follows)
auckland-vpn stop       # disconnect
auckland-vpn restart    # stop, wait out the old process, start again (a
                        # survivor makes the start refuse rather than race)
auckland-vpn doctor     # check every prerequisite; OK/FIX + exact fix each
                        # (+ advisory WARNs for empty PATH entries and
                        # group/world-writable PATH components — never
                        # counted as failures)
auckland-vpn monitor    # optional watchdog that auto-heals a dead tunnel
                        # (foreground; see "Auto-heal monitor" below)
auckland-vpn diagnose   # doctor checks + failure analysis of the last attempt
auckland-vpn update     # self-update to the latest version from GitHub
```

Running bare `auckland-vpn` (or an unknown command) shows help and exits 2 —
it never touches the network implicitly.

## Certificates

We rely on OpenConnect's default CA verification — this Homebrew build uses
GnuTLS with the Mozilla root store (Homebrew `ca-certificates`), not the macOS
Keychain — and the gateway cert is from DigiCert, so certificate rotation is
handled automatically; nothing to update. Troubleshooting note: a root CA you
add to your Keychain is *not* automatically trusted here. The `auckland-vpn
pin` command still prints the current cert fingerprint if you ever want to
inspect it, but pinning is not used.

## Notes

- Works with any Homebrew layout — Apple Silicon (`/opt/homebrew`), Intel
  (`/usr/local`), or a custom prefix; the script resolves the right paths at
  startup.
- The TOTP secret lives in your macOS Keychain (service name
  `auckland-vpn-totp`), or, if Keychain couldn't be used, in
  `~/.config/auckland-vpn/totp-secret` (mode 600).
- The VPN password lives in your macOS Keychain (service name `auckland-vpn`),
  or, if Keychain couldn't be used, in `~/.config/auckland-vpn/vpn-password`
  (mode 600).
- To change either later: `auckland-vpn setup` (it re-runs the wizard).
- **Logs** live in `/private/var/log/auckland-vpn/auckland-vpn.log` — a
  file owned by *you* (mode 600) inside a **root-owned directory** created
  by `setup-sudo`. The privileged helper only ever *appends* to it; it
  never recreates or re-owns the file at runtime. Each attempt stamps a
  `==== auckland-vpn start <date> ====`
  banner and `status`/`log` read only the latest attempt, so history is
  easy to compare even though the file keeps growing.
- **Native connector:** `setup-sudo` compiles a small libopenconnect-linked
  root executable (`/private/etc/auckland-vpn/openconnect-native`) from C
  embedded in this script and installs it beside the helper. `start`/`stop`
  drive that library directly instead of spawning the Homebrew `openconnect`
  CLI: credentials come over stdin, the TOTP form callback caps token
  submissions at two, cancellation uses the library command pipe, and status
  markers are logged directly. Compiling needs the Xcode Command Line Tools
  (`clang`) and OpenConnect's headers (`brew install openconnect`); re-run
  `auckland-vpn setup-sudo` after upgrading this tool OR `openconnect`.
- **The helper reads nothing from your home directory.** At start, this
  script looks up your password and TOTP secret in the Keychain (falling back
  to the mode-600 files if needed) and hands both to the
  privileged helper over its standard input — root-side code never opens
  a user-owned path. The pidfile lives at
  `/private/etc/auckland-vpn/vpn.pid`, owned by root, mode 644. It is
  pre-created by `setup-sudo`, and the helper safely recreates it on start
  because openconnect unlinks `--pid-file` on every normal exit (including
  stop and rejected-cookie failures). Between runs it may be missing, empty,
  or hold a stopped attempt's PID — readers treat all of these as "nothing
  running", `stop` reports nothing to stop, and each start truncates it
  before launching.
- **Password limitation:** a stored password must not contain a raw
  newline character. `start` hands the password and the TOTP secret to
  the privileged helper as two newline-framed records, so a newline
  inside a password would corrupt the framing — it is rejected up front.
  Spaces, `\r`, and every other character pass through unchanged. Re-run
  `auckland-vpn setup` if you ever hit this message.
- **`start` verifies the tunnel**: it polls for connected evidence for up to
  ~15 s ("verifying . . ."), prints `Connected as <user>. Tunnel IP: ...` on
  success, and on failure dumps the last 15 log lines inline before pointing
  at `auckland-vpn log`.
- **One tunnel at a time**: starting while already connected is refused —
  use `auckland-vpn restart`, which waits out the old process first; if it
  somehow survived, the start half refuses rather than racing it.
- **Stale privileged operation locks fail closed.** If the helper is killed
  while starting or stopping, a later operation may report a stale or corrupt
  lock under `/private/etc/auckland-vpn/operation.lock`. First verify no
  `auckland-vpn` helper operation is running (the error names the holder
  pid — check it with `ps -p <pid> -o pid,command=`); then inspect and
  remove that lock directory as root (`sudo rm -rf
  /private/etc/auckland-vpn/operation.lock`) before retrying. The helper
  never reclaims it automatically because competing cleanup can allow two
  operations to run. `auckland-vpn setup-sudo` does **not** clear this lock
  (it reinstalls the helper and recreates the pidfile), so don't use it for
  lock recovery. A merely *in-progress* helper operation is different:
  `start`/`stop` wait briefly for it to finish before giving up.
- **Run the wrapper as your normal user, not with sudo.** `start`, `stop`
  and `restart` refuse a root caller: the privileged helper does the root
  step and pins the invoking uid/gid, so `sudo auckland-vpn restart`
  always fails the caller check — re-running `setup-sudo` cannot fix it.
- **After upgrading this tool, or after `brew upgrade openconnect`, re-run
  `auckland-vpn setup-sudo`.** The privileged helper embeds the log path and
  other settings at install time, and it uses its own root-owned **copy** of
  the vpnc-script (`/private/etc/auckland-vpn/vpnc-script`) that setup-sudo
  stages from Homebrew — so an old helper keeps writing to old locations and
  running an old vpnc-script until regenerated. `start` and `doctor` detect
  a stale helper (baked paths no longer match the wrapper) and say so
  instead of launching into a log the wrapper never reads; re-running
  `setup-sudo` preserves the pidfile record of a still-live tunnel.
  A same-server client started outside the wrapper (no pidfile record)
  cannot be helper-stopped: `stop` names its pid and the manual
  `sudo kill <pid>` action rather than claiming success.
- `auckland-vpn update` downloads the latest script from GitHub, checks its
  Bash syntax, then replaces the installed copy. Re-run `setup-sudo` after
  updating so the privileged helper picks up the current settings.
- **Sudo behaviour of `start`:** `start` needs the privileged helper that
  `setup-sudo` installs — without it, it exits with that exact instruction.
  Once installed, connecting is passwordless; if the helper exists but its
  passwordless rule is not active (e.g. the sudoers fragment was removed),
  `start` asks for your Mac password once (in non-interactive shells it
  explains how instead of hanging).
- **Sleep/wake:** OpenConnect retries a dropped tunnel for up to 5 minutes
  (`--reconnect-timeout=300`) — but ONLY if the FortiGate allows the old
  session cookie to be reused, which is server-dependent and often NOT the
  case. After sleep/wake (or any long network change) you may therefore need
  a **fresh authentication**: run `auckland-vpn restart`, which re-authenticates
  with your stored credentials and a brand-new TOTP code. The optional
  `monitor` command below automates exactly that.
- **Realm evidence:** on a successful login openconnect logs
  `Got login realm 'client'`. If that line is missing from an attempt,
  `auckland-vpn diagnose` flags it — that points at a realm/URL-path issue,
  not necessarily bad credentials.

## Auto-heal monitor (optional)

`auckland-vpn monitor` is a foreground watchdog for when you want the tunnel
kept up without babysitting it.

**What it does** (design: `docs/consults/reliability.md`):

- polls every 20 s using unprivileged checks only. Out of the box it checks
  the one signal it can always trust: is the pidfile PID alive and still our
  openconnect. Three finer probes — a `utun` interface carrying the tunnel
  IP, the route to a university-internal IP, and end-to-end DNS through the
  VPN resolver (vs. the system resolver) — switch on only when you configure
  `VPN_HEALTH_HOST`, `VPN_HEALTH_IP` and `VPN_DNS_SERVER` (see knobs below);
  until then those observations report `unknown` and only a dead tunnel is
  acted on;
- classifies `healthy / reconnecting / degraded / dead` with hysteresis so
  one blip never triggers action: ~90 s reconnect grace, 2 consecutive DNS
  failures before "degraded" (configured probes only), ~30 s network-settle
  grace after death/wake;
- heals a broken tunnel **only if you asked for one** — `start`/`restart`
  mark the VPN wanted-up and `stop` un-marks it, so it never resurrects a
  tunnel you intentionally stopped;
- healing reuses the existing passwordless helper grant (`helper stop`, then
  the same credential plumbing `start` uses) — **no new sudo rights**;
- backs off exponentially between restarts (30 s → … → 15 min cap); after 5
  failed attempts it opens a circuit breaker: no more starts for an hour,
  plus a macOS notification. A manual `auckland-vpn start` clears it.

**What it does NOT do:** no launchd/LaunchAgent installation, no root daemon,
no auto-start at boot. Why (per the consult): plain polling survives sleep
and network changes without private macOS event APIs, and a per-user
foreground process keeps credential access and notifications inside YOUR
login session — a root daemon would add privilege and secret-handling risk
without improving the health decision. Supervise it yourself:

```bash
nohup auckland-vpn monitor >/dev/null 2>&1 &   # start watching
pkill -f "auckland-vpn monitor"                # stop watching
auckland-vpn monitor --once                    # single check, then exit
```

Handy knobs (environment variables): `INTERVAL`, `RECONNECT_GRACE`,
`DEGRADED_THRESHOLD`, `DEGRADED_GRACE`, `NETWORK_SETTLE_GRACE`,
`MAX_RESTART_ATTEMPTS`, `CIRCUIT_COOLDOWN`, `BACKOFF_CAP`. Deep probes also
need site values: `VPN_HEALTH_HOST` (a hostname the VPN's DNS should
resolve, e.g. an internal health record), `VPN_HEALTH_IP` (a stable
university-internal IP whose route must use the tunnel), and
`VPN_DNS_SERVER` (the VPN resolver IP pushed to the tunnel). Set
`AUCKLAND_VPN_DRY_RUN=1` to log what it *would* do without ever invoking
sudo. State/counters live in `~/.local/state/auckland-vpn/`
(`monitor-state`, `monitor.log`, `monitor.lock`); `doctor` reports whether
the monitor is running and its last recorded state.

## Known limitations

- **Split DNS (upstream):** OpenConnect 9.x does not implement FortiNet's
  dedicated `<split-dns>` configuration — it logs
  `WARNING: Got split-DNS ... (not yet implemented)` and ignores it — so
  university-internal names that depend on split-DNS may not resolve even
  though the tunnel is up. No wrapper-side setting can fix this; it needs an
  upstream OpenConnect change (`docs/consults/openconnect-audit.md` §5).
- **Reconnect ≠ reauthentication:** Fortinet cookie reuse across drops is
  server-dependent — see the sleep/wake note above; plan on
  `auckland-vpn restart` doing a fresh login rather than resuming.
- **Auth-loop bound:** the native connector's auth-form callback allows at
  most two TOTP submissions (initial password once) and aborts the library
  immediately on repeated challenges, so the Fortinet re-challenge loop cannot
  spin. The shell helper still keeps its 20s connect deadline and output-reader
  SIGKILL backstop, and rollback cleans up a failed launch. `status` reports
  `Failed: authentication loop` rather than `Connecting...` forever. Repeated
  failed starts can still lock the account at the gateway — fix the stored
  credentials (check with `doctor`/`diagnose`) instead of retrying. Do not
  restart within the same 30-second TOTP window: the gateway rejects a reused
  code.

## Testing

The suite is plain Bash, no framework: `tests/run-tests.sh`. It covers static
checks (`bash -n`, ShellCheck on the wrapper AND the generated privileged
helper, plus security greps), unit tests of sourced functions, contract tests
of the sudo/helper boundary with a fake `sudo`, and integration tests against
a stubbed `openconnect` — all in private sandboxes.

Run it locally (no sudo needed):

```bash
tests/run-tests.sh          # requires bash, shellcheck and OpenConnect headers/clang
```

The staging/installer contract test compiles the embedded native connector, so
Homebrew `openconnect` and the Xcode Command Line Tools must be present
(`brew install shellcheck openconnect`). No VPN connection or root is used.

Focused iteration: `tests/run-tests.sh <substring>...` runs only the tests
whose names match (e.g. `tests/run-tests.sh monitor`).

CI runs exactly that script on a GitHub Actions macOS runner (see
`.github/workflows/tests.yml`) — no root, no network access. What is **not**
automated and stays manual-only:

- the real privileged install (`auckland-vpn setup-sudo`: root ownership,
  `/etc/sudoers.d` fragment, real `visudo`),
- macOS Keychain authorization prompts,
- connecting to the live University VPN (credentials, DNS/routes).

**Contributing:** keep changes green — run `tests/run-tests.sh` before sending
a PR; it must pass on stock macOS with Homebrew ShellCheck + OpenConnect and
the Command Line Tools installed.

## Uninstall

```bash
pkill -f "auckland-vpn monitor"                               # stop monitor
auckland-vpn stop                                            # disconnect
sudo rm /etc/sudoers.d/auckland-vpn                          # remove sudo rule
sudo rm -rf /private/etc/auckland-vpn                        # remove helper + pidfile + staged vpnc-script
sudo rm -rf /private/var/log/auckland-vpn                    # remove the log directory
security delete-generic-password -s auckland-vpn             # remove stored password
security delete-generic-password -s auckland-vpn-totp        # remove stored TOTP secret
rm -rf ~/.config/auckland-vpn ~/.local/state/auckland-vpn    # remove config + state
rm /opt/homebrew/bin/auckland-vpn                            # remove the script itself
```
