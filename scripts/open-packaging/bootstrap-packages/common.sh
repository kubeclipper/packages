#!/usr/bin/env bash

set -euo pipefail

KC_BOOTSTRAP_COMMON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$KC_BOOTSTRAP_COMMON_DIR/../../.." && pwd)"
DEFAULT_REGISTRY_PREFIX="ghcr.io/kubeclipper"

# Keep package archives clean when scripts are run from macOS developer
# machines. BSD tar otherwise may add AppleDouble files such as ._etcd.
export COPYFILE_DISABLE=1
export COPY_EXTENDED_ATTRIBUTES_DISABLE=1

die() {
  echo "error: $*" >&2
  exit 1
}

need_value() {
  [[ $# -ge 2 && -n "$2" ]] || die "$1 requires a value"
}

download() {
  local url=$1
  local dst=$2
  local retries="${KC_DOWNLOAD_RETRIES:-3}"
  local connect_timeout="${KC_DOWNLOAD_CONNECT_TIMEOUT:-20}"
  local max_time="${KC_DOWNLOAD_MAX_TIME:-900}"
  local partial="${dst}.part"

  mkdir -p "$(dirname "$dst")"
  if command -v curl >/dev/null 2>&1; then
    local curl_retry_all_errors=()
    if curl --help all 2>/dev/null | grep -q -- '--retry-all-errors'; then
      curl_retry_all_errors=(--retry-all-errors)
    fi
    curl --http1.1 -fL \
      --continue-at - \
      --retry "$retries" \
      --retry-delay 2 \
      --connect-timeout "$connect_timeout" \
      --max-time "$max_time" \
      "${curl_retry_all_errors[@]}" \
      "$url" -o "$partial"
    mv -f "$partial" "$dst"
    return
  fi
  if command -v wget >/dev/null 2>&1; then
    wget --continue --tries "$retries" \
      --connect-timeout "$connect_timeout" \
      --timeout "$max_time" \
      -O "$partial" "$url"
    mv -f "$partial" "$dst"
    return
  fi
  die "curl or wget is required"
}

init_bootstrap_publish_workspace() {
  [[ -n "${version:-}" ]] || die "--version is required"
  [[ "${arch:-}" == "amd64" || "${arch:-}" == "arm64" ]] || die "--arch must be amd64 or arm64"
  registry_prefix="${registry_prefix:-$DEFAULT_REGISTRY_PREFIX}"

  if [[ -z "${KC_SOURCE_REVISION:-}" ]]; then
    if ! command -v git >/dev/null 2>&1 || ! KC_SOURCE_REVISION="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"; then
      die "KC_SOURCE_REVISION is required when publishing outside a Git checkout"
    fi
    export KC_SOURCE_REVISION
  fi

  workdir="$(mktemp -d -t kc-bootstrap-oci.XXXXXX)"
  trap 'rm -rf "$workdir"' EXIT

  artifact_dir="$workdir/artifacts"
  build_dir="$workdir/bin"
  mkdir -p "$artifact_dir" "$build_dir"
}

find_asset() {
  local name=$1
  if [[ -x "$build_dir/$name" || -f "$build_dir/$name" ]]; then
    echo "$build_dir/$name"
    return 0
  fi
  return 1
}

download_etcd_binaries() {
  echo "downloading etcd $version for linux/$arch"
  local archive="$workdir/etcd.tar.gz"
  local url="https://github.com/etcd-io/etcd/releases/download/v$version/etcd-v$version-linux-$arch.tar.gz"
  download "$url" "$archive"
  tar -xzf "$archive" -C "$workdir"
  cp -f "$workdir/etcd-v$version-linux-$arch/etcd" "$build_dir/etcd"
  cp -f "$workdir/etcd-v$version-linux-$arch/etcdctl" "$build_dir/etcdctl"
  cp -f "$workdir/etcd-v$version-linux-$arch/etcdutl" "$build_dir/etcdutl"
}

download_registry_binary() {
  echo "downloading distribution registry $version for linux/$arch"
  local archive="$workdir/registry.tar.gz"
  local url="https://github.com/distribution/distribution/releases/download/v$version/registry_${version}_linux_${arch}.tar.gz"
  download "$url" "$archive"
  mkdir -p "$workdir/registry"
  tar -xzf "$archive" -C "$workdir/registry"
  local found
  found="$(find "$workdir/registry" -type f -name registry -perm -111 | head -n 1)"
  [[ -n "$found" ]] || found="$(find "$workdir/registry" -type f -name registry | head -n 1)"
  [[ -n "$found" ]] || die "registry archive did not contain a registry binary"
  cp -f "$found" "$build_dir/registry"
}

make_bootstrap_package() {
  local name=$1
  local pkg="$artifact_dir/${name}-${version}-${arch}.tar.gz"
  local root="$workdir/pkg-$name"
  shift

  rm -rf "$root"
  mkdir -p "$root/$name/$version/$arch"
  while [[ $# -gt 0 ]]; do
    local source=$1
    local filename=$2
    shift 2
    cp "$source" "$root/$name/$version/$arch/$filename"
    chmod 0755 "$root/$name/$version/$arch/$filename" 2>/dev/null || true
  done
  tar -C "$root" -zcf "$pkg" "$name"
  echo "$pkg"
}

publish_bootstrap_package() {
  local name=$1
  shift
  local pkg
  pkg="$(make_bootstrap_package "$name" "$@")"
  echo "publishing bootstrap package image: $name"
  "$ROOT/scripts/publish-oci-package.sh" \
    --package "$pkg" \
    --kind bootstrap \
    --name "$name" \
    --version "$version" \
    --arch "$arch" \
    --registry "$registry_prefix" \
    --profile binary
}
