"""Build the offline runtime tar from the three pinned OS/package image layers.

Use docker build -t tool-source . in this directory to regenerate those packages,
or supply an archived image whose first three uncompressed layer digests match.
Only those three layers are copied into a newly constructed isolated image.
"""
import argparse
import hashlib
import io
import json
import lzma
from pathlib import Path
import subprocess
import tarfile
import tempfile

LAYERS = [
    "369ede38a92da8cd72a76f15f37e496def401830f3c8b7d39c0c7695682a51ce",
    "c40560e1497884aeedeea79267b6c9803cbb1f95fba58ba6e2b1167368b88420",
    "bbe1a1abd7d77ef170612d3fe8271604b8c8b52f8e4f266060c40e3cd8f0f2f0",
]


def add(tar, name, data):
    info = tarfile.TarInfo(name)
    info.size = len(data)
    tar.addfile(info, io.BytesIO(data))


def freeze(source, dest):
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        subprocess.run(["docker", "save", "-o", work / "source.tar", source], check=True)
        with tarfile.open(work/"source.tar") as original, tarfile.open(work/"clean.tar", "w") as clean:
            item, = json.load(original.extractfile("manifest.json"))
            names = item["Layers"][:3]
            config = dict(architecture="amd64", os="linux", config={"Cmd":["/bin/bash"]},
                          rootfs={"type":"layers","diff_ids":["sha256:"+s for s in LAYERS]})
            blob = json.dumps(config).encode()
            name = hashlib.sha256(blob).hexdigest()+".json"
            add(clean, name, blob)
            add(clean, "manifest.json", json.dumps([dict(Config=name, Layers=names,
                    RepoTags=["l3-clean-toolchain:fixed"])]).encode())
            for entry,digest in zip(names, LAYERS, strict=True):
                raw = original.extractfile(entry).read()
                if hashlib.sha256(raw).hexdigest()!=digest:
                    raise ValueError(f"Unexpected layer {entry}")
                add(clean, entry, raw)
        subprocess.run(["docker","load","-i",work/"clean.tar"],check=True)
        cid=subprocess.check_output(["docker","create","--network=none","l3-clean-toolchain:fixed"],text=True).strip()
        try:
            subprocess.run(["docker","export","-o",work/"root.tar",cid],check=True)
        finally:
            subprocess.run(["docker","rm",cid],check=True)
        with tarfile.open(work/"root.tar") as src, tarfile.open(dest,"w:xz",preset=4) as result:
            for f in src:
                path=f.name.strip("./")
                if path in ("etc/hosts","etc/hostname","etc/resolv.conf","dockerenv") or path.startswith("var/log/"):
                    continue
                if path.startswith(("app/","opt/starter","root/.ssh","root/.docker")):
                    raise ValueError(f"Non-runtime file {path}")
                f.mtime=0
                result.addfile(f,src.extractfile(f) if f.isfile() else None)

if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("source")
    p.add_argument("output",type=Path)
    args=p.parse_args()
    freeze(args.source,args.output)
