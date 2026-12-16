#!/usr/bin/env bash
# Build aplikasi mobile dan publikasikan ke server NVR (halaman /app + sumber SideStore/AltStore).
#
#   scripts/publish-app.sh ios      [--bump] [--notes "catatan rilis"]
#   scripts/publish-app.sh android  [--bump] [--notes "catatan rilis"]
#
# --bump   naikkan versi patch dan nomor build di mobile/pubspec.yaml (wajib berbeda tiap rilis
#          agar SideStore mendeteksi pembaruan).
#
# Variabel lingkungan (opsional):
#   NVR_SSH         tujuan SSH server           (default root@10.253.101.97)
#   NVR_DIST        folder dist di server       (default /root/cctv/nvr/dist)
#   NVR_PUBLIC_URL  alamat publik server        (default https://cctv.fng.my.id)
#   NVR_DEST_LOCAL  salin ke folder lokal, bukan SSH (untuk uji)
#   SKIP_BUILD=1 APP_PATH=...  lewati build, pakai Runner.app/APK yang sudah ada (untuk uji)
#
# IPA iOS dibuat TANPA tanda tangan (--no-codesign). SideStore/AltStore menandatanganinya dengan
# Apple ID Anda saat memasang dan memperpanjangnya otomatis, jadi tidak perlu sertifikat di Mac ini.
set -euo pipefail

die() { echo "Error: $*" >&2; exit 1; }

PLATFORM="${1:-}"; [[ "$PLATFORM" == "ios" || "$PLATFORM" == "android" ]] || die "pakai: $0 ios|android [--bump] [--notes \"...\"]"
shift
NOTES=""; BUMP=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --bump) BUMP=1; shift ;;
    --notes) NOTES="${2:-}"; shift 2 ;;
    *) die "opsi tidak dikenal: $1" ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MOBILE="$ROOT/mobile"
SSH_TARGET="${NVR_SSH:-root@10.253.101.97}"
REMOTE_DIST="${NVR_DIST:-/root/cctv/nvr/dist}"
PUBLIC_URL="${NVR_PUBLIC_URL:-https://cctv.fng.my.id}"
TMP="$(mktemp -d)"
PUBSPEC="$MOBILE/pubspec.yaml"
[[ -f "$PUBSPEC" ]] || die "tidak menemukan $PUBSPEC"
cp "$PUBSPEC" "$TMP/pubspec.orig"
DONE=0
# Bila rilis gagal setelah --bump, kembalikan versi di pubspec agar nomor versi tidak terlompat.
cleanup() { [[ $DONE -eq 1 || $BUMP -eq 0 ]] || cp "$TMP/pubspec.orig" "$PUBSPEC"; rm -rf "$TMP"; }
trap cleanup EXIT

if [[ $BUMP -eq 1 ]]; then
  python3 - "$PUBSPEC" <<'PY'
import re, sys
p = sys.argv[1]; s = open(p).read()
m = re.search(r'^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$', s, re.M)
if not m: sys.exit('format version di pubspec.yaml harus x.y.z+n')
a, b, c, n = map(int, m.groups())
new = f'{a}.{b}.{c + 1}+{n + 1}'
open(p, 'w').write(s[:m.start()] + f'version: {new}' + s[m.end():])
print('versi dinaikkan menjadi', new)
PY
fi

VLINE="$(grep -E '^version:' "$PUBSPEC" | head -1 | awk '{print $2}')"
VERSION="${VLINE%%+*}"; BUILD="${VLINE##*+}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD" =~ ^[0-9]+$ ]] || die "version di pubspec.yaml harus x.y.z+n (sekarang: $VLINE)"
echo "Versi: $VERSION (build $BUILD), platform: $PLATFORM"

# ---- ambil releases.json yang ada ----
REL="$TMP/releases.json"
if [[ -n "${NVR_DEST_LOCAL:-}" ]]; then
  mkdir -p "$NVR_DEST_LOCAL"
  [[ -f "$NVR_DEST_LOCAL/releases.json" ]] && cp "$NVR_DEST_LOCAL/releases.json" "$REL" || echo '{}' > "$REL"
else
  scp -q "$SSH_TARGET:$REMOTE_DIST/releases.json" "$REL" 2>/dev/null || echo '{}' > "$REL"
fi
python3 - "$REL" "$PLATFORM" "$VERSION" <<'PY' || die "versi $VERSION sudah dipublikasikan. Naikkan versi di pubspec.yaml atau pakai --bump."
import json, sys
d = json.load(open(sys.argv[1])); plat, ver = sys.argv[2], sys.argv[3]
sys.exit(1 if any(r.get('version') == ver for r in d.get(plat, [])) else 0)
PY

# ---- build + paket ----
MIN_OS=""
if [[ "$PLATFORM" == "ios" ]]; then
  if [[ -z "${SKIP_BUILD:-}" ]]; then (cd "$MOBILE" && flutter build ios --release --no-codesign); fi
  APP="${APP_PATH:-$MOBILE/build/ios/iphoneos/Runner.app}"
  [[ -d "$APP" ]] || die "Runner.app tidak ditemukan di $APP"
  PLIST_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist" 2>/dev/null || true)"
  [[ "$PLIST_VER" == "$VERSION" ]] || die "CFBundleShortVersionString ($PLIST_VER) tidak sama dengan versi pubspec ($VERSION); build ulang."
  MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$APP/Info.plist" 2>/dev/null || true)"
  FILE="NVR-$VERSION.ipa"
  mkdir -p "$TMP/Payload"; cp -R "$APP" "$TMP/Payload/"
  (cd "$TMP" && zip -qry "$FILE" Payload)
else
  if [[ -z "${SKIP_BUILD:-}" ]]; then (cd "$MOBILE" && flutter build apk --release); fi
  APK="${APP_PATH:-$MOBILE/build/app/outputs/flutter-apk/app-release.apk}"
  [[ -f "$APK" ]] || die "APK tidak ditemukan di $APK"
  FILE="NVR-$VERSION.apk"; cp "$APK" "$TMP/$FILE"
fi

SIZE="$(stat -f%z "$TMP/$FILE" 2>/dev/null || stat -c%s "$TMP/$FILE")"
SHA="$(shasum -a 256 "$TMP/$FILE" | awk '{print $1}')"
echo "Paket: $FILE ($((SIZE / 1048576)) MB, sha256 ${SHA:0:12}...)"

# ---- perbarui releases.json (terbaru di depan, simpan 5 rilis terakhir per platform) ----
python3 - "$REL" "$PLATFORM" "$VERSION" "$BUILD" "$FILE" "$SIZE" "$SHA" "$NOTES" "$MIN_OS" <<'PY'
import json, sys, datetime
p, plat, ver, build, file, size, sha, notes, min_os = sys.argv[1:10]
d = json.load(open(p))
entry = {'version': ver, 'build': build, 'date': datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%d'),
         'file': file, 'size': int(size), 'sha256': sha, 'notes': notes}
if min_os: entry['minOS'] = min_os
d[plat] = ([entry] + d.get(plat, []))[:5]
json.dump(d, open(p, 'w'), indent=2, ensure_ascii=False)
PY

# ---- unggah (berkas dulu, releases.json terakhir agar server tidak pernah menunjuk berkas yang belum ada) ----
if [[ -n "${NVR_DEST_LOCAL:-}" ]]; then
  cp "$TMP/$FILE" "$NVR_DEST_LOCAL/$FILE"; cp "$REL" "$NVR_DEST_LOCAL/releases.json"
  ( cd "$NVR_DEST_LOCAL" && for f in NVR-*.ipa NVR-*.apk; do [[ -e "$f" ]] || continue; grep -q "\"$f\"" releases.json || rm -f -- "$f"; done )
  echo "Disalin ke $NVR_DEST_LOCAL"
else
  ssh "$SSH_TARGET" "mkdir -p '$REMOTE_DIST'"
  scp -q "$TMP/$FILE" "$SSH_TARGET:$REMOTE_DIST/$FILE.part"
  ssh "$SSH_TARGET" "mv '$REMOTE_DIST/$FILE.part' '$REMOTE_DIST/$FILE'"
  scp -q "$REL" "$SSH_TARGET:$REMOTE_DIST/releases.json.part"
  ssh "$SSH_TARGET" "cd '$REMOTE_DIST' && mv releases.json.part releases.json && for f in NVR-*.ipa NVR-*.apk; do [ -e \"\$f\" ] || continue; grep -q \"\\\"\$f\\\"\" releases.json || rm -f -- \"\$f\"; done"
  echo "Terunggah ke $SSH_TARGET:$REMOTE_DIST"
  echo "Cek: $(curl -s -m 15 "$PUBLIC_URL/v1/app/latest?platform=$PLATFORM" || echo 'server tidak terjangkau')"
fi

DONE=1
echo
echo "Selesai. Halaman pasang: $PUBLIC_URL/app/"
[[ "$PLATFORM" == "ios" ]] && echo "Sumber SideStore: $PUBLIC_URL/app/altstore.json"
exit 0
