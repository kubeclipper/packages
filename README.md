# KubeClipper packages

This repository builds third-party resource packages and mirrors runtime images
for KubeClipper. The KC, Console and kubectl repositories publish their own
images. All publishers use flat names under `ghcr.io/<owner>`.

## Add a version

Edit `components/<component>/versions.yaml`. Keep previous versions available
for existing releases. Specify the exact upstream image tags for the new version.
Kubernetes entries include the control plane, kube-proxy, CoreDNS, etcd and pause.
Run these checks from the repository root with Python 3, PyYAML and Bash.

```sh
python3 scripts/catalog.py plan
python3 scripts/catalog.py plan --before HEAD
python3 tests/catalog_test.py
for file in tests/*-test.sh; do bash "$file"; done
```

A pull request runs checks without publication. A push to main selects new or
changed recipes only. The initial repository import does not publish. Select
**Publish dependencies** in Actions for initial setup, a retry or a rebuild
after a change to shared build scripts. Select a component and version or
choose all. Force rebuilds existing resource packages. Review changes to
published digests before updating a KC release.

The workflow stages and verifies both architectures before updating package
tags. It resolves runtime tags to digests before copying and verifies the copy.
The uploaded JSON records each root and platform digest. Make each package
public once and use **Verify published images** to test anonymous access.
Removing a recipe does not delete registry data. KC selects supported versions
separately and locks its release inventory during qualification.

Run `bash tests/encoder.sh` with crane on PATH and KC_OCI_PUBLISH_BIN pointing
to the encoder to exercise both platforms in an isolated local registry.

The OCI encoder is built from a pinned KubeClipper revision. Keep that pin
aligned with Console when changing the package format. Build scripts were
adapted from kubeclipper/kubeclipper under the Apache License 2.0.
