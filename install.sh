#!/data/data/com.termux/files/usr/bin/sh
# Wrangler for Termux/Android installer.
#
# Downloads a CI-verified, SHA-256-checksummed Wrangler bundle for Termux
# (no npm required on the device), tests it before activation, and atomically
# installs it into $PREFIX/libexec/wrangler-termux and $PREFIX/bin/wrangler.
set -eu

REPOSITORY="${WRANGLER_TERMUX_REPO:-samperez10/wrangler-termux}"
PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
VERSION="${WRANGLER_TERMUX_VERSION:-latest}"
LOCAL_ARCHIVE="${WRANGLER_TERMUX_ARCHIVE:-}"
FORCE="${WRANGLER_TERMUX_FORCE:-0}"
DRY_RUN=0

fail() { printf 'wrangler-termux: %s\n' "$*" >&2; exit 1; }
say()  { printf '%s\n' "$*"; }

usage() {
    cat <<'EOF'
Usage: install.sh [--dry-run] [--force] [-h|--help]

Installs or updates the latest pre-packaged Wrangler release for Termux/Android.

Options:
  --dry-run                  Preview the target release archive and exit without changes
  --force                    Reinstall even if already on the target version
  -h, --help                 Show this help

Environment:
  WRANGLER_TERMUX_REPO       GitHub repository (default: samperez10/wrangler-termux)
  WRANGLER_TERMUX_VERSION    Specific Wrangler version or "latest"
  WRANGLER_TERMUX_ARCHIVE    Install from a local wrangler-termux-<arch>.tar.gz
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

ARCH="$(uname -m)"
case "$ARCH" in
    aarch64|x86_64) ;;
    *) fail "only Termux aarch64/x86_64 is supported (found $ARCH)" ;;
esac

ARCHIVE="wrangler-termux-${ARCH}.tar.gz"
CHECKSUM="${ARCHIVE}.sha256"

if [ -n "$LOCAL_ARCHIVE" ]; then
    [ -f "$LOCAL_ARCHIVE" ] || fail "local archive not found: $LOCAL_ARCHIVE"
    BASE_URL=""
    TARGET_VERSION=""
else
    if [ "$VERSION" = "latest" ]; then
        TAG="latest"
        BASE_URL="https://github.com/$REPOSITORY/releases/latest/download"
        TARGET_VERSION=""
        if command -v curl >/dev/null 2>&1; then
            release_json="$(curl -fsSL --connect-timeout 5 --max-time 10 \
                "$BASE_URL/release.json" 2>/dev/null || true)"
            TARGET_VERSION="$(printf '%s' "$release_json" |
                sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' |
                head -n 1)"
        fi
    else
        VERSION="${VERSION#v}"
        printf '%s' "$VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$' || \
            fail "invalid Wrangler version: $VERSION"
        TAG="v$VERSION"
        TARGET_VERSION="$VERSION"
        BASE_URL="https://github.com/$REPOSITORY/releases/download/$TAG"
    fi
fi

if [ "$DRY_RUN" = "1" ]; then
    if [ -n "$LOCAL_ARCHIVE" ]; then
        say "Would install local archive $LOCAL_ARCHIVE for Termux ($ARCH)"
    elif [ -n "$TARGET_VERSION" ]; then
        say "Would install Wrangler $TARGET_VERSION ($ARCHIVE) from $BASE_URL/$ARCHIVE"
    else
        say "Would install $ARCHIVE from $BASE_URL/$ARCHIVE"
    fi
    exit 0
fi

command -v pkg >/dev/null 2>&1 || fail "Termux package manager not found"

termux_pkg_install() {
    if command -v pacman >/dev/null 2>&1 && [ ! -x "$PREFIX/bin/apt-get" ]; then
        pacman -Sy --noconfirm "$@"
    else
        pkg install -y "$@" || apt-get install -y "$@"
    fi
}

if [ -z "$LOCAL_ARCHIVE" ] && ! command -v curl >/dev/null 2>&1; then
    say "Installing curl..."
    termux_pkg_install curl || fail "could not install curl"
fi
if ! command -v sha256sum >/dev/null 2>&1 || ! command -v tar >/dev/null 2>&1; then
    say "Installing archive and checksum tools..."
    termux_pkg_install coreutils tar || fail "could not install coreutils and tar"
fi

node_meets_minimum() {
    node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>22||(a===22&&b>=12)?0:1)' 2>/dev/null
}

if ! command -v node >/dev/null 2>&1; then
    say "Installing Node.js LTS..."
    termux_pkg_install openssl nodejs-lts || termux_pkg_install openssl nodejs || fail "could not install Node.js"
else
    NODE_VER="$(node --version 2>/dev/null || true)"
    if [ -z "$NODE_VER" ]; then
        say "Node.js failed to start (likely outdated or broken Termux libraries); upgrading openssl, libicu, and Node.js..."
        termux_pkg_install openssl libicu nodejs || true
        if [ -z "$(node --version 2>/dev/null || true)" ]; then
            say "Falling back to Node.js LTS (nodejs-lts)..."
            if command -v pacman >/dev/null 2>&1 && [ ! -x "$PREFIX/bin/apt-get" ]; then
                pacman -Rdd --noconfirm nodejs 2>/dev/null || true
                pacman -Sy --noconfirm openssl nodejs-lts || true
            else
                termux_pkg_install openssl nodejs-lts || true
            fi
        fi
    elif ! node_meets_minimum; then
        say "Upgrading Node.js to 22.12+ (found $NODE_VER)..."
        termux_pkg_install openssl nodejs-lts || termux_pkg_install openssl nodejs || \
            fail "Node.js 22.12+ is required (found $NODE_VER); run: pkg upgrade -y"
    fi
fi
command -v node >/dev/null 2>&1 || fail "node is not available after installation"
NODE_VER="$(node --version 2>/dev/null || true)"
[ -n "$NODE_VER" ] || fail "node failed to execute ($(node --version 2>&1 | head -n 1)); run: pkg upgrade -y"
node_meets_minimum || fail "Node.js 22.12+ is required (found $NODE_VER)"
NODE_BIN="$(command -v node)"

# Resolve TARGET_VERSION if curl was just installed above.
if [ -z "$LOCAL_ARCHIVE" ] && [ "$VERSION" = "latest" ] && [ -z "$TARGET_VERSION" ]; then
    release_json="$(curl -fsSL --connect-timeout 5 --max-time 10 \
        "$BASE_URL/release.json" 2>/dev/null || true)"
    TARGET_VERSION="$(printf '%s' "$release_json" |
        sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' |
        head -n 1)"
fi

LIBEXEC="$PREFIX/libexec/wrangler-termux"
BIN="$PREFIX/bin"
INSTALLED_VERSION=""
if [ -f "$LIBEXEC/VERSION" ] && [ -f "$LIBEXEC/node_modules/wrangler/bin/wrangler.js" ] && [ -x "$BIN/wrangler" ]; then
    INSTALLED_VERSION="$(sed -n '1p' "$LIBEXEC/VERSION" 2>/dev/null || true)"
fi

if [ "$FORCE" != "1" ] && [ -z "$LOCAL_ARCHIVE" ] && [ -n "$TARGET_VERSION" ] && [ "$INSTALLED_VERSION" = "$TARGET_VERSION" ]; then
    if [ "$ARCH" != "aarch64" ] || [ -f "$LIBEXEC/workerd.bin" ]; then
        say "Wrangler $TARGET_VERSION is already installed (use --force to reinstall)."
        exit 0
    fi
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-$PREFIX/tmp}/wrangler-install.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT HUP INT TERM

if [ -n "$LOCAL_ARCHIVE" ]; then
    say "Using local archive $LOCAL_ARCHIVE..."
    cp "$LOCAL_ARCHIVE" "$WORK_DIR/$ARCHIVE"
    if [ -f "${LOCAL_ARCHIVE}.sha256" ]; then
        cp "${LOCAL_ARCHIVE}.sha256" "$WORK_DIR/$CHECKSUM"
        (
            cd "$WORK_DIR"
            sha256sum --check "$CHECKSUM" >/dev/null
        ) || fail "local archive checksum verification failed"
    fi
else
    if [ -n "$INSTALLED_VERSION" ] && [ -n "$TARGET_VERSION" ] && [ "$INSTALLED_VERSION" != "$TARGET_VERSION" ]; then
        say "Updating Wrangler for Termux ($INSTALLED_VERSION -> $TARGET_VERSION)..."
    elif [ -n "$TARGET_VERSION" ]; then
        say "Downloading Wrangler $TARGET_VERSION for Termux ($ARCH)..."
    else
        say "Downloading Wrangler for Termux ($ARCH)..."
    fi
    curl -fL --retry 3 -o "$WORK_DIR/$ARCHIVE" "$BASE_URL/$ARCHIVE" \
        || fail "release archive download failed ($BASE_URL/$ARCHIVE)"
    curl -fsSL --retry 3 -o "$WORK_DIR/$CHECKSUM" "$BASE_URL/$CHECKSUM" \
        || fail "release checksum download failed ($BASE_URL/$CHECKSUM)"
    (
        cd "$WORK_DIR"
        sha256sum --check "$CHECKSUM" >/dev/null
    ) || fail "release checksum verification failed"
fi

mkdir -p "$WORK_DIR/payload"
tar -xzf "$WORK_DIR/$ARCHIVE" -C "$WORK_DIR/payload" \
    || fail "could not extract release archive"

PACKAGE="$WORK_DIR/payload/wrangler-termux"
test -x "$PACKAGE/bin/wrangler" || fail "release is missing bin/wrangler"
test -x "$PACKAGE/bin/wrangler-login" || fail "release is missing bin/wrangler-login"
test -f "$PACKAGE/libexec/wrangler-termux/preload.cjs" || fail "release is missing preload.cjs"
test -f "$PACKAGE/libexec/wrangler-termux/node_modules/wrangler/bin/wrangler.js" \
    || fail "release is missing bundled wrangler runtime"

PACKAGE_VERSION="$(sed -n '1p' "$PACKAGE/VERSION" 2>/dev/null || true)"
printf '%s' "$PACKAGE_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.-]+)?$' \
    || fail "release contains an invalid Wrangler version"

PACKAGE_ARCH="$(sed -n '1p' "$PACKAGE/ARCH" 2>/dev/null || true)"
[ "$PACKAGE_ARCH" = "$ARCH" ] || fail "release archive arch mismatch (archive=$PACKAGE_ARCH, device=$ARCH)"

if [ "$FORCE" != "1" ] && [ -n "$INSTALLED_VERSION" ] && [ "$INSTALLED_VERSION" = "$PACKAGE_VERSION" ]; then
    if [ ! -f "$PACKAGE/libexec/wrangler-termux/workerd.bin" ] || [ -f "$LIBEXEC/workerd.bin" ]; then
        say "Wrangler $PACKAGE_VERSION is already installed (use --force to reinstall)."
        exit 0
    fi
fi

# On ARM64, bundled workerd runs directly via Termux's glibc loader (no proot).
if [ -f "$PACKAGE/libexec/wrangler-termux/workerd.bin" ] && [ ! -x "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" ]; then
    say "Installing Termux glibc runtime for local wrangler dev (workerd)..."
    if command -v pacman >/dev/null 2>&1 && [ ! -x "$PREFIX/bin/apt-get" ]; then
        termux_pkg_install glibc || fail "could not install Termux glibc"
    else
        termux_pkg_install glibc-repo || fail "could not enable the Termux glibc repository"
        termux_pkg_install glibc || fail "could not install Termux glibc"
    fi
fi

# Install Termux's native cloudflared so `wrangler dev` tunnels ([t]) work too.
if [ -f "$PACKAGE/libexec/wrangler-termux/workerd.bin" ] && ! command -v cloudflared >/dev/null 2>&1; then
    say "Installing cloudflared for wrangler dev tunnels..."
    termux_pkg_install cloudflared || \
        say "note: could not install cloudflared; install later with 'pkg install cloudflared' for wrangler dev tunnels"
fi

# Verify the extracted bundle starts cleanly BEFORE activating it.
"$NODE_BIN" \
    --require "$PACKAGE/libexec/wrangler-termux/preload.cjs" \
    "$PACKAGE/libexec/wrangler-termux/node_modules/wrangler/bin/wrangler.js" \
    --version >/dev/null \
    || fail "downloaded Wrangler bundle did not start"

if [ -f "$PACKAGE/libexec/wrangler-termux/workerd.bin" ] && [ -x "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" ]; then
    (
        unset LD_PRELOAD LD_LIBRARY_PATH
        "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" \
            --library-path "$PREFIX/glibc/lib" \
            "$PACKAGE/libexec/wrangler-termux/workerd.bin" --version >/dev/null
    ) || fail "bundled workerd binary did not start"
fi

mkdir -p "$PREFIX/libexec" "$BIN"
NEW_LIBEXEC="$PREFIX/libexec/.wrangler-termux.new.$$"
OLD_LIBEXEC="$PREFIX/libexec/.wrangler-termux.old.$$"
rm -rf "$NEW_LIBEXEC" "$OLD_LIBEXEC"
mv "$PACKAGE/libexec/wrangler-termux" "$NEW_LIBEXEC" 2>/dev/null || \
    cp -Rp "$PACKAGE/libexec/wrangler-termux" "$NEW_LIBEXEC"

if [ -e "$LIBEXEC" ]; then
    mv "$LIBEXEC" "$OLD_LIBEXEC"
fi
mv "$NEW_LIBEXEC" "$LIBEXEC"
rm -rf "$OLD_LIBEXEC"

install -m 755 "$PACKAGE/bin/wrangler" "$BIN/.wrangler.new.$$"
install -m 755 "$PACKAGE/bin/wrangler-login" "$BIN/.wrangler-login.new.$$"
mv -f "$BIN/.wrangler.new.$$" "$BIN/wrangler"
mv -f "$BIN/.wrangler-login.new.$$" "$BIN/wrangler-login"
ln -sf "$BIN/wrangler" "$BIN/wrangler2"

WRANGLER_TERMUX_NO_UPDATE_CHECK=1 "$BIN/wrangler" --version >/dev/null \
    || fail "wrangler did not start after activation"

say "Installed: $(WRANGLER_TERMUX_NO_UPDATE_CHECK=1 "$BIN/wrangler" --version | sed '/^[[:space:]]*$/d; /^─/d' | head -n 1 | sed 's/^[[:space:]]*//')"
say "OAuth login: wrangler login (uses device-code OAuth automatically on Termux)"
if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
    say "Note: CLOUDFLARE_API_TOKEN is set but ignored by wrangler by default."
    say "      Use WRANGLER_TERMUX_USE_API_TOKEN=1 to use it, or WRANGLER_CLOUDFLARE_API_TOKEN for a wrangler-only token."
fi
if [ -f "$LIBEXEC/workerd.bin" ] && [ -x "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" ]; then
    say "dev (workerd), login, whoami, d1, deploy, secret, and tail are ready."
else
    say "wrangler dev is only bundled on ARM64; login/whoami/d1/deploy/secret/tail work."
fi
