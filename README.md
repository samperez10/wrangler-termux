# Wrangler for Termux

Run [`wrangler`](https://developers.cloudflare.com/workers/wrangler/) on
Termux/Android. The installer adds a version-independent runtime `workerd` shim
(no Android binary exists for `workerd`) and a Termux-safe `wrangler` launcher.

`login`, `whoami`, `d1`, `deploy`, `secret`, and `tail` work. `wrangler dev` does not.

## Install

```sh
pkg install -y curl
curl -fsSL https://github.com/samperez10/wrangler-termux/releases/latest/download/install.sh | sh
wrangler --version
```

Preview the target version without modifying the device:

```sh
curl -fsSL https://github.com/samperez10/wrangler-termux/releases/latest/download/install.sh -o install.sh
sh install.sh --dry-run
```

## Log in

```sh
wrangler login
```

On Termux, `wrangler login` automatically uses device-code OAuth (`--device --browser false`).
Open the printed URL and enter the code — you have five minutes and can approve from
your phone browser or any other device, with no localhost callback required.

Prefer the browser localhost callback?

```sh
wrangler login --no-device --browser false
```

The callback listens on `localhost:8976` and expires after two minutes.
`wrangler-login` is kept as a backwards-compatible alias for device-code login.

`wrangler logout` clears the local credential only. To switch accounts, pick another
account on the Cloudflare page, use a private window, or sign out of dash.cloudflare.com first.

## Deploy

```sh
cd your-worker
wrangler deploy
```

## API tokens (optional)

The launcher ignores ambient `CLOUDFLARE_API_TOKEN` by default so tokens exported for
other tools (such as Claude Code) do not silently override your OAuth login.

To opt in for one command:

```sh
WRANGLER_TERMUX_USE_API_TOKEN=1 wrangler whoami
```

Or use a Wrangler-only token:

```sh
export WRANGLER_CLOUDFLARE_API_TOKEN='...'
wrangler whoami
```

The token needs **Workers Scripts: Edit** (plus **D1: Edit** for D1 commands).

## Updates & version resilience

- GitHub Actions checks npm every six hours, runs an ARM64 Termux smoke test (including
  `deploy --dry-run` and runtime shim checks), and only publishes `release.json` when
  all checks pass.
- On interactive TTY runs, `wrangler` checks `release.json` once per day and offers
  **Yes**, **Not now**, or **Skip this version** (never during `--json`, piped output,
  or when `WRANGLER_TERMUX_NO_UPDATE_CHECK=1` is set).
- Re-running the install command updates Wrangler (or quickly refreshes the launcher if
  already on the latest verified version; pass `--force` or `WRANGLER_TERMUX_FORCE=1` to
  force a reinstall).
- The runtime preload shim (`$PREFIX/libexec/wrangler-termux/preload.cjs`) intercepts
  `workerd` Android platform errors via Node's module hooks and derives `version` and
  `compatibilityDate` directly from `workerd/package.json`, keeping Wrangler working
  even across future `workerd` refactors.

## Notes

- `wrangler` and `wrangler2` both invoke the Termux-safe launcher.
- Avoid `npx wrangler@4` or `npx --yes wrangler`, which download an unpatched copy outside
  the Termux launcher.
- OAuth credentials live in `~/.config/.wrangler/config/default.toml`.
- Upstream: [cloudflare/workers-sdk](https://github.com/cloudflare/workers-sdk)

## License

MIT.
