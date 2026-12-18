#!/bin/sh
# Adds the greensec build-nginx apt repository.
# Ships nginx.org-style "nginx" packages for Debian suites that the
# official nginx.org repo dropped (jessie, stretch, buster, bullseye;
# amd64). All covered dists are EOL: Debian publishes no more security
# updates, so the Freexian Extended LTS repository is configured as well
# and the base-system libraries nginx links against are upgraded from it.
#
# The script repairs dead official mirror entries first: all supported
# suites have been moved off deb.debian.org/security.debian.org to
# archive.debian.org, and a host that still points at the live mirrors
# cannot even bootstrap wget/ca-certificates.

set -eu

if [ "$(id -u)" -ne 0 ]; then
    SUDO=sudo
else
    SUDO=
fi

log() { printf '%s\n' "$*"; }

# --- distribution detection ----------------------------------------------
# jessie's /etc/os-release predates VERSION_CODENAME - fall back to the
# parenthesized codename in VERSION ("8 (jessie)").
if [ -r /etc/os-release ]; then
    # shellcheck source=/dev/null
    . /etc/os-release
    DISTRO_ID="${ID:-}"
    CODENAME="${VERSION_CODENAME:-}"
    if [ -z "$CODENAME" ] && [ -n "${VERSION:-}" ]; then
        CODENAME=$(printf '%s\n' "$VERSION" | sed -n 's/.*(\([^()]*\)).*/\1/p')
    fi
else
    DISTRO_ID=
    CODENAME=
fi

case "${DISTRO_ID}:${CODENAME}" in
    debian:jessie|debian:stretch|debian:buster|debian:bullseye)
        ;;
    *)
        echo "Unsupported distribution: ${DISTRO_ID:-?}:${CODENAME:-?}" >&2
        echo "This repository ships debian:jessie, debian:stretch, debian:buster and debian:bullseye (amd64)." >&2
        exit 1
        ;;
esac

# --- repair dead EOL mirrors ----------------------------------------------
# The supported suites only exist on archive.debian.org now. Rewrite the
# official mirror hosts in-place (a backup is kept next to each file) and
# drop -updates lines where that suite is not part of the archive (jessie,
# stretch) - a 404 there breaks the whole apt-get update. Lines pointing at
# third-party mirrors are left untouched.
rewrite_sources() {
    drop_updates=
    case "$CODENAME" in
        jessie|stretch) drop_updates="-e /${CODENAME}-updates/d" ;;
    esac
    for f in /etc/apt/sources.list /etc/apt/sources.list.d/*.list; do
        [ -f "$f" ] || continue
        tmp=$(mktemp)
        # shellcheck disable=SC2086
        sed -e 's|deb\.debian\.org/debian-security|archive.debian.org/debian-security|g' \
            -e 's|security\.debian\.org/debian-security|archive.debian.org/debian-security|g' \
            -e 's|security\.debian\.org/|archive.debian.org/debian-security/|g' \
            -e 's|security\.debian\.org |archive.debian.org/debian-security |g' \
            -e 's|deb\.debian\.org/debian|archive.debian.org/debian|g' \
            -e 's|httpredir\.debian\.org/debian|archive.debian.org/debian|g' \
            -e 's|ftp\.debian\.org/debian|archive.debian.org/debian|g' \
            $drop_updates "$f" >"$tmp"
        if ! cmp -s "$tmp" "$f" 2>/dev/null; then
            $SUDO cp -a "$f" "${f}.greensec-backup"
            $SUDO cp "$tmp" "$f"
            log "rewrote dead Debian mirrors in $f -> archive.debian.org (backup: ${f}.greensec-backup)"
        fi
        rm -f "$tmp"
    done
}

log "==> checking apt sources for dead EOL mirrors"
rewrite_sources

# --- bootstrap -------------------------------------------------------------
# apt-transport-https: apt in jessie (1.0) and stretch (1.4) has no
# built-in https method, and both repos below are https-only. The initial
# update runs against plain-http archive.debian.org; tolerate failure here
# (unrelated third-party sources may be broken) - the install step fails
# loudly enough if the archive itself is unreachable.
log "==> installing bootstrap packages"
if ! $SUDO apt-get update -qq; then
    echo "warning: initial apt-get update reported errors - continuing with bootstrap install" >&2
fi
bootstrap="ca-certificates wget"
case "$CODENAME" in
    jessie|stretch) bootstrap="$bootstrap apt-transport-https" ;;
esac
# shellcheck disable=SC2086
$SUDO apt-get install -y --no-install-recommends $bootstrap

# --- signing keys ----------------------------------------------------------
# Binary keyrings: required for jessie's gpgv1 (cannot parse ascii armor),
# accepted by signed-by everywhere else. Must be world-readable - apt
# verifies signatures as the unprivileged _apt user.
log "==> installing repository signing keys"
KEYRING=/usr/share/keyrings/greensec-build-nginx.gpg
ELTS_KEYRING=/usr/share/keyrings/freexian-elts.gpg
$SUDO install -m0755 -d /usr/share/keyrings
$SUDO wget -q -O "${KEYRING}.tmp" https://greensec.github.io/build-nginx/public.gpg
$SUDO wget -q -O "${ELTS_KEYRING}.tmp" https://deb.freexian.com/extended-lts/archive-key.gpg
$SUDO install -m0644 "${KEYRING}.tmp" "${KEYRING}"
$SUDO install -m0644 "${ELTS_KEYRING}.tmp" "${ELTS_KEYRING}"
$SUDO rm -f "${KEYRING}.tmp" "${ELTS_KEYRING}.tmp"

# --- apt sources -----------------------------------------------------------
log "==> adding build-nginx and Freexian ELTS repositories"
SOURCE_NAME=greensec-build-nginx

if [ "$CODENAME" = jessie ]; then
    # apt 1.0 has no signed-by/deb822 support - keyring drop-ins in
    # trusted.gpg.d and plain deb lines are the only mechanism
    $SUDO install -m0644 "${KEYRING}" "/etc/apt/trusted.gpg.d/${SOURCE_NAME}.gpg"
    $SUDO install -m0644 "${ELTS_KEYRING}" /etc/apt/trusted.gpg.d/freexian-elts.gpg
    $SUDO tee "/etc/apt/sources.list.d/${SOURCE_NAME}.list" >/dev/null <<EOF
deb https://greensec.github.io/build-nginx/repo ${CODENAME} main
EOF
    $SUDO tee /etc/apt/sources.list.d/freexian-elts.list >/dev/null <<EOF
deb https://deb.freexian.com/extended-lts ${CODENAME}-lts main contrib non-free
EOF
else
    $SUDO tee "/etc/apt/sources.list.d/${SOURCE_NAME}.list" >/dev/null <<EOF
deb [signed-by=${KEYRING} arch=amd64] https://greensec.github.io/build-nginx/repo ${CODENAME} main
EOF
    $SUDO tee /etc/apt/sources.list.d/freexian-elts.list >/dev/null <<EOF
deb [signed-by=${ELTS_KEYRING}] https://deb.freexian.com/extended-lts ${CODENAME}-lts main contrib non-free
EOF
fi

$SUDO apt-get update

# --- base-system security updates -------------------------------------------
# The nginx packages are built against the ELTS library variants, but their
# Depends only encode ABI minimums - pull the actual security-fixed library
# revisions now so the host does not keep running archive-era openssl/zlib.
# Only upgrades already-installed packages; anything missing comes in at
# the newest version automatically when nginx is installed later.
log "==> upgrading base-system security libraries from ELTS"
case "$CODENAME" in
    jessie) sec_libs="libssl1.0.0 openssl zlib1g libpcre3 ca-certificates wget" ;;
    *)      sec_libs="libssl1.1 openssl zlib1g libpcre2-8-0 ca-certificates wget" ;;
esac
upgrade=
for p in $sec_libs; do
    if dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null | grep -qx installed; then
        upgrade="$upgrade $p"
    fi
done
if [ -n "$upgrade" ]; then
    # shellcheck disable=SC2086
    $SUDO apt-get install -y --only-upgrade $upgrade
fi

log ""
log "Done. Install or upgrade nginx with:  apt-get install nginx"
