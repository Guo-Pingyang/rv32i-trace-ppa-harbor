#!/bin/sh
set -eu
cd /app
s=$(dirname "$0")
patch --batch --fuzz=0 -p1 -d rtl < "$s/fix.patch"
cp "$s/diagnosis.json" diagnosis.json
