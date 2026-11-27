#!/bin/sh
set -eu
cd /app
s=$(dirname "$0")
python3 profile/measure.py before --rtl /tmp/l3-round1/rtl
patch --batch --fuzz=0 -p1 -d rtl < "$s/optimize.patch"
python3 profile/measure.py after
python3 - "$s/tradeoff.txt" <<'PY'
import json
import sys
from pathlib import Path
p=Path("performance.json")
report=json.loads(p.read_text())
report["tradeoff"]=Path(sys.argv[1]).read_text().strip()
p.write_text(json.dumps(report,indent=2)+"\n")
PY
