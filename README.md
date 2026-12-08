# Wrangler for Termux

Pre-packaged [Cloudflare Wrangler](https://developers.cloudflare.com/workers/wrangler/)
releases for Termux on Android (`aarch64` and `x86_64`), including ARM64 `workerd` for
local `wrangler dev` and D1.

## Supported features

| Feature | ARM64 (`aarch64`) | x86_64 |
| --- | :---: | :---: |
| `wrangler dev` (local Workers runtime via `workerd` & Miniflare) | Yes | — |
| Cloudflare D1 (local SQLite D1 in `wrangler dev` + remote `wrangler d1`) | Yes | Remote |
| KV, R2, Durable Objects, Queues & Assets | Local + Remote | Remote |
| `wrangler dev` tunnels (`[t]` via Termux `cloudflared`) | Yes | — |
| `wrangler login` / `logout` (device-code OAuth) | Yes | Yes |
| `wrangler deploy`, `whoami`, `secret`, `tail`, `pages` | Yes | Yes |

## Install

```sh
pkg install -y curl
curl -fsSL https://github.com/samperez10/wrangler-termux/releases/latest/download/install.sh | sh
wrangler --version
```

The installer verifies the SHA-256 checksum, installs `nodejs`, `glibc`, and `cloudflared`
when needed, tests `wrangler` and `workerd`, and installs into `$PREFIX/libexec/wrangler-termux`.

## Usage

```sh
wrangler login                       # device-code OAuth login
cd your-worker
wrangler dev                         # local Workers & D1 runtime (ARM64)
wrangler dev --local-protocol https  # local dev over HTTPS
wrangler deploy                      # publish to Cloudflare
```

See the [official Wrangler documentation](https://developers.cloudflare.com/workers/wrangler/)
for commands and flags.

## How it works

- **ARM64 `workerd`:** Built with `use_tcmalloc=False` for Android's 39-bit virtual
  address space and executed via Termux's `glibc` loader.
- **Bundled archives:** SHA-256-verified `.tar.gz` packages containing Wrangler, Android
  `esbuild`, and Termux-compatible launchers.
- **OAuth login:** `wrangler login` defaults to device-code OAuth on Termux.
- **Tunnels:** Automatically wires Termux's `cloudflared` via `CLOUDFLARED_PATH`.

## Updates

GitHub Actions checks npm every 6 hours, builds new `workerd` versions when needed, runs
an ARM64 Termux smoke test, and publishes verified releases. Interactive `wrangler` runs
check for updates once per day (`WRANGLER_TERMUX_NO_UPDATE_CHECK=1` to disable).

## License

MIT.
