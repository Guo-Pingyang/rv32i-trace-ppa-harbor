"""Map a fresh materialized L3 build while preserving the main block boundaries."""
import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import time

MAP = Path(__file__).with_name("map.ys")
YOSYS = "Yosys 0.33 (git sha1 2584903a060)"
ABC = "UC Berkeley, ABC 1.01 (compiled Apr  1 2024 04:53:45)"
KIT_SHA256 = {
    "sky130hd_tt.lib.gz": "210e56be3a3a0907b5241a34d277f664cf4b4d91dcb49a27ff813df4406a5889",
    "sky130_hd_primitives.v": "81351b44f54dd9b5e3cd07a845cbe9d90e889d29edfcbff57a527280839bbccc",
    "sky130_hd.v": "5ff4558207faf8ea0d4f35ea6d85e1ff36f57936d307423c8f234204398d1c3a",
}


def sha(path):
    with path.open("rb") as src:
        return hashlib.file_digest(src, "sha256").hexdigest()


def map_core(rtl, out, kit):
    # Each invocation must start with no synthesized data or ABC cache.
    out.mkdir(parents=True, exist_ok=True)
    if list(out.iterdir()):
        raise ValueError(f"Use a fresh synthesis directory: {out}")
    gz = kit / "sky130hd_tt.lib.gz"
    models = [kit / "sky130_hd_primitives.v", kit / "sky130_hd.v"]
    hashes = {path.name: sha(path) for path in [gz, *models]}
    if hashes != KIT_SHA256:
        raise ValueError(f"Library or model differs from the measured kit: {hashes}")
    yosys = subprocess.check_output(["yosys", "-V"], text=True).strip()
    abc = subprocess.check_output(["yosys-abc", "-q", "version"], text=True).strip()
    if (yosys, abc) != (YOSYS, ABC):
        raise ValueError(f"Uncalibrated synthesis tools: {yosys} / {abc}")
    with gzip.open(gz, "rb") as src:
        (out / "cells.lib").write_bytes(src.read())
    files = sorted(rtl.glob("*.sv"))
    if not files:
        raise ValueError(f"Missing RTL in {rtl}")
    (out / "design.sv").write_text("\n".join(p.read_text() for p in files))
    script = out / "map.ys"
    script.write_text(MAP.read_text().rstrip() + "\n")
    started = time.monotonic()
    with (out / "yosys.log").open("wb") as log:
        subprocess.run(["yosys", "-Q", "-s", "map.ys"], cwd=out, stdout=log, stderr=subprocess.STDOUT, check=True)
    raw = (out / "raw.v").read_text()
    # Older OpenSTA parsers misinterpret escaped names with array brackets.
    # Rename escaped identifiers bijectively in declarations AND references;
    # both verification and STA consume the exact same serialized design.
    rename = {}
    def safe(m):
        k = m.group()
        return rename.setdefault(k, f"l3privateid_{len(rename)}")
    assert "l3privateid_" not in raw
    raw = re.sub(r"\\[^\s]+", safe, raw)
    raw = re.sub(r"\bwire signed\b", "wire", raw)
    (out / "mapped.v").write_text(raw)
    area = (out / "area.txt").read_text()
    local = {key: float(val) for key,val in re.findall(r"Chip area for module '\\?([^']+)':\s*([.\d]+)",area)}
    top_area = re.search(r"Chip area for top module '\\?rv32i5':\s*([.\d]+)",area)
    if not top_area:
        raise ValueError("Missing chip area for top module")
    used = set(re.findall(r"^\s+(sky130_fd_sc_hd__\w+)\s+\w+\s*\(", raw, re.M))
    available = set(re.findall(r"^\s*module\s+(\w+)", "\n".join(p.read_text() for p in models), re.M))
    if not used or used - available:
        raise ValueError(f"Missing cell models: {sorted(used - available)}")
    record = {"tool": yosys, "abc": abc,
              "seconds": round(time.monotonic()-started,2), "area_um2": float(top_area.group(1)),
              "module_local_area_um2": local, "mapped_cell_types": sorted(used),
              "used_models_missing": sorted(used-available), "model_files": hashes,
              "mapped_sha256": sha(out/"mapped.v"), "input_sha256": sha(out/"design.sv"),
              "mapping_file_sha256": sha(script)}
    (out/"stat.json").write_text(json.dumps(record,indent=2)+"\n")
    print(out, record["area_um2"], record["seconds"], flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("rtl",type=Path)
    parser.add_argument("output",type=Path)
    parser.add_argument("--kit",type=Path,default=Path(os.environ.get("SKY130_KIT", Path.home()/"OpenSTA/examples")))
    args = parser.parse_args()
    map_core(args.rtl.resolve(), args.output.resolve(), args.kit.resolve())
