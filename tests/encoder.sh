#!/usr/bin/env bash
# Exercise the shared encoder with an isolated Registry and two binary fixtures.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
umask 077
work=$(mktemp -d)
registry=127.0.0.1:47959
crane registry serve --address "$registry" >"$work/registry.log" 2>&1 &
pid=$!
trap 'kill "$pid" || true; rm -r "$work"' EXIT
for _ in {1..30}; do
  kill -0 "$pid"
  if curl --silent --fail "http://$registry/v2/" >/dev/null; then break; fi
  sleep 1
done
export KC_PACKAGE_REGISTRY_CONFIG="$work/registry.json"
export KC_SOURCE_REVISION="$(git rev-parse HEAD)"
export KC_SOURCE_URL=https://github.com/kubeclipper/packages
export KC_PACKAGE_STAGING_TAG=candidate-fixture
printf '{"registry":"%s","scheme":"http"}\n' "$registry" > "$KC_PACKAGE_REGISTRY_CONFIG"
for arch in amd64 arm64; do
  leaf="registry/3.1.1/$arch"
  mkdir -p "$work/$leaf"
  echo "$arch fixture" > "$work/$leaf/registry"
  tar -C "$work" -czf "$work/fixture.tar.gz" "$leaf"
  scripts/publish-oci-package.sh --package "$work/fixture.tar.gz" --registry "$registry" \
    --kind bootstrap --name registry --version 3.1.1 --profile binary --arch "$arch"
done
repo="$registry/package-registry"
digest=$(crane digest "$repo:$KC_PACKAGE_STAGING_TAG")
crane tag "$repo@$digest" 3.1.1
scripts/open-packaging/publish-component-release.sh bootstrap-registry "$registry" "$registry" 3.1.1
[[ "$(crane digest "$repo:3.1.1")" == "$digest" ]]
PYTHONPATH=scripts python3 -c 'import catalog,sys; print(catalog.inspect(sys.argv[1]))' "$repo:3.1.1"
