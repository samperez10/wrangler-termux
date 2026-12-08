# Wrangler for Termux

Pre-packaged, SHA-256-verified [`wrangler`](https://developers.cloudflare.com/workers/wrangler/)
releases for Termux/Android (`aarch64` and `x86_64`). No `npm` required on your device.

`dev` (ARM64, bundled `workerd`), `login`, `whoami`, `d1`, `deploy`, `secret`, and `tail` work.

## Install

```sh
pkg install -y curl
curl -fsSL https://github.com/samperez10/wrangler-termux/releases/latest/download/install.sh | sh
wrangler --version
```

## Log in

```sh
wrangler login
```

Open the printed Cloudflare URL, enter the code, and approve from your phone browser or
any other device. To sign out, run `wrangler logout`.

## Local dev & deploy

```sh
cd your-worker
wrangler dev
wrangler deploy
```

## Update

`wrangler` checks for verified updates once per day on interactive runs and prompts
before updating (set `WRANGLER_TERMUX_NO_UPDATE_CHECK=1` to disable). You can also
re-run the install command anytime.

## License

MIT.
