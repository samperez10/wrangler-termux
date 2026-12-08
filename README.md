# Wrangler for Termux

Pre-packaged, SHA-256-verified [`wrangler`](https://developers.cloudflare.com/workers/wrangler/)
releases for Termux/Android (`aarch64` and `x86_64`). No `npm` is required on
your device — only `nodejs`, `curl`, and `tar`.

Each release bundles Wrangler with Android `esbuild`, a version-independent
runtime `workerd` shim (no Android binary exists for `workerd`), and a
Termux-safe `wrangler` launcher.

`login`, `whoami`, `d1`, `deploy`, `secret`, and `tail` work. `wrangler dev` does not.

## Install

```sh
pkg install -y curl
curl -fsSL https://github.com/samperez10/wrangler-termux/releases/latest/download/install.sh | sh
wrangler --version
```

The installer:
- verifies Termux architecture (`aarch64` or `x86_64`) and ensures Node.js `22.12+`;
- downloads the matching `wrangler-termux-<arch>.tar.gz` and verifies its SHA-256 checksum;
- tests the extracted bundle before activating it;
- atomically installs into `$PREFIX/libexec/wrangler-termux` (isolated from global `npm`) and `$PREFIX/bin/wrangler`.

Preview the target release without modifying the device:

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

- GitHub Actions checks npm every six hours, packages both `aarch64` and `x86_64`
  bundles, runs an ARM64 Termux smoke test (zero `npm`, `deploy --dry-run`, and
  unpatched `workerd` shim checks), and only publishes when all checks pass.
- On interactive TTY runs, `wrangler` checks `release.json` once per day and offers
  **Yes**, **Not now**, or **Skip this version** (never during `--json`, piped output,
  or when `WRANGLER_TERMUX_NO_UPDATE_CHECK=1` is set).
- Re-running the install command updates Wrangler (skipping re-download if already on
  the target version; pass `--force` or `WRANGLER_TERMUX_FORCE=1` to force a reinstall).
- The runtime preload shim (`$PREFIX/libexec/wrangler-termux/preload.cjs`) intercepts
  `workerd` Android platform errors via Node's module hooks and derives `version` and
  `compatibilityDate` directly from `workerd/package.json`, keeping Wrangler working
  even across future `workerd` refactors.

## Project layout

```text
.github/workflows/release.yml   scheduled verification and release workflow
scripts/package-wrangler.sh     builds SHA-256-verified aarch64/x86_64 tarballs
install.sh                      checksum-verifying Termux installer (zero npm)
```

## Notes

- `wrangler` and `wrangler2` both invoke the bundled Termux launcher.
- OAuth credentials live in `~/.config/.wrangler/config/default.toml`.
- Upstream: [cloudflare/workers-sdk](https://github.com/cloudflare/workers-sdk)

## License

MIT.
