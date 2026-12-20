"""Validate recipes, select changed versions and publish one component at a time."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import yaml

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts/open-packaging"
sys.path.insert(0, str(SCRIPTS))
from image_repository import target_image

BOOTSTRAP = {"etcd", "registry"}
RUNTIME = {"nfs", "kc-runtime"}
NAMES = BOOTSTRAP | RUNTIME | {"containerd", "calico", "k8s", "k8s-extension"}
PLATFORMS = {"linux/amd64", "linux/arm64"}


def read_recipes(revision=None):
    recipes = {}
    targets = {}
    for name in sorted(NAMES):
        path = f"components/{name}/versions.yaml"
        data = (subprocess.check_output(["git", "show", f"{revision}:{path}"], cwd=ROOT)
                if revision else (ROOT / path).read_bytes())
        versions = yaml.safe_load(data)["versions"]
        if not versions:
            raise ValueError(f"no versions for {name}")
        for version, recipe in versions.items():
            if not isinstance(version, str) or not re.fullmatch(r"v?[0-9][0-9a-zA-Z._-]{0,74}", version):
                raise ValueError(f"invalid version for {name}: {version}")
            images = recipe["images"]
            if not isinstance(images, list) or len(images) != len(set(images)):
                raise ValueError(f"invalid image list for {name}")
            if bool(images) != (name not in BOOTSTRAP | {"containerd"}):
                raise ValueError(f"unexpected or missing images for {name}")
            for source in images:
                if not re.fullmatch(r"[a-z0-9][a-z0-9._/-]*:[\w.-]+", source) or source.endswith(":latest"):
                    raise ValueError(f"expected versioned image: {source}")
                target = target_image(source, "ghcr.io/kubeclipper").split("/")[-1]
                if target.startswith(("package-", "kubectl:")) or targets.setdefault(target, source) != source:
                    raise ValueError(f"reserved or conflicting target: {target}")
            recipes[name, version] = images
    return recipes


def select(recipes, previous, component, version):
    return [{"component": name, "version": v} for (name, v), images in recipes.items()
            if component in ("all", name) and version in ("all", v)
            and previous.get((name, v)) != images]


def inspect(ref):
    def crane(*args):
        return subprocess.check_output(["crane", *args], text=True).strip()
    digest = crane("digest", ref)
    pinned = ref.rsplit(":", 1)[0] + "@" + digest
    index = json.loads(crane("manifest", pinned))
    platforms = {}
    for child in index["manifests"]:
        platform = child.get("platform", {})
        key = f'{platform.get("os")}/{platform.get("architecture")}'
        if key in PLATFORMS:
            if key in platforms:
                raise ValueError(f"duplicate platform on {ref}")
            platforms[key] = child["digest"]
    if set(platforms) != PLATFORMS:
        raise ValueError(f"missing architecture on {ref}")
    return {"ref": ref, "digest": digest, "platforms": platforms}


def process(name, version, images, prefix, publish):
    refs = []
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        listing = work / "images.txt"
        listing.write_text("".join(f"{source}\n" for source in images))
        env = dict(os.environ, KC_RESOURCE_DIR=str(work / "resources"), KC_IMAGES_FILE=str(listing))
        if name not in RUNTIME:
            component = ("bootstrap-" if name in BOOTSTRAP else "resource-") + name
            if publish:
                subprocess.run([SCRIPTS / "publish-component-release.sh", component,
                                prefix, prefix, version], env=env, check=True)
            refs.append(f"{prefix}/package-{name}:{version}")
        if images:
            lock = work / "images.lock"
            with lock.open("w") as stream:
                print("resource\tversion\tarch\tsourceImage\ttargetImage", file=stream)
                for source in images:
                    target = target_image(source, prefix)
                    refs.append(target)
                    for arch in ("amd64", "arm64"):
                        print(name, version, arch, source, target, sep="\t", file=stream)
            if publish:
                subprocess.run([SCRIPTS / "push-runtime-images.sh", "--images-lock", lock,
                                "--image-registry", prefix], env=env, check=True)
    inventory = {"component": name, "version": version, "revision": os.getenv("GITHUB_SHA"),
                 "artifacts": [inspect(ref) for ref in refs]}
    Path("out").mkdir(exist_ok=True)
    Path(f"out/{name}-{version}.json").write_text(json.dumps(inventory, indent=2)+"\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("operation", choices=["plan", "publish", "verify"])
    parser.add_argument("--before")
    parser.add_argument("--component", default="all", choices=sorted(NAMES) + ["all"])
    parser.add_argument("--version", default="all")
    args = parser.parse_args()
    recipes = read_recipes()
    before = read_recipes(args.before) if args.before else {}
    matrix = select(recipes, before, args.component, args.version)
    if not matrix and not args.before:
        parser.error("unknown component/version")
    if args.operation == "plan":
        print(json.dumps(matrix, separators=(",", ":")))
    else:
        prefix = "ghcr.io/" + os.environ["GITHUB_REPOSITORY_OWNER"].lower()
        for entry in matrix:
            key = entry["component"], entry["version"]
            process(*key, recipes[key], prefix, args.operation == "publish")
