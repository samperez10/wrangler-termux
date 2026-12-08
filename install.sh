#!/data/data/com.termux/files/usr/bin/sh
# Wrangler for Termux/Android.
#
# Installs the official Wrangler npm package, installs a version-independent
# runtime workerd shim (there is no Android workerd binary), and creates a
# Termux-safe `wrangler` launcher with native device-code OAuth login and
# optional daily update checks.
set -eu

REPOSITORY="${WRANGLER_TERMUX_REPO:-samperez10/wrangler-termux}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
VERSION="${WRANGLER_TERMUX_VERSION:-}"
FORCE="${WRANGLER_TERMUX_FORCE:-0}"
DRY_RUN=0

fail() { printf 'wrangler-termux: %s\n' "$*" >&2; exit 1; }
say()  { printf '%s\n' "$*"; }

usage() {
    cat <<'EOF'
Usage: install.sh [--dry-run] [--force] [-h|--help]

Installs or updates Wrangler for Termux/Android.

Options:
  --dry-run                  Resolve the target version and exit without changes
  --force                    Reinstall Wrangler even if already on the target version
  -h, --help                 Show this help

Environment:
  WRANGLER_TERMUX_REPO       GitHub repository (default: samperez10/wrangler-termux)
  WRANGLER_TERMUX_VERSION    Specific Wrangler version (default: latest verified release)
  WRANGLER_TERMUX_FORCE=1    Same as --force
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --force) FORCE=1 ;;
        -h|--help) usage; exit 0 ;;
        *) fail "unknown option: $1" ;;
    esac
    shift
done

case "$PREFIX" in
    /data/data/com.termux/files/usr) ;;
    *) fail "run this installer inside Termux (PREFIX=$PREFIX)" ;;
esac
[ "$(uname -m)" = "aarch64" ] || [ "$(uname -m)" = "x86_64" ] || \
    fail "only Termux aarch64/x86_64 is supported"
command -v pkg >/dev/null 2>&1 || fail "Termux package manager not found"

resolve_version() {
    if [ -n "$VERSION" ]; then
        VERSION="${VERSION#v}"
    fi
    if [ -z "$VERSION" ] && command -v curl >/dev/null 2>&1; then
        release_json="$(curl -fsSL --connect-timeout 5 --max-time 10 \
            "https://github.com/$REPOSITORY/releases/latest/download/release.json" \
            2>/dev/null || true)"
        VERSION="$(printf '%s' "$release_json" |
            sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' |
            head -n 1)"
    fi
    if [ -z "$VERSION" ] && command -v npm >/dev/null 2>&1; then
        VERSION="$(npm view wrangler version 2>/dev/null || true)"
    fi
    printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$' || \
        fail "could not resolve a valid Wrangler version"
}

if [ "$DRY_RUN" = "1" ]; then
    resolve_version
    say "Would install Wrangler $VERSION for Termux from $REPOSITORY"
    exit 0
fi

if ! command -v curl >/dev/null 2>&1; then
    say "Installing curl..."
    pkg install -y curl || fail "could not install curl"
fi

node_meets_minimum() {
    node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=12)?0:1)' 2>/dev/null
}

if ! command -v node >/dev/null 2>&1; then
    say "Installing Node.js..."
    pkg install -y nodejs || fail "could not install Node.js"
elif ! node_meets_minimum; then
    say "Upgrading Node.js to 22.12+ (found $(node --version))..."
    pkg upgrade -y nodejs || fail "Node.js 22.12+ is required (found $(node --version)); run: pkg upgrade -y nodejs"
fi
command -v node >/dev/null 2>&1 || fail "node is not available after installation"
node_meets_minimum || fail "Node.js 22.12+ is required (found $(node --version))"
NODE_BIN="$(command -v node)"

# Recent Termux nodejs packages list npm as an optional dependency instead of
# bundling it, so install it separately when the command is missing. If the
# Termux package cannot be installed (for example a corrupted mirror package),
# fall back to the official npm tarball from the npm registry.
install_npm_from_registry() {
    if ! command -v tar >/dev/null 2>&1; then
        pkg install -y tar || return 1
    fi
    tmp="$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/wrangler-npm.XXXXXX")"
    url="$(curl -fsSL --retry 3 https://registry.npmjs.org/npm/latest |
        "$NODE_BIN" -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{process.stdout.write(JSON.parse(s).dist.tarball)})')"
    [ -n "$url" ] || { rm -rf "$tmp"; return 1; }
    curl -fsSL --retry 3 "$url" -o "$tmp/npm.tgz" || { rm -rf "$tmp"; return 1; }
    mkdir -p "$PREFIX/lib/node_modules/npm"
    rm -rf "${PREFIX:?}/lib/node_modules/npm"/*
    tar -xzf "$tmp/npm.tgz" -C "$PREFIX/lib/node_modules/npm" --strip-components=1 || { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"

    cat > "$PREFIX/bin/.npm.new" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
exec "$NODE_BIN" "$PREFIX/lib/node_modules/npm/bin/npm-cli.js" "\$@"
EOF
    cat > "$PREFIX/bin/.npx.new" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
exec "$NODE_BIN" "$PREFIX/lib/node_modules/npm/bin/npx-cli.js" "\$@"
EOF
    chmod 755 "$PREFIX/bin/.npm.new" "$PREFIX/bin/.npx.new"
    mv -f "$PREFIX/bin/.npm.new" "$PREFIX/bin/npm"
    mv -f "$PREFIX/bin/.npx.new" "$PREFIX/bin/npx"
}

if ! command -v npm >/dev/null 2>&1; then
    say "Installing npm..."
    if ! pkg install -y npm; then
        say "Termux npm package failed; installing npm from the npm registry..."
        install_npm_from_registry || fail "could not install npm"
    fi
fi
command -v npm >/dev/null 2>&1 || fail "npm is not available after installation"

resolve_version

ROOT="$(npm root -g)"
WRANGLER_PKG="$ROOT/wrangler/package.json"
WRANGLER_JS="$ROOT/wrangler/bin/wrangler.js"
INSTALLED_VERSION=""
if [ -f "$WRANGLER_PKG" ]; then
    INSTALLED_VERSION="$(WRANGLER_PKG="$WRANGLER_PKG" "$NODE_BIN" -e '
        try {
            const pkg = require(process.env.WRANGLER_PKG);
            if (pkg && typeof pkg.version === "string") process.stdout.write(pkg.version);
        } catch {}
    ' 2>/dev/null || true)"
fi

if [ "$FORCE" != "1" ] && [ "$INSTALLED_VERSION" = "$VERSION" ] && [ -f "$WRANGLER_JS" ]; then
    say "Wrangler $VERSION is already installed; refreshing Termux shim and launchers..."
else
    if [ -n "$INSTALLED_VERSION" ] && [ "$INSTALLED_VERSION" != "$VERSION" ]; then
        say "Updating Wrangler for Termux ($INSTALLED_VERSION -> $VERSION)..."
    else
        say "Installing Wrangler $VERSION for Termux..."
    fi
    npm install -g "wrangler@$VERSION" --ignore-scripts --no-audit --no-fund || \
        fail "npm install failed"
fi

[ -f "$WRANGLER_JS" ] || fail "wrangler entry point is missing: $WRANGLER_JS"

# Install a version-independent Node.js runtime preload shim so future workerd
# refactors or ESM changes cannot break Wrangler on Android/Termux.
LIBEXEC="$PREFIX/libexec/wrangler-termux"
mkdir -p "$LIBEXEC"
PRELOAD="$LIBEXEC/preload.cjs"
cat > "$LIBEXEC/.preload.cjs.new" <<'PRELOAD_JS'
"use strict";

if (process.platform === "android") {
  const fs = require("node:fs");
  const path = require("node:path");
  const Module = require("node:module");
  const { fileURLToPath } = require("node:url");

  function deriveCompatDate(version) {
    const match = /^1\.(\d{4})(\d{2})(\d{2})\./.exec(String(version || ""));
    return match ? `${match[1]}-${match[2]}-${match[3]}` : "2026-01-01";
  }

  function readWorkerdMeta(hintPath) {
    const candidates = [];
    if (hintPath) {
      let dir = path.dirname(hintPath);
      for (let i = 0; i < 4; i += 1) {
        candidates.push(path.join(dir, "package.json"));
        dir = path.dirname(dir);
      }
    }
    for (const candidate of candidates) {
      try {
        const pkg = JSON.parse(fs.readFileSync(candidate, "utf8"));
        if (pkg && pkg.name === "workerd" && typeof pkg.version === "string") {
          return {
            version: pkg.version,
            compatibilityDate: deriveCompatDate(pkg.version),
          };
        }
      } catch {}
    }
    return { version: "1.20260101.0", compatibilityDate: "2026-01-01" };
  }

  function isWorkerdRequest(request) {
    return (
      request === "workerd" ||
      /(?:^|[\\/])workerd(?:[\\/]lib[\\/]main\.m?js)?$/.test(String(request))
    );
  }

  function isAndroidWorkerdError(err) {
    const msg = String(err && err.message ? err.message : err);
    return /Unsupported platform:\s*android\b/i.test(msg) || /@cloudflare\/workerd-/i.test(msg);
  }

  // 1. CommonJS hook (all Node 22.12+ versions).
  const origLoad = Module._load;
  Module._load = function wranglerTermuxLoad(request, parent, isMain) {
    try {
      return origLoad.apply(this, arguments);
    } catch (err) {
      if (isWorkerdRequest(request) && isAndroidWorkerdError(err)) {
        let resolved = null;
        try {
          resolved = Module._resolveFilename(request, parent, isMain);
        } catch {}
        const meta = readWorkerdMeta(resolved);
        return {
          __esModule: true,
          default: "/dev/null",
          version: meta.version,
          compatibilityDate: meta.compatibilityDate,
        };
      }
      throw err;
    }
  };

  // 2. Synchronous module hook (Node 22.15+/24+): covers ESM `import("workerd")`
  // and any future pure-ESM workerd release without touching node_modules.
  if (typeof Module.registerHooks === "function") {
    Module.registerHooks({
      load(url, context, nextLoad) {
        if (url.startsWith("file://") && /\/workerd\/lib\/main\.m?js$/.test(url)) {
          try {
            const filePath = fileURLToPath(url);
            const meta = readWorkerdMeta(filePath);
            if (url.endsWith(".mjs") || context.format === "module") {
              return {
                format: "module",
                shortCircuit: true,
                source:
                  `export const version = ${JSON.stringify(meta.version)};\n` +
                  `export const compatibilityDate = ${JSON.stringify(meta.compatibilityDate)};\n` +
                  `export default "/dev/null";\n`,
              };
            }
            return {
              format: "commonjs",
              shortCircuit: true,
              source:
                `Object.defineProperty(exports, "__esModule", { value: true });\n` +
                `exports.version = ${JSON.stringify(meta.version)};\n` +
                `exports.compatibilityDate = ${JSON.stringify(meta.compatibilityDate)};\n` +
                `exports.default = "/dev/null";\n`,
            };
          } catch {}
        }
        return nextLoad(url, context);
      },
    });
  }
}
PRELOAD_JS
chmod 644 "$LIBEXEC/.preload.cjs.new"
mv -f "$LIBEXEC/.preload.cjs.new" "$PRELOAD"

# Belt-and-suspenders: also patch every global workerd/lib/main.js copy for
# direct node invocations, without failing if a future workerd layout changes
# (the runtime preload shim above handles any layout).
WORKERD_FILES="$(find "$ROOT" -path '*/workerd/lib/main.js' -type f 2>/dev/null || true)"
if [ -n "$WORKERD_FILES" ]; then
    WORKERD_FILES="$WORKERD_FILES" "$NODE_BIN" <<'NODE'
const fs = require("node:fs");
const files = (process.env.WORKERD_FILES || "").split(/\r?\n/).filter(Boolean);
const pattern = /\b(?:var|let|const)\s*\{\s*binPath\s*\}\s*=\s*generateBinPath\(\s*\)\s*;/;
const replacement =
  '/* termux-patch: no workerd binary for Android; only `wrangler dev` uses it */ var binPath; try { binPath = generateBinPath().binPath; } catch { binPath = "/dev/null"; }';
let patched = 0;
let already = 0;
let skipped = 0;
for (const file of files) {
  const source = fs.readFileSync(file, "utf8");
  if (source.includes("termux-patch")) {
    already += 1;
    continue;
  }
  if (!pattern.test(source)) {
    skipped += 1;
    continue;
  }
  fs.writeFileSync(file, source.replace(pattern, replacement));
  patched += 1;
}
if (patched > 0) console.log(`patched ${patched} workerd bootstrap file(s)`);
else if (already > 0) console.log(`workerd bootstrap already patched (${already})`);
if (skipped > 0) {
  console.log("note: workerd bootstrap layout changed; relying on runtime preload shim");
}
NODE
fi

printf '%s\n' "$VERSION" > "$LIBEXEC/.VERSION.new"
chmod 644 "$LIBEXEC/.VERSION.new"
mv -f "$LIBEXEC/.VERSION.new" "$LIBEXEC/VERSION"

BIN="$PREFIX/bin"
mkdir -p "$BIN"

# npm creates symlinks to `#!/usr/bin/env node`; Termux has no /usr/bin/env.
# Replace `wrangler` with a Termux-safe launcher that loads the runtime workerd
# shim, defaults `wrangler login` to device-code OAuth, isolates ambient
# CLOUDFLARE_API_TOKEN, and optionally checks for verified updates once a day.
LAUNCHER="$BIN/wrangler"
cat > "$BIN/.wrangler.new" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
set -eu

PREFIX="\${PREFIX:-/data/data/com.termux/files/usr}"
PRELOAD="$PRELOAD"
VERSION_FILE="$LIBEXEC/VERSION"

# Check once per day on interactive TTY runs (never on --json/version/help/login
# or piped output). A failed or offline check never blocks Wrangler startup.
if [ "\${WRANGLER_TERMUX_NO_UPDATE_CHECK:-0}" != "1" ] && [ -t 0 ] && [ -t 1 ] && command -v curl >/dev/null 2>&1; then
    skip_update_check=0
    case "\${1:-}" in
        ""|-h|--help|-v|--version|login|logout) skip_update_check=1 ;;
    esac
    if [ "\$skip_update_check" = "0" ]; then
        for arg in "\$@"; do
            case "\$arg" in
                --json|-h|--help|-v|--version) skip_update_check=1; break ;;
            esac
        done
    fi
    if [ "\$skip_update_check" = "0" ]; then
        CACHE_DIR="\${XDG_CACHE_HOME:-\$HOME/.cache}/wrangler-termux"
        STAMP="\$CACHE_DIR/update-check"
        now="\$(date +%s 2>/dev/null || echo 0)"
        checked=0
        [ ! -f "\$STAMP" ] || checked="\$(stat -c %Y "\$STAMP" 2>/dev/null || echo 0)"
        if [ "\$now" -eq 0 ] || [ \$((now - checked)) -ge 86400 ]; then
            mkdir -p "\$CACHE_DIR"
            : > "\$STAMP"
            repository="\${WRANGLER_TERMUX_REPO:-$REPOSITORY}"
            latest="\$(curl -fsSL --connect-timeout 3 --max-time 5 \
                "https://github.com/\$repository/releases/latest/download/release.json" 2>/dev/null |
                sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
            installed="\$(sed -n '1p' "\$VERSION_FILE" 2>/dev/null || true)"
            skipped="\$(sed -n '1p' "\$CACHE_DIR/skipped-version" 2>/dev/null || true)"
            if [ -n "\$latest" ] && [ -n "\$installed" ] && \
                [ "\$latest" != "\$installed" ] && [ "\$latest" != "\$skipped" ]; then
                printf 'Wrangler Termux update available: %s -> %s\n' "\$installed" "\$latest" >&2
                installer_url="https://github.com/\$repository/releases/latest/download/install.sh"
                if [ -r /dev/tty ] && [ -w /dev/tty ]; then
                    printf 'Update now? [y]es / [N]ot now / [s]kip this version: ' > /dev/tty
                    IFS= read -r update_answer < /dev/tty || update_answer=n
                    case "\$update_answer" in
                        y|Y|yes|YES|Yes)
                            updater="\$(mktemp "\${TMPDIR:-\$PREFIX/tmp}/wrangler-update.XXXXXX")"
                            if curl -fsSL --retry 3 -o "\$updater" "\$installer_url" && sh "\$updater"; then
                                rm -f "\$updater"
                                WRANGLER_TERMUX_NO_UPDATE_CHECK=1 exec "\$0" "\$@"
                            fi
                            rm -f "\$updater"
                            printf 'Wrangler update failed; continuing with %s.\n' "\$installed" >&2
                            ;;
                        s|S|skip|SKIP|Skip)
                            printf '%s\n' "\$latest" > "\$CACHE_DIR/skipped-version"
                            printf 'Skipped Wrangler %s.\n' "\$latest" >&2
                            ;;
                        *) ;;
                    esac
                else
                    printf 'Update with: curl -fsSL %s | sh\n' "\$installer_url" >&2
                fi
            fi
        fi
    fi
fi

# A CLOUDFLARE_API_TOKEN exported for other tools (for example Claude Code)
# would silently override the OAuth login. Ignore it unless the user opts in.
if [ "\${1:-}" = "login" ]; then
    unset CLOUDFLARE_API_TOKEN
    use_default_device=1
    for arg in "\$@"; do
        case "\$arg" in
            -h|--help|-v|--version|--scopes-list|--device|--no-device|--browser|--browser=*|--no-browser|--callback-host|--callback-host=*|--callback-port|--callback-port=*)
                use_default_device=0
                break
                ;;
        esac
    done
    if [ "\$use_default_device" = "1" ]; then
        shift
        exec "$NODE_BIN" --require "\$PRELOAD" "$WRANGLER_JS" login --device --browser false "\$@"
    fi
elif [ "\${1:-}" = "logout" ]; then
    unset CLOUDFLARE_API_TOKEN
elif [ -n "\${WRANGLER_CLOUDFLARE_API_TOKEN:-}" ]; then
    CLOUDFLARE_API_TOKEN="\$WRANGLER_CLOUDFLARE_API_TOKEN"
    export CLOUDFLARE_API_TOKEN
elif [ "\${WRANGLER_TERMUX_USE_API_TOKEN:-0}" != "1" ]; then
    unset CLOUDFLARE_API_TOKEN
fi
exec "$NODE_BIN" --require "\$PRELOAD" "$WRANGLER_JS" "\$@"
EOF
chmod 755 "$BIN/.wrangler.new"
mv -f "$BIN/.wrangler.new" "$LAUNCHER"

# Fix npm's secondary `wrangler2` shim if present so it also uses the launcher.
if [ -L "$BIN/wrangler2" ] || [ -e "$BIN/wrangler2" ]; then
    ln -sf "$LAUNCHER" "$BIN/wrangler2"
fi

# Backwards-compatible alias for earlier wrangler-termux guides/scripts.
LOGIN="$BIN/wrangler-login"
cat > "$BIN/.wrangler-login.new" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
# Backwards-compatible alias; plain \`wrangler login\` now uses device-code OAuth.
set -eu
unset CLOUDFLARE_API_TOKEN
exec "$LAUNCHER" login --device --browser false "\$@"
EOF
chmod 755 "$BIN/.wrangler-login.new"
mv -f "$BIN/.wrangler-login.new" "$LOGIN"

WRANGLER_TERMUX_NO_UPDATE_CHECK=1 "$LAUNCHER" --version >/dev/null || \
    fail "wrangler did not start after installation"

say "Installed: $(WRANGLER_TERMUX_NO_UPDATE_CHECK=1 "$LAUNCHER" --version | sed '/^[[:space:]]*$/d; /^─/d' | head -n 1 | sed 's/^[[:space:]]*//')"
say "OAuth login: wrangler login (uses device-code OAuth automatically on Termux)"
if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
    say "Note: CLOUDFLARE_API_TOKEN is set but ignored by wrangler by default."
    say "      Use WRANGLER_TERMUX_USE_API_TOKEN=1 to use it, or WRANGLER_CLOUDFLARE_API_TOKEN for a wrangler-only token."
fi
say "wrangler dev is not supported on Termux; login/whoami/d1/deploy/secret/tail work."
