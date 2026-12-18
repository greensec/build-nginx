# Published nginx versions

Builds are produced from upstream [pkg-oss](https://github.com/nginx/pkg-oss)
tags and published to `https://greensec.github.io/build-nginx/repo`.

**Live package versions** (always current, read from the published apt
indexes): <https://greensec.github.io/build-nginx/> - or query the repo
directly:

```sh
curl -fsSL https://greensec.github.io/build-nginx/repo/dists/bullseye/main/binary-amd64/Packages \
  | grep -A1 '^Package: nginx$'
```

This file intentionally does not mirror per-release version/CVE tables -
they went stale before. Authoritative sources:

- fixed CVEs per release: upstream [CHANGES](https://nginx.org/en/CHANGES)
  (each stable release since 1.30.7 is a security release)
- what the repo currently serves: the live page above
- update automation: `scripts/check-upstream.sh` compares the full Debian
  upstream version (including the `-N` packaging revision) of the newest
  nginx.org stable release against every published suite every 6 hours and
  rebuilds + publishes automatically when behind

## Per-suite build notes

| suite | notes |
|---|---|
| jessie | debhelper 9 compat; PCRE1; OpenSSL 1.0.1 (TLS 1.2 only); sysvinit-style enablement (systemd unit file shipped but not wired up by maintainer scripts); Freexian `jessie-lts` for base-system fixes; amd64 |
| stretch | debhelper 11 via stretch-backports; OpenSSL 1.1.0 (no TLS 1.3); Freexian `stretch-lts`; amd64 |
| buster | OpenSSL 1.1.1 (TLS 1.3); no QUIC (needs OpenSSL 3.x); Freexian `buster-lts`; amd64 |
| bullseye | OpenSSL 1.1.1 (TLS 1.3); no QUIC; Freexian `bullseye-lts`; amd64 |

All suites: amd64 only, no HTTP/3 (QUIC) - it needs OpenSSL 3.x, which none
of these dists ship (nginx.org's own builds for these suites never had it
either).

## Dependency floor policy

nginx links dynamically against openssl/zlib/pcre. The packages are built
against the Freexian ELTS revisions of those libraries, and their
`Depends:` encode those exact revisions as minimums (e.g.
`libssl1.1 (>= 1.1.1w-0+deb11u9)`) rather than the bare ABI floor. apt
therefore either pulls the security-fixed libraries from the ELTS repo
alongside nginx or refuses to install - a host cannot end up running a
patched nginx on top of archive-era vulnerable openssl/zlib.
`add-repository.sh` additionally upgrades those libraries in place when the
repos are first configured.
