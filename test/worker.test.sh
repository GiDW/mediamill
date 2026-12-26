#!/usr/bin/env zsh
# Worker assertions. Requires vips, vipsheader + ffmpeg on PATH (all in the image). Usage: test/worker.test.sh
set -u
zmodload zsh/stat   # zstat: portable mtime without coreutils/BSD stat differences
zmodload zsh/mathfunc   # abs() for the pixel tolerance checks
here="${0:A:h}"; worker="$here/../libexec/mediamill-worker"
w="$(mktemp -d)"; trap 'rm -rf -- "$w"' EXIT
in="$w/in"; out="$w/out"; mkdir -p "$in/d" "$out/d"
fails=0
assert() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fails=$((fails+1)); fi }

vips black "$in/d/a.png" 64 64
vips black "$in/d/UP.PNG" 64 64
vips black "$in/d/coll.png" 64 64
vips black "$in/d/coll.jpg" 64 64
cp "$here/fixtures/anim.gif" "$in/d/anim.gif"   # committed: the image's libvips has no GIF saver
vips black "$in/d/slash.png" 64 64
printf 'x' > "$in/d/notes.txt"
printf 'garbage' > "$in/d/broken.jpg"
vips black "$in/d/alpha.png" 64 64 --bands 4                                   # RGBA
vips black "$w/k.v" 64 64 --bands 3 && vips cast "$w/k.v" "$in/d/deep.png" ushort # 16-bit RGB
vips black "$in/d/grey.png" 64 64                                              # 1-band
# -nt compares whole seconds: make sure every first-run target is strictly newer than its source
sleep 1

export MM_IN_ROOT="$in" MM_OUT_ROOT="$out"

"$worker" "$in/d/a.png" >/dev/null;         assert "png -> jpg"              '[[ -s "$out/d/a.jpg" ]]'
assert "output is a real jpeg"               '[[ "$(vipsheader -f vips-loader "$out/d/a.jpg" 2>/dev/null)" == jpegload ]]'
assert "no temp file left"                   '[[ -z "$(ls "$out/d" | grep mmtmp)" ]]'
# EXIF Orientation=6 (rotate 90 CW) on 32x16 pixels: rotation is baked into the pixels, no metadata survives
cp "$here/fixtures/rot6.jpg" "$in/d/rot6.jpg"
"$worker" "$in/d/rot6.jpg" >/dev/null
assert "exif orientation applied (16x32)"    '[[ "$(vipsheader -f width "$out/d/rot6.jpg")x$(vipsheader -f height "$out/d/rot6.jpg")" == 16x32 ]]'
assert "exif (orientation, gps) removed"     '! grep -qa "Exif" "$out/d/rot6.jpg"'
# Display P3 red: converted to sRGB (P3 red is outside sRGB, so it clips to ~255,0,0), profile dropped
cp "$here/fixtures/p3.jpg" "$in/d/p3.jpg"
"$worker" "$in/d/p3.jpg" >/dev/null
px=(${=$(vips getpoint "$out/d/p3.jpg" 8 8)})
assert "p3 converted to srgb (red >= 250, green/blue <= 10)" '(( px[1] >= 250 && px[2] <= 10 && px[3] <= 10 ))'
assert "icc profile not embedded"            '! grep -qa "ICC_PROFILE" "$out/d/p3.jpg"'
# untagged CMYK jpeg: libvips' fallback CMYK profile turns it into 3-band sRGB (a copy kept CMYK)
vips icc_export "$here/fixtures/p3.jpg" "$w/cmyk.v" --output-profile cmyk && vips copy "$w/cmyk.v" "$in/d/cmyk.jpg[keep=none]"
"$worker" "$in/d/cmyk.jpg" >/dev/null
assert "cmyk jpeg -> 3-band srgb"            '[[ "$(vipsheader -f bands "$out/d/cmyk.jpg")" == 3 ]]'
# The mozjpeg options reach the encoder: interlace makes it progressive (SOF2 marker; entropy data
# never holds ff c2, 0xff is always byte-stuffed). The reference is progressive too, so the size
# check isolates trellis-quant/optimize-scans/quant-table/subsampling: together they save ~24% on
# this seeded noise with the same libvips; without them the sizes are equal.
vips gaussnoise "$w/n.v" 256 256 --seed 7 && vips bandjoin "$w/n.v $w/n.v $w/n.v" "$w/n3.v" && vips cast "$w/n3.v" "$in/d/noise.png" uchar
vips copy "$in/d/noise.png" "$w/plain.jpg[Q=75,keep=none,interlace]"
"$worker" "$in/d/noise.png" >/dev/null
assert "progressive jpeg (interlace)"        '[[ " $(od -An -v -tx1 "$out/d/noise.jpg" | tr -s " \n" "  ") " == *" ff c2 "* ]]'
assert "mozjpeg opts: < 90% of a plain progressive Q=75" '(( $(wc -c < "$out/d/noise.jpg") * 10 < $(wc -c < "$w/plain.jpg") * 9 ))'
# MM_ENCODER_OPTS replaces single settings: interlace=false turns the default progressive encode
# baseline (no SOF2), keep=all brings the EXIF back. Both are the user's call.
mkdir -p "$w/eo/d"
MM_OUT_ROOT="$w/eo" MM_ENCODER_OPTS='interlace=false' "$worker" "$in/d/noise.png" >/dev/null
assert "MM_ENCODER_OPTS interlace=false: baseline jpeg" '[[ -s "$w/eo/d/noise.jpg" && " $(od -An -v -tx1 "$w/eo/d/noise.jpg" | tr -s " \n" "  ") " != *" ff c2 "* ]]'
MM_OUT_ROOT="$w/eo" MM_ENCODER_OPTS='keep=all' "$worker" "$in/d/rot6.jpg" >/dev/null
assert "MM_ENCODER_OPTS keep=all keeps exif"    'grep -qa "Exif" "$w/eo/d/rot6.jpg"'
# The default format must stay byte-identical to the encode mediamill has always done.
vips thumbnail "$in/d/noise.png" "$w/ref.jpg[Q=75,keep=none,trellis-quant,interlace,optimize-coding,optimize-scans,quant-table=3,subsample_mode=on]" 10000000 --size down --export-profile srgb
assert "default jpg byte-identical to the historic encode" 'cmp -s "$out/d/noise.jpg" "$w/ref.jpg"'
"$worker" "$in/d/alpha.png" >/dev/null
assert "jpg drops alpha (3 bands)"           '[[ "$(vipsheader -f bands "$out/d/alpha.jpg")" == 3 ]]'

# Grey JPEG tagged with a linear-gamma grey profile: 128 is linear 0.5, i.e. sRGB 188. Read
# through its own profile (or as sRGB when it has none), every output must show ~188.
cp "$here/fixtures/grey-linear.jpg" "$in/d/grey-linear.jpg"
srgb_px() { local -a v; v=(${=$(vips icc_transform "$1" "$w/gs.v" srgb --embedded >/dev/null 2>&1 && vips getpoint "$w/gs.v" 4 4 2>/dev/null)}); REPLY="${v[1]:-}" }
"$worker" "$in/d/grey-linear.jpg" >/dev/null
srgb_px "$out/d/grey-linear.jpg"
assert "jpg: grey profile honoured (srgb 188 +-6)" '[[ -n "$REPLY" ]] && (( abs(REPLY-188) <= 6 ))'

# JPEG XL and AVIF: same pipeline, but the colour profile and alpha are kept (no sRGB export).
# assert evals at once, so $fmt/$o in the single-quoted checks are this iteration's values.
typeset -A loader=(jxl jxlload avif heifload)
for fmt in jxl avif; do
  o="$w/out-$fmt"; mkdir -p "$o/d" "$w/q-$fmt/d"
  conv() { MM_FORMAT=$fmt MM_OUT_ROOT="$o" "$worker" "$in/d/$1" }
  conv a.png >"$w/line" 2>/dev/null
  assert "$fmt: png -> .$fmt"                  '[[ -s "$o/d/a.$fmt" ]]'
  assert "$fmt: ${(U)fmt} status line"         'grep -qx "${(U)fmt} d/a.png" "$w/line"'
  assert "$fmt: output loader ${loader[$fmt]}" '[[ "$(vipsheader -f vips-loader "$o/d/a.$fmt" 2>/dev/null)" == $loader[$fmt] ]]'
  [[ $fmt == avif ]] && assert "avif: av1 compression" '[[ "$(vipsheader -f heif-compression "$o/d/a.avif" 2>/dev/null)" == av1 ]]'
  conv rot6.jpg >/dev/null 2>&1
  assert "$fmt: exif orientation applied (16x32)" '[[ "$(vipsheader -f width "$o/d/rot6.$fmt")x$(vipsheader -f height "$o/d/rot6.$fmt")" == 16x32 ]] 2>/dev/null'
  assert "$fmt: no exif/xmp metadata"          '[[ -s "$o/d/rot6.$fmt" ]] && ! vipsheader -a "$o/d/rot6.$fmt" | grep -qE "^(exif|xmp)-data:"'
  # Display P3 red stays P3: the profile is embedded and the P3-encoded pixel (234,51,35) survives
  conv p3.jpg >/dev/null 2>&1
  assert "$fmt: icc profile embedded"          'vipsheader -a "$o/d/p3.$fmt" 2>/dev/null | grep -q "^icc-profile-data:"'
  px=(${=$(vips getpoint "$o/d/p3.$fmt" 8 8 2>/dev/null)})
  assert "$fmt: p3 pixel kept (234,51,35 +-6)" '(( ${#px} >= 3 && abs(px[1]-234) <= 6 && abs(px[2]-51) <= 6 && abs(px[3]-35) <= 6 ))'
  conv grey-linear.jpg >/dev/null 2>&1
  srgb_px "$o/d/grey-linear.$fmt"
  assert "$fmt: grey profile honoured (srgb 188 +-6)" '[[ -n "$REPLY" ]] && (( abs(REPLY-188) <= 6 ))'
  conv cmyk.jpg >/dev/null 2>&1
  assert "$fmt: cmyk -> 3-band"                '[[ "$(vipsheader -f bands "$o/d/cmyk.$fmt" 2>/dev/null)" == 3 ]]'
  conv alpha.png >/dev/null 2>&1
  assert "$fmt: alpha kept (4 bands)"          '[[ "$(vipsheader -f bands "$o/d/alpha.$fmt" 2>/dev/null)" == 4 ]]'
  conv deep.png >/dev/null 2>&1; rc=$?
  assert "$fmt: 16-bit png converts"           '[[ $rc -eq 0 && -s "$o/d/deep.$fmt" ]]'
  conv grey.png >/dev/null 2>&1; rc=$?
  assert "$fmt: greyscale png converts"        '[[ $rc -eq 0 ]] && vipsheader "$o/d/grey.$fmt" >/dev/null 2>&1'
  conv noise.png >/dev/null 2>&1
  MM_FORMAT=$fmt MM_OUT_ROOT="$w/q-$fmt" MM_ENCODER_OPTS='Q=20' "$worker" "$in/d/noise.png" >/dev/null 2>&1
  assert "$fmt: MM_ENCODER_OPTS reaches the encoder (Q=20 smaller)" '(( $(wc -c < "$w/q-$fmt/d/noise.$fmt") < $(wc -c < "$o/d/noise.$fmt") ))' 2>/dev/null
done
# MM_MAX_WIDTH / MM_MAX_HEIGHT: shrink to fit, keep the aspect ratio, never enlarge.
vips black "$in/d/wide.png" 400 200 --bands 3
vips black "$in/d/tall.png" 200 400 --bands 3
# lim <width> <height> <file>: convert with these limits (empty = none) into a fresh $w/lim
lim() { rm -rf -- "$w/lim"; mkdir -p "$w/lim/d"; MM_OUT_ROOT="$w/lim" MM_MAX_WIDTH="$1" MM_MAX_HEIGHT="$2" "$worker" "$in/d/$3" >/dev/null 2>&1 }
dims() { REPLY="$(vipsheader -f width "$1" 2>/dev/null)x$(vipsheader -f height "$1" 2>/dev/null)" }
for t in "100 - wide 100x50" "100 - tall 100x200" "- 100 wide 200x100" "- 100 tall 50x100" \
         "100 100 wide 100x50" "100 100 tall 50x100" "300 50 wide 100x50" "400 200 wide 400x200" \
         "1000 1000 wide 400x200" "8 - rot6 8x16" "- 8 rot6 4x8"; do
  t=(${=t}); src="${t[3]}.png"; [[ $t[3] == rot6 ]] && src=rot6.jpg
  lim "${t[1]#-}" "${t[2]#-}" "$src"; dims "$w/lim/d/${t[3]}.jpg"
  assert "max ${t[1]} x ${t[2]}: ${t[3]} -> ${t[4]}" '[[ "$REPLY" == "${t[4]}" ]]'
done
for fmt in jxl avif; do
  MM_FORMAT=$fmt lim 100 "" wide.png; dims "$w/lim/d/wide.$fmt"
  assert "$fmt: max width 100 -> 100x50"       '[[ "$REPLY" == 100x50 ]]'
done
lim 256 256 noise.png
assert "image within the limits: bytes unchanged" 'cmp -s "$w/lim/d/noise.jpg" "$out/d/noise.jpg"'
# GIF -> MP4: same rules, rounded down to even dimensions (ffmpeg -i prints the stream size)
ffmpeg -loglevel error -f lavfi -i testsrc=size=202x102:rate=5:duration=1 "$in/d/wide.gif"
ffmpeg -loglevel error -f lavfi -i testsrc=size=102x202:rate=5:duration=1 "$in/d/tall.gif"
vdims() { REPLY="$(ffmpeg -hide_banner -i "$1" 2>&1 | sed -nE 's/.*Video:.* ([0-9]+x[0-9]+).*/\1/p')" }
for t in "- - wide 202x102" "101 - wide 100x50" "- 51 wide 100x50" "- 101 tall 50x100" \
         "101 101 tall 50x100" "500 500 wide 202x102" "2 - tall 2x2"; do
  t=(${=t}); lim "${t[1]#-}" "${t[2]#-}" "${t[3]}.gif"; vdims "$w/lim/d/${t[3]}.mp4"
  assert "gif max ${t[1]} x ${t[2]}: ${t[3]} -> ${t[4]}" '[[ "$REPLY" == "${t[4]}" ]]'
done
lim 1 1 notes.txt
assert "limits leave copied files alone"     'cmp -s "$in/d/notes.txt" "$w/lim/d/notes.txt"'
# webp: copied byte for byte by default, converted like any image with MM_CONVERT_WEBP=1
vips copy "$in/d/noise.png" "$in/d/pic.webp[Q=80]"; sleep 1
mkdir -p "$w/wp/d" "$w/wc/d"
MM_OUT_ROOT="$w/wp" MM_MAX_WIDTH=10 "$worker" "$in/d/pic.webp" >"$w/line" 2>&1
assert "webp copied unchanged, limits ignored" 'grep -qx "CP d/pic.webp" "$w/line" && cmp -s "$in/d/pic.webp" "$w/wp/d/pic.webp" && [[ ! -e "$w/wp/d/pic.jpg" ]]'
MM_OUT_ROOT="$w/wp" "$worker" "$in/d/pic.webp" >"$w/line" 2>&1
assert "webp copy up to date: SKIP"          'grep -qx "SKIP d/pic.webp" "$w/line"'
MM_FORCE=1 MM_OUT_ROOT="$w/wp" "$worker" "$in/d/pic.webp" >"$w/line" 2>&1
assert "webp copy with force: CP again"      'grep -qx "CP d/pic.webp" "$w/line"'
MM_CONVERT_WEBP=1 MM_OUT_ROOT="$w/wc" "$worker" "$in/d/pic.webp" >"$w/line" 2>&1
vips thumbnail "$in/d/pic.webp" "$w/refw.jpg[Q=75,keep=none,trellis-quant,interlace,optimize-coding,optimize-scans,quant-table=3,subsample_mode=on]" 10000000 --size down --export-profile srgb
assert "MM_CONVERT_WEBP=1: byte-identical to the historic encode" 'grep -qx "JPG d/pic.webp" "$w/line" && cmp -s "$w/wc/d/pic.jpg" "$w/refw.jpg" && [[ ! -e "$w/wc/d/pic.webp" ]]'
# The extension decides: webp data named .jpg is still converted, so a .jpg output is always a jpeg
cp "$in/d/pic.webp" "$in/d/fake.jpg"; vips copy "$in/d/noise.png" "$w/t.jpg" && cp "$w/t.jpg" "$in/d/fake2.webp"
MM_OUT_ROOT="$w/wp" "$worker" "$in/d/fake.jpg" >/dev/null 2>&1
assert "webp data in .jpg: output is a real jpeg" '[[ "$(vipsheader -f vips-loader "$w/wp/d/fake.jpg")" == jpegload ]]'
MM_OUT_ROOT="$w/wp" "$worker" "$in/d/fake2.webp" >/dev/null 2>&1
assert "jpeg data in .webp: copied unchanged" 'cmp -s "$in/d/fake2.webp" "$w/wp/d/fake2.webp"'
# A copy that dies half-way must not leave a truncated target: the next run would SKIP it.
mkdir -p "$w/cpstub"; print -r -- '#!/bin/sh
for a; do out="$a"; done; printf half > "$out"; exit 1' > "$w/cpstub/cp"; chmod +x "$w/cpstub/cp"
rm -f -- "$w/wp/d/"*
PATH="$w/cpstub:$PATH" MM_OUT_ROOT="$w/wp" "$worker" "$in/d/pic.webp" >/dev/null 2>"$w/err"; rc=$?
assert "failed copy: FAIL, no partial or temp file" '[[ $rc -eq 1 && -z "$(ls -A "$w/wp/d")" ]] && grep -q "^FAIL d/pic.webp: copy failed" "$w/err"'
"$worker" "$in/d/UP.PNG" >/dev/null;        assert "uppercase ext, stem kept" '[[ -s "$out/d/UP.jpg" ]]'
# clashes are the dispatcher's job (preflight): the worker never renames, even next to a same-stem .jpg
"$worker" "$in/d/coll.png" >/dev/null;      assert "no _2 rename in worker"   '[[ -s "$out/d/coll.jpg" && ! -e "$out/d/coll_2.jpg" ]]'
"$worker" "$in/d/notes.txt" >/dev/null;     assert "other file copied"        '[[ "$(cat "$out/d/notes.txt")" == x ]]'
"$worker" "$in/d/anim.gif" >/dev/null 2>&1; assert "gif -> mp4"               '[[ -s "$out/d/anim.mp4" ]]'
"$worker" "$in/d/broken.jpg" >/dev/null 2>"$w/err"; rc=$?
assert "broken input exits 1"                '[[ $rc -eq 1 ]]'
assert "broken input reports FAIL on stderr" 'grep -q "^FAIL d/broken.jpg" "$w/err"'
assert "broken input leaves no output"       '[[ ! -e "$out/d/broken.jpg" ]]'
mtime() { zstat +mtime -- "$1" }
# default: up-to-date target (exists, newer than source) is skipped
m1="$(mtime "$out/d/a.jpg")"; sleep 1
"$worker" "$in/d/a.png" | grep -q '^SKIP d/a.png'; rc=$?
assert "up-to-date target prints SKIP"       '[[ $rc -eq 0 ]]'
assert "up-to-date target not rewritten"     '[[ "$(mtime "$out/d/a.jpg")" == "$m1" ]]'
"$worker" "$in/d/notes.txt" | grep -q '^SKIP d/notes.txt'; rc=$?
assert "up-to-date copy also skipped"        '[[ $rc -eq 0 ]]'
# stale target (source newer than target) is rewritten
touch "$in/d/a.png"; sleep 1
"$worker" "$in/d/a.png" | grep -q '^JPG d/a.png'; rc=$?
assert "stale target rewritten, JPG line"    '[[ $rc -eq 0 && "$(mtime "$out/d/a.jpg")" != "$m1" ]]'
# --force rewrites even when up to date
m3="$(mtime "$out/d/a.jpg")"; sleep 1
MM_FORCE=1 "$worker" "$in/d/a.png" | grep -q '^JPG d/a.png'; rc=$?
assert "force rewrites up-to-date target"    '[[ $rc -eq 0 && "$(mtime "$out/d/a.jpg")" != "$m3" ]]'
# trailing slashes on the roots must not break the in -> out path mapping
MM_IN_ROOT="$in/" MM_OUT_ROOT="$out/" "$worker" "$in/d/slash.png" | grep -q '^JPG d/slash.png'; rc=$?
assert "trailing-slash roots map correctly"  '[[ $rc -eq 0 && -s "$out/d/slash.jpg" ]]'
# SIGTERM mid-conversion must leave neither the temp output nor an error file behind.
# 14000x14000 noise (stored uncompressed so generating it is cheap) takes >2 s to encode,
# so the kill at 0.3 s lands mid-conversion.
vips gaussnoise "$in/d/big.png[compression=0]" 14000 14000 >/dev/null 2>&1
( "$worker" "$in/d/big.png" >/dev/null 2>&1 & pid=$!; sleep 0.3; kill -TERM $pid; wait $pid ) 2>/dev/null
assert "killed worker leaves no temp files"  '[[ -z "$(ls "$out/d" | grep mmtmp)" && ! -e "$out/d/big.jpg" ]]'

print "failures: $fails"; exit $(( fails > 0 ))
