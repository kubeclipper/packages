#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source scripts/open-packaging/resource-builders/lib.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/stage/usr/bin" "$work/stage/etc"
printf '#!/bin/sh\n' > "$work/stage/usr/bin/tool"
chmod u+x "$work/stage/usr/bin/tool"
printf 'test\n' > "$work/stage/etc/example.conf"
pack_configs "$work/stage" "$work/out"
python3 - "$work/out/configs.tar.gz" <<'PY'
import sys
import tarfile

with tarfile.open(sys.argv[1]) as archive:
    for member in archive:
        expected = 0o755 if member.isdir() or member.name == "./usr/bin/tool" else 0o644
        assert (member.uid, member.gid, member.mode) == (0, 0, expected), member
PY
