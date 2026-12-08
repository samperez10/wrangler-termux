#!/usr/bin/env bash
# Package Wrangler for Termux/Android into a self-contained, SHA-256-verified
# .tar.gz archive (no npm required on the target Termux device).
#
# Usage:
#   ./scripts/package-wrangler.sh <VERSION> <aarch64|x86_64> <OUTPUT_DIR> [REPOSITORY] [WORKERD_BIN]
set -euo pipefail

if [ "$#" -lt 3 ] || [ "$#" -gt 5 ]; then
    echo "Usage: $0 VERSION ARCH OUTPUT_DIR [REPOSITORY] [WORKERD_BIN]" >&2
    exit 2
fi

VERSION="${1#v}"
ARCH="$2"
OUTPUT_DIR="$3"
REPOSITORY="${4:-samperez10/wrangler-termux}"
WORKERD_BIN="${5:-}"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$ ]]; then
    echo "Invalid Wrangler version: $VERSION" >&2
    exit 1
fi

case "$ARCH" in
    aarch64)
        NPM_CPU="arm64"
        ESBUILD_PKG="@esbuild/android-arm64"
        ELF_MACHINE="AArch64"
        ;;
    x86_64)
        NPM_CPU="x64"
        ESBUILD_PKG="@esbuild/android-x64"
        ELF_MACHINE="Advanced Micro Devices X86-64"
        ;;
    *)
        echo "Unsupported Termux architecture: $ARCH (expected aarch64 or x86_64)" >&2
        exit 1
        ;;
esac

if [ -n "$WORKERD_BIN" ] && [ ! -f "$WORKERD_BIN" ]; then
    echo "Provided WORKERD_BIN does not exist: $WORKERD_BIN" >&2
    exit 1
fi

ARCHIVE="wrangler-termux-${ARCH}.tar.gz"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

STAGE="$WORK_DIR/npm-stage"
PACKAGE_DIR="$WORK_DIR/wrangler-termux"
LIBEXEC_DIR="$PACKAGE_DIR/libexec/wrangler-termux"
BIN_DIR="$PACKAGE_DIR/bin"

mkdir -p "$STAGE" "$LIBEXEC_DIR/bin" "$BIN_DIR" "$OUTPUT_DIR"

echo "Installing wrangler@$VERSION for android/$NPM_CPU..."
npm install \
    --prefix "$STAGE" \
    --os=android \
    --cpu="$NPM_CPU" \
    --ignore-scripts \
    --no-audit \
    --no-fund \
    --no-package-lock \
    "wrangler@$VERSION"

WRANGLER_JS="$STAGE/node_modules/wrangler/bin/wrangler.js"
if [ ! -f "$WRANGLER_JS" ]; then
    echo "Missing wrangler entry point after npm install: $WRANGLER_JS" >&2
    exit 1
fi

ESBUILD_BIN="$(find "$STAGE/node_modules" -path "*/${ESBUILD_PKG}/bin/esbuild" -type f -print -quit)"
if [ -z "$ESBUILD_BIN" ] || [ ! -f "$ESBUILD_BIN" ]; then
    echo "Missing Android esbuild binary ($ESBUILD_PKG) in packaged node_modules" >&2
    exit 1
fi
chmod 755 "$ESBUILD_BIN"

if head -c 2 "$ESBUILD_BIN" | grep -q '^#!'; then
    # @esbuild/android-x64 ships esbuild.wasm + a Node.js wrapper script with
    # `#!/usr/bin/env node`; rewrite the shebang for Termux and verify the wasm.
    ESBUILD_DIR="$(dirname "$(dirname "$ESBUILD_BIN")")"
    if [ ! -f "$ESBUILD_DIR/esbuild.wasm" ]; then
        echo "Expected esbuild.wasm next to wrapper $ESBUILD_BIN" >&2
        exit 1
    fi
    sed -i '1s|^#!/usr/bin/env node$|#!/data/data/com.termux/files/usr/bin/node|' "$ESBUILD_BIN"
    chmod 755 "$ESBUILD_BIN"
elif command -v readelf >/dev/null 2>&1; then
    readelf -h "$ESBUILD_BIN" | grep -q "Machine:.*${ELF_MACHINE}" || {
        echo "Unexpected ELF architecture for $ESBUILD_BIN (expected $ELF_MACHINE)" >&2
        readelf -h "$ESBUILD_BIN" >&2
        exit 1
    }
fi

# Bundle TCMalloc-free ARM64 workerd + direct Termux glibc wrapper when provided.
if [ -n "$WORKERD_BIN" ]; then
    if command -v readelf >/dev/null 2>&1; then
        readelf -h "$WORKERD_BIN" | grep -q "Machine:.*${ELF_MACHINE}" || {
            echo "Unexpected ELF architecture for $WORKERD_BIN (expected $ELF_MACHINE)" >&2
            readelf -h "$WORKERD_BIN" >&2
            exit 1
        }
    fi
    install -m 755 "$WORKERD_BIN" "$LIBEXEC_DIR/workerd.bin"
    cat > "$LIBEXEC_DIR/bin/workerd" <<'WORKERD_WRAP'
#!/data/data/com.termux/files/usr/bin/sh
set -eu
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
unset LD_PRELOAD LD_LIBRARY_PATH
export SSL_CERT_FILE="${SSL_CERT_FILE:-$PREFIX/etc/tls/cert.pem}"
export SSL_CERT_DIR="${SSL_CERT_DIR:-$PREFIX/etc/tls/certs}"
exec "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" \
    --library-path "$PREFIX/glibc/lib" \
    "$PREFIX/libexec/wrangler-termux/workerd.bin" "$@"
WORKERD_WRAP
    chmod 755 "$LIBEXEC_DIR/bin/workerd"
    sh -n "$LIBEXEC_DIR/bin/workerd"
fi

# Strip any non-Android native binaries if npm happened to include them.
find "$STAGE/node_modules/@esbuild" -mindepth 1 -maxdepth 1 -type d ! -name "android-*" -exec rm -rf {} + 2>/dev/null || true
find "$STAGE/node_modules/wrangler/node_modules/@esbuild" -mindepth 1 -maxdepth 1 -type d ! -name "android-*" -exec rm -rf {} + 2>/dev/null || true
find "$STAGE/node_modules" -path '*/@cloudflare/workerd-*' -type d -exec rm -rf {} + 2>/dev/null || true

# Version-independent runtime preload shim (handles CJS + ESM on Android even
# if future workerd releases change lib/main.js internals). When our bundled
# TCMalloc-free workerd + Termux glibc are present, points workerd at it so
# `wrangler dev` works natively; otherwise falls back to /dev/null.
cat > "$LIBEXEC_DIR/preload.cjs" <<'PRELOAD_JS'
"use strict";

if (process.platform === "android") {
  const fs = require("node:fs");
  const path = require("node:path");
  const Module = require("node:module");
  const { fileURLToPath } = require("node:url");

  function resolveWorkerdBin() {
    const prefix = process.env.PREFIX || "/data/data/com.termux/files/usr";
    const wrapper = path.join(prefix, "libexec", "wrangler-termux", "bin", "workerd");
    const binary = path.join(prefix, "libexec", "wrangler-termux", "workerd.bin");
    const loader = path.join(prefix, "glibc", "lib", "ld-linux-aarch64.so.1");
    if (fs.existsSync(wrapper) && fs.existsSync(binary) && fs.existsSync(loader)) {
      return wrapper;
    }
    return "/dev/null";
  }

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
          default: resolveWorkerdBin(),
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
            const bin = resolveWorkerdBin();
            if (url.endsWith(".mjs") || context.format === "module") {
              return {
                format: "module",
                shortCircuit: true,
                source:
                  `export const version = ${JSON.stringify(meta.version)};\n` +
                  `export const compatibilityDate = ${JSON.stringify(meta.compatibilityDate)};\n` +
                  `export default ${JSON.stringify(bin)};\n`,
              };
            }
            return {
              format: "commonjs",
              shortCircuit: true,
              source:
                `Object.defineProperty(exports, "__esModule", { value: true });\n` +
                `exports.version = ${JSON.stringify(meta.version)};\n` +
                `exports.compatibilityDate = ${JSON.stringify(meta.compatibilityDate)};\n` +
                `exports.default = ${JSON.stringify(bin)};\n`,
            };
          } catch {}
        }
        return nextLoad(url, context);
      },
    });
  }
}
PRELOAD_JS
chmod 644 "$LIBEXEC_DIR/preload.cjs"
node --check "$LIBEXEC_DIR/preload.cjs"

# Belt-and-suspenders: also patch packaged workerd/lib/main.js copies when the
# pattern matches (non-fatal if a future workerd layout changes).
WORKERD_FILES="$(find "$STAGE/node_modules" -path '*/workerd/lib/main.js' -type f 2>/dev/null || true)"
if [ -n "$WORKERD_FILES" ]; then
    WORKERD_FILES="$WORKERD_FILES" node <<'NODE'
const fs = require("node:fs");
const files = (process.env.WORKERD_FILES || "").split(/\r?\n/).filter(Boolean);
const pattern = /\b(?:var|let|const)\s*\{\s*binPath\s*\}\s*=\s*generateBinPath\(\s*\)\s*;/;
const replacement =
  '/* termux-patch */ var binPath; try { binPath = generateBinPath().binPath; } catch { var _p = process.env.PREFIX || "/data/data/com.termux/files/usr"; var _w = _p + "/libexec/wrangler-termux/bin/workerd"; binPath = require("node:fs").existsSync(_w) ? _w : "/dev/null"; }';
let patched = 0;
for (const file of files) {
  const source = fs.readFileSync(file, "utf8");
  if (source.includes("termux-patch") || !pattern.test(source)) continue;
  fs.writeFileSync(file, source.replace(pattern, replacement));
  patched += 1;
}
console.log(`Patched ${patched} packaged workerd bootstrap file(s)`);
NODE
fi

mv "$STAGE/node_modules" "$LIBEXEC_DIR/node_modules"
printf '%s\n' "$VERSION" > "$PACKAGE_DIR/VERSION"
printf '%s\n' "$VERSION" > "$LIBEXEC_DIR/VERSION"
printf '%s\n' "$ARCH" > "$PACKAGE_DIR/ARCH"
printf '%s\n' "$ARCH" > "$LIBEXEC_DIR/ARCH"

cat > "$BIN_DIR/wrangler" <<EOF
#!/data/data/com.termux/files/usr/bin/sh
set -eu

PREFIX="\${PREFIX:-/data/data/com.termux/files/usr}"
NODE_BIN="\$PREFIX/bin/node"
LIBEXEC="\$PREFIX/libexec/wrangler-termux"
PRELOAD="\$LIBEXEC/preload.cjs"
WRANGLER_JS="\$LIBEXEC/node_modules/wrangler/bin/wrangler.js"
VERSION_FILE="\$LIBEXEC/VERSION"

if [ ! -x "\$NODE_BIN" ]; then
    NODE_BIN="\$(command -v node 2>/dev/null || true)"
fi
if [ -z "\$NODE_BIN" ] || [ ! -x "\$NODE_BIN" ]; then
    printf 'wrangler: node is required; run: pkg install -y nodejs\n' >&2
    exit 127
fi
if [ ! -f "\$WRANGLER_JS" ]; then
    printf 'wrangler: missing bundled runtime: %s\n' "\$WRANGLER_JS" >&2
    exit 127
fi

# Wire bundled TCMalloc-free workerd into Miniflare/wrangler dev when available.
if [ -z "\${MINIFLARE_WORKERD_PATH:-}" ] && \
    [ -x "\$LIBEXEC/bin/workerd" ] && \
    [ -x "\$LIBEXEC/workerd.bin" ] && \
    [ -x "\$PREFIX/glibc/lib/ld-linux-aarch64.so.1" ]; then
    MINIFLARE_WORKERD_PATH="\$LIBEXEC/bin/workerd"
    export MINIFLARE_WORKERD_PATH
fi

# Wire Termux's native cloudflared into \`wrangler dev\` tunnels ([t] start tunnel).
if [ -z "\${CLOUDFLARED_PATH:-}" ] && command -v cloudflared >/dev/null 2>&1; then
    CLOUDFLARED_PATH="\$(command -v cloudflared)"
    export CLOUDFLARED_PATH
fi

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
        exec "\$NODE_BIN" --require "\$PRELOAD" "\$WRANGLER_JS" login --device --browser false "\$@"
    fi
elif [ "\${1:-}" = "logout" ]; then
    unset CLOUDFLARE_API_TOKEN
elif [ -n "\${WRANGLER_CLOUDFLARE_API_TOKEN:-}" ]; then
    CLOUDFLARE_API_TOKEN="\$WRANGLER_CLOUDFLARE_API_TOKEN"
    export CLOUDFLARE_API_TOKEN
elif [ "\${WRANGLER_TERMUX_USE_API_TOKEN:-0}" != "1" ]; then
    unset CLOUDFLARE_API_TOKEN
fi
exec "\$NODE_BIN" --require "\$PRELOAD" "\$WRANGLER_JS" "\$@"
EOF
chmod 755 "$BIN_DIR/wrangler"

cat > "$BIN_DIR/wrangler-login" <<'EOF'
#!/data/data/com.termux/files/usr/bin/sh
# Backwards-compatible alias; plain `wrangler login` now uses device-code OAuth.
set -eu
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
unset CLOUDFLARE_API_TOKEN
exec "$PREFIX/bin/wrangler" login --device --browser false "$@"
EOF
chmod 755 "$BIN_DIR/wrangler-login"

sh -n "$BIN_DIR/wrangler"
sh -n "$BIN_DIR/wrangler-login"

tar -C "$WORK_DIR" -czf "$OUTPUT_DIR/$ARCHIVE" wrangler-termux
(
    cd "$OUTPUT_DIR"
    sha256sum "$ARCHIVE" > "$ARCHIVE.sha256"
)

ls -lh "$OUTPUT_DIR/$ARCHIVE"
cat "$OUTPUT_DIR/$ARCHIVE.sha256"
