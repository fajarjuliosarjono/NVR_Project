#!/usr/bin/env bash
# Menerapkan mobile/tool/icon.png (1024x1024) ke ikon iOS, Android, dan macOS dengan `sips`.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=tool/icon.png
[[ -f "$SRC" ]] || python3 tool/make_icon.py "$SRC"

# iOS dan macOS: baca ukuran dari Contents.json (size x scale)
apply_set() {
  local dir="$1"
  [[ -d "$dir" ]] || return 0
  python3 - "$dir" <<'PY'
import json, subprocess, sys, os
d = sys.argv[1]
for img in json.load(open(os.path.join(d, 'Contents.json')))['images']:
    fn = img.get('filename')
    if not fn: continue
    w = float(img['size'].split('x')[0]); sc = int(img['scale'].rstrip('x'))
    px = int(round(w * sc))
    subprocess.run(['sips', '-z', str(px), str(px), 'tool/icon.png', '--out', os.path.join(d, fn)], check=True, stdout=subprocess.DEVNULL)
print('ikon diterapkan:', d)
PY
}
apply_set ios/Runner/Assets.xcassets/AppIcon.appiconset
apply_set macos/Runner/Assets.xcassets/AppIcon.appiconset

# Android: mipmap-*/ic_launcher.png
for pair in mdpi:48 hdpi:72 xhdpi:96 xxhdpi:144 xxxhdpi:192; do
  f="android/app/src/main/res/mipmap-${pair%%:*}/ic_launcher.png"
  [[ -f "$f" ]] && sips -z "${pair##*:}" "${pair##*:}" "$SRC" --out "$f" >/dev/null && echo "ikon Android: $f"
done

# Ikon untuk halaman pasang di server (/app-icon.png)
sips -z 512 512 "$SRC" --out ../api/public/app-icon.png >/dev/null && echo "ikon web: api/public/app-icon.png"
