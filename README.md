# Wrangler for Termux (Cloudflare Workers + `workerd` on Android)

Run [Cloudflare Wrangler](https://developers.cloudflare.com/workers/wrangler/) natively on
**Termux / Android** with **full local `wrangler dev` and local D1 database support** —
no `proot`, no root, and no `npm` required on your phone.

Pre-packaged, SHA-256-verified releases for `aarch64` (ARM64) and `x86_64`, automatically
smoke-tested on ARM64 Termux and synced with upstream Cloudflare Wrangler every 6 hours.

## What works

| Feature | ARM64 (`aarch64`) | x86_64 |
| --- | :---: | :---: |
| **`wrangler dev`** (local Workers runtime via `workerd` & Miniflare) | Yes | — |
| **Cloudflare D1** (local SQLite D1 in `wrangler dev` + remote `wrangler d1`) | Yes | Remote |
| **KV, R2, Durable Objects, Queues & Assets** (local + remote) | Yes | Remote |
| **`wrangler dev` Tunnels** (`[t]` quick tunnel via Termux `cloudflared`) | Yes | — |
| **`wrangler login` / `logout`** (automatic device-code OAuth) | Yes | Yes |
| **`wrangler deploy`, `whoami`, `secret`, `tail`, `pages`** | Yes | Yes |

### Why this works where other Termux setups fail

Most Termux Wrangler workarounds stub out `workerd`, breaking `wrangler dev` and local D1
entirely. Others try running Cloudflare's prebuilt Linux `workerd` binary and crash with
`Unsupported platform: android arm64 LE` or TCMalloc's `MmapAligned() failed` on Android's
39-bit virtual address space.

**wrangler-termux** solves both:
- Compiles **ARM64 `workerd` without TCMalloc** (`use_tcmalloc=False`), so V8, Miniflare,
  and local D1 run directly via Termux's `glibc` loader at native speed (no `proot` overhead).
- Ships a self-contained, SHA-256-verified `.tar.gz` bundle with Android `esbuild` and
  Termux-safe launchers (no broken `/usr/bin/env` shebangs or flaky Termux `npm` installs).
- Defaults `wrangler login` to device-code OAuth so login works reliably on Android without
  a desktop browser or fragile `localhost:8976` callback.
- Wires Termux's native `cloudflared` automatically so `wrangler dev` tunnels (`[t]`) work.

## Install

```sh
pkg install -y curl
curl -fsSL https://github.com/samperez10/wrangler-termux/releases/latest/download/install.sh | sh
wrangler --version
```

The installer verifies the archive SHA-256 checksum, installs `nodejs`, `glibc`, and
`cloudflared` if missing, pre-tests both `wrangler` and `workerd`, and installs cleanly
into `$PREFIX/libexec/wrangler-termux`.

## Log in

```sh
wrangler login
```

Open the printed Cloudflare URL, enter the device code, and approve from your phone browser
or any other device. Run `wrangler logout` to sign out.

## Local development (Workers, D1 & HTTPS)

```sh
cd your-worker
wrangler dev
```

- Local D1 databases are stored automatically in `.wrangler/state/v3/d1/` without touching
  production data.
- Need local HTTPS (e.g. for `Secure` cookies)? Run `wrangler dev --local-protocol https`.
- Press **`[t]`** inside `wrangler dev` to open a public `trycloudflare.com` tunnel.

## Deploy

```sh
cd your-worker
wrangler deploy
```

## Updates

GitHub Actions checks npm every 6 hours, rebuilds `workerd` automatically whenever
Cloudflare bumps its version, runs an ARM64 Termux smoke test (including live `wrangler dev`),
and publishes only verified releases.

On interactive runs, `wrangler` checks for updates once per day and asks before updating
(set `WRANGLER_TERMUX_NO_UPDATE_CHECK=1` to disable). You can also re-run the install
command anytime.

## License

MIT.
