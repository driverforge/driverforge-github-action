#!/usr/bin/env bash
# Install the Anvil CLI onto the runner and put it on PATH (tool-cache layout, so
# repeat runs don't re-download). Resolves "latest" through the release manifest,
# verifies the archive checksum, and exports `version` + `anvil-path` outputs.
#
# LOCKSTEP: the detect / resolve / download / checksum logic here is kept
# identical to anvil-buildkite-plugin/lib/anvil-install.bash. Change both together.
set -euo pipefail

RELEASES_BASE="https://releases.driverforge.com/anvil-releases/anvil-cli"

log() { printf '%s\n' "$*" >&2; }
die() { printf '::error::%s\n' "$*" >&2; exit 1; }

detect_os() {
  case "$(uname -s)" in
    Linux) echo linux ;;
    Darwin) echo darwin ;;
    *) die "unsupported OS: $(uname -s) (linux/macOS runners only for now)" ;;
  esac
}

detect_arch() {
  case "$(uname -m)" in
    x86_64 | amd64) echo amd64 ;;
    aarch64 | arm64) echo arm64 ;;
    *) die "unsupported arch: $(uname -m)" ;;
  esac
}

sha256_of() { # file -> hex digest
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

resolve_version() { # requested -> concrete version (no leading v)
  local want="${1:-latest}"
  want="${want#v}"
  if [ -n "$want" ] && [ "$want" != "latest" ]; then
    echo "$want"
    return
  fi
  local manifest
  manifest="$(curl -fsSL "${RELEASES_BASE}/latest/manifest.json")" \
    || die "could not fetch latest manifest from ${RELEASES_BASE}/latest/manifest.json"
  local v
  if command -v jq >/dev/null 2>&1; then
    v="$(printf '%s' "$manifest" | jq -r '.version')"
  else
    v="$(printf '%s' "$manifest" | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  fi
  if [ -z "$v" ] || [ "$v" = "null" ]; then
    die "could not parse version from latest manifest"
  fi
  echo "$v"
}

main() {
  local os arch version
  os="$(detect_os)"
  arch="$(detect_arch)"
  version="$(resolve_version "${INPUT_VERSION:-latest}")"

  local base="${RELEASES_BASE}/v${version}"
  local archive="anvil_${version}_${os}_${arch}.tar.gz"

  # tool-cache layout: $RUNNER_TOOL_CACHE/anvil/<version>/<arch>/anvil
  local cache_root="${RUNNER_TOOL_CACHE:-${RUNNER_TEMP:-/tmp}/.anvil-cache}"
  local dest="${cache_root}/anvil/${version}/${arch}"
  local bin="${dest}/anvil"

  if [ ! -x "$bin" ]; then
    log "Installing anvil ${version} (${os}/${arch})"
    local tmp
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT

    curl -fsSL -o "${tmp}/${archive}" "${base}/${archive}" \
      || die "download failed: ${base}/${archive}"
    curl -fsSL -o "${tmp}/checksums.txt" "${base}/checksums.txt" \
      || die "checksums download failed: ${base}/checksums.txt"

    local want got
    want="$(grep " ${archive}\$" "${tmp}/checksums.txt" | awk '{print $1}' | head -n1)"
    [ -n "$want" ] || die "no checksum entry for ${archive} in checksums.txt"
    got="$(sha256_of "${tmp}/${archive}")"
    [ "$want" = "$got" ] || die "checksum mismatch for ${archive}: expected ${want}, got ${got}"

    tar -xzf "${tmp}/${archive}" -C "$tmp"
    [ -f "${tmp}/anvil" ] || die "archive did not contain an 'anvil' binary"
    mkdir -p "$dest"
    install -m 0755 "${tmp}/anvil" "$bin"
  else
    log "Reusing cached anvil ${version} (${os}/${arch})"
  fi

  echo "$dest" >>"${GITHUB_PATH:?GITHUB_PATH not set}"
  {
    echo "version=${version}"
    echo "anvil-path=${bin}"
  } >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT not set}"
  log "anvil ${version} ready on PATH"
}

main "$@"
