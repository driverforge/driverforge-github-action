#!/usr/bin/env bash
# Install the Driverforge CLI onto the runner and put it on PATH (tool-cache layout, so
# repeat runs don't re-download). Resolves "latest" through the release manifest,
# verifies the archive checksum, and exports `version` + `driverforge-path` outputs.
#
# LOCKSTEP: the detect / resolve / download / checksum logic here is kept
# identical to driverforge-buildkite-plugin/lib/driverforge-install.bash. Change both together.
set -euo pipefail

RELEASES_BASE="https://releases.driverforge.com/driverforge-releases/driverforge-cli"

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
  local archive="driverforge_${version}_${os}_${arch}.tar.gz"

  # tool-cache layout: $RUNNER_TOOL_CACHE/driverforge/<version>/<arch>/driverforge
  local cache_root="${RUNNER_TOOL_CACHE:-${RUNNER_TEMP:-/tmp}/.driverforge-cache}"
  local dest="${cache_root}/driverforge/${version}/${arch}"
  local bin="${dest}/driverforge"

  if [ ! -x "$bin" ]; then
    log "Installing driverforge ${version} (${os}/${arch})"
    # Intentionally not `local`: the EXIT trap fires at script scope after main
    # returns, where a local would be unbound (fatal under set -u) and the
    # tempdir would leak.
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
    [ -f "${tmp}/driverforge" ] || die "archive did not contain a 'driverforge' binary"
    mkdir -p "$dest"
    # Another job on this host may install the same version at the same time,
    # so stage the binary beside its final path and rename it into place: the
    # rename is atomic, and neither job ever sees the other's partial file.
    local staged
    staged="$(mktemp "${dest}/.driverforge.XXXXXX")"
    install -m 0755 "${tmp}/driverforge" "$staged"
    mv -f "$staged" "$bin"
  else
    log "Reusing cached driverforge ${version} (${os}/${arch})"
  fi

  echo "$dest" >>"${GITHUB_PATH:?GITHUB_PATH not set}"
  {
    echo "version=${version}"
    echo "driverforge-path=${bin}"
  } >>"${GITHUB_OUTPUT:?GITHUB_OUTPUT not set}"
  log "driverforge ${version} ready on PATH"
}

main "$@"
