#!/usr/bin/env bash
set -euo pipefail
exec "${KC_OCI_PUBLISH_BIN:?build the pinned KC encoder first}" "$@"
