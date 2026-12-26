#!/usr/bin/env zsh
# Clash preflight of libexec/mediamill (directory mode). vips/ffmpeg are stubbed with cp:
# this tests naming, not encoding, so it needs no media tools. Usage: test/clash.test.sh
set -u
here="${0:A:h}"; mm="$here/../libexec/mediamill"
w="$(mktemp -d)"; trap 'rm -rf -- "$w"' EXIT
fails=0
assert() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fails=$((fails+1)); fi }

mkdir -p "$w/stub"
print -r -- '#!/bin/sh
cp -- "$2" "${3%%\[*}"' > "$w/stub/vips"                       # vips <op> <in> <out>[opts] ...
print -r -- '#!/bin/sh
while [ "$1" != -i ]; do shift; done; in="$2"
for a; do out="$a"; done; cp -- "$in" "$out"' > "$w/stub/ffmpeg"  # ... -i <in> ... <out>
chmod +x "$w/stub/vips" "$w/stub/ffmpeg"
export MM_VIPS="$w/stub/vips" MM_FFMPEG="$w/stub/ffmpeg"

# run <case>: converts $w/<case>/in into $w/<case>/out; rc in $rc, stderr in $w/<case>/err
run() { local c="$1"; shift; "$mm" --jobs 2 "$@" "$w/$c/in" "$w/$c/out" >"$w/$c/log" 2>"$w/$c/err"; rc=$? }
mk() { local c="$1"; shift; local f; for f; do mkdir -p -- "$w/$c/in/${f:h}"; print -r -- "$f" > "$w/$c/in/$f"; done }

mk ext IMG_0001.jpeg IMG_0001.png
run ext
assert "jpeg + png: exit 3"                    '[[ $rc -eq 3 ]]'
assert "jpeg + png: CLASH line names both"     'grep -qxF "CLASH IMG_0001.jpg <- IMG_0001.jpeg, IMG_0001.png" "$w/ext/err"'
assert "jpeg + png: nothing written"           '[[ ! -e "$w/ext/out" ]]'
assert "jpeg + png: summary on stderr"         'grep -q "^mediamill: 1 output name(s) claimed by more than one source" "$w/ext/err"'
assert "jpeg + png: stdout empty"              '[[ ! -s "$w/ext/log" ]]'

mk three a/x.heic a/x.webp a/x.jpg
run three --convert-webp
assert "three sources: one group of three"    'grep -qxF "CLASH a/x.jpg <- a/x.heic, a/x.jpg, a/x.webp" "$w/three/err"'

mk gif clip.gif clip.mp4
run gif
assert "gif + mp4 copy: clash"                 '[[ $rc -eq 3 ]] && grep -q "^CLASH clip.mp4 <- " "$w/gif/err"'

mk dir foo.jpg/inner.txt foo.png
run dir
assert "target is a directory: clash"          '[[ $rc -eq 3 ]] && grep -qxF "CLASH foo.jpg <- foo.jpg/, foo.png" "$w/dir/err"'

# Targets that differ only in case clash: on case-insensitive filesystems they are one file.
mk case Pic.png pic.webp
run case --convert-webp
assert "case-only target difference: clash"   '[[ $rc -eq 3 ]] && grep -qxF "CLASH Pic.jpg <- Pic.png, pic.webp" "$w/case/err"'

mk many b.png b.webp c.gif c.mp4
run many --convert-webp
assert "two groups: two CLASH lines, sorted"   '[[ "$(grep "^CLASH" "$w/many/err" | cut -d" " -f2 | tr "\n" " ")" == "b.jpg c.mp4 " ]]'
assert "two groups: count in summary"          'grep -q "^mediamill: 2 output name(s)" "$w/many/err"'

mk odd "we]i'rd *.png" "we]i'rd *.jpg"
run odd
assert "odd characters in names: clash"        '[[ $rc -eq 3 ]] && grep -qxF "CLASH we]i'"'"'rd *.jpg <- we]i'"'"'rd *.jpg, we]i'"'"'rd *.png" "$w/odd/err"'

# No clash: same stem in different dirs, a non-media file sharing the stem, a lone .jpg
mk ok p/IMG.png q/IMG.png IMG.jpg IMG.txt anim.gif
run ok
assert "clean tree: exit 0"                    '[[ $rc -eq 0 ]]'
assert "clean tree: every target written"      '[[ -s "$w/ok/out/p/IMG.jpg" && -s "$w/ok/out/q/IMG.jpg" && -s "$w/ok/out/IMG.jpg" && -s "$w/ok/out/IMG.txt" && -s "$w/ok/out/anim.mp4" ]]'
assert "clean tree: no _2 names"               '[[ -z "$(find "$w/ok/out" -name "*_2*")" ]]'
assert "clean tree: nothing on stderr"         '[[ ! -s "$w/ok/err" ]]'

# --format: the target extension follows the format, so an existing .avif (copied as is) only
# clashes with a same-stem image when the output format is avif
mk fmt x.png x.avif
run fmt --format avif
assert "avif: x.png + x.avif: exit 3"          '[[ $rc -eq 3 ]]'
assert "avif: CLASH line names both"           'grep -qxF "CLASH x.avif <- x.avif, x.png" "$w/fmt/err"'
run fmt
assert "jpg: x.png + x.avif: no clash"         '[[ $rc -eq 0 && -f "$w/fmt/out/x.jpg" && -f "$w/fmt/out/x.avif" ]]'
mk jxl a.png
run jxl --format jxl
assert "jxl: a.png -> a.jxl"                   '[[ $rc -eq 0 && -f "$w/jxl/out/a.jxl" && ! -e "$w/jxl/out/a.jpg" ]]'

# webp is copied by default, so it keeps its name and does not clash; with --convert-webp it does
mk webp x.webp x.jpg y.webp y.png
run webp
assert "webp default: no clash, all four written" '[[ $rc -eq 0 && "$(ls "$w/webp/out" | tr "\n" " ")" == "x.jpg x.webp y.jpg y.webp " ]]'
assert "webp default: CP line, bytes unchanged" 'grep -qx "CP x.webp" "$w/webp/log" && cmp -s "$w/webp/in/x.webp" "$w/webp/out/x.webp"'
rm -rf -- "$w/webp/out"
run webp --convert-webp
assert "--convert-webp: both pairs clash, nothing written" '[[ $rc -eq 3 && ! -e "$w/webp/out" ]] && grep -qxF "CLASH x.jpg <- x.jpg, x.webp" "$w/webp/err" && grep -qxF "CLASH y.jpg <- y.png, y.webp" "$w/webp/err"'
# An output made by an earlier converting run stays; the copy lands next to it
mk old z.webp
run old --convert-webp
assert "--convert-webp: z.webp -> z.jpg"       '[[ $rc -eq 0 && -f "$w/old/out/z.jpg" && ! -e "$w/old/out/z.webp" ]]'
run old
assert "earlier z.jpg kept next to the copied z.webp" '[[ $rc -eq 0 && -f "$w/old/out/z.jpg" && -f "$w/old/out/z.webp" ]]'

print "failures: $fails"; exit $(( fails > 0 ))
