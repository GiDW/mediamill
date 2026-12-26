#!/usr/bin/env zsh
# Single-file mode of libexec/mediamill with --format, and the --encoder-opts preflight. Requires vips + vipsheader (the image has them).
set -u
here="${0:A:h}"; mm="$here/../libexec/mediamill"
w="$(mktemp -d)"; trap 'rm -rf -- "$w"' EXIT
fails=0
assert() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fails=$((fails+1)); fi }
vips black "$w/a.png" 32 32
mkdir -p "$w/cwd"; cd "$w/cwd"

"$mm" --format avif "$w/a.png" >/dev/null 2>&1; rc=$?
assert "default name follows the format (a.avif)" '[[ $rc -eq 0 && -s a.avif && "$(vipsheader -f vips-loader a.avif)" == heifload ]]'
"$mm" --format avif "$w/a.png" >/dev/null 2>&1
assert "second run without output gets a_2.avif"  '[[ -s a_2.avif ]]'
"$mm" "$w/a.png" >/dev/null 2>&1
assert "no --format: a.jpg"                       '[[ -s a.jpg && "$(vipsheader -f vips-loader a.jpg)" == jpegload ]]'
"$mm" --format jxl "$w/a.png" "$w/o/OUT.JXL" >/dev/null 2>&1; rc=$?
assert "uppercase explicit extension accepted"     '[[ $rc -eq 0 && "$(vipsheader -f vips-loader "$w/o/OUT.JXL")" == jxlload ]]'
"$mm" --format jpg "$w/a.png" "$w/o/x.JPEG" >/dev/null 2>&1; rc=$?
assert "jpg accepts .JPEG"                          '[[ $rc -eq 0 && -s "$w/o/x.JPEG" ]]'
"$mm" --format avif "$w/a.png" "$w/o/wrong.jpg" >/dev/null 2>"$w/err"; rc=$?
assert "mismatched extension: exit 1, nothing written" '[[ $rc -eq 1 && ! -e "$w/o/wrong.jpg" ]] && grep -q "^output must end in .avif for --format avif" "$w/err"'
"$mm" "$w/a.png" "$w/o/wrong.webp" >/dev/null 2>"$w/err"; rc=$?
assert "jpg into .webp rejected too"               '[[ $rc -eq 1 && ! -e "$w/o/wrong.webp" ]]'

# An option vips does not know fails once, up front, with nothing written (any mode)
"$mm" --format avif --encoder-opts 'Q=60,bogus=1' "$w/a.png" "$w/o/b.avif" >/dev/null 2>"$w/err"; rc=$?
assert "unknown encoder option: exit 1, nothing written" '[[ $rc -eq 1 && ! -e "$w/o/b.avif" ]] && grep -q "^mediamill: invalid --encoder-opts for avif" "$w/err"'
mkdir -p "$w/tree"; cp "$w/a.png" "$w/tree/"
"$mm" --encoder-opts 'bogus=1' "$w/tree" "$w/tout" >/dev/null 2>"$w/err"; rc=$?
assert "directory mode: same preflight, nothing written" '[[ $rc -eq 1 && ! -e "$w/tout" ]] && ! grep -q "^FAIL" "$w/err"'
"$mm" --format jxl --encoder-opts 'Q=40' "$w/a.png" "$w/o/c.jxl" >/dev/null 2>&1; rc=$?
assert "valid encoder option converts"           '[[ $rc -eq 0 && "$(vipsheader -f vips-loader "$w/o/c.jxl")" == jxlload ]]'

# --max-width / --max-height reach the worker, and the option wins over the environment
vips black "$w/wide.png" 400 200
MM_MAX_WIDTH=300 "$mm" --max-width 100 "$w/wide.png" "$w/o/w.jpg" >/dev/null 2>&1
assert "--max-width 100: 100x50, wins over MM_MAX_WIDTH" '[[ "$(vipsheader -f width "$w/o/w.jpg")x$(vipsheader -f height "$w/o/w.jpg")" == 100x50 ]]'
mkdir -p "$w/wtree"; cp "$w/wide.png" "$w/wtree/"
"$mm" --max-height=20 "$w/wtree" "$w/wout" >/dev/null 2>&1
assert "directory mode: --max-height=20: 40x20"   '[[ "$(vipsheader -f width "$w/wout/wide.jpg")x$(vipsheader -f height "$w/wout/wide.jpg")" == 40x20 ]]'

# webp is copied unless --convert-webp; an explicit output name must match what is written
vips black "$w/p.webp" 40 20; cp "$w/p.webp" "$w/UP.WEBP"
"$mm" "$w/p.webp" >/dev/null 2>&1; rc=$?
assert "webp, no output: copied as p.webp"        '[[ $rc -eq 0 && ! -e p.jpg ]] && cmp -s "$w/p.webp" p.webp'
"$mm" "$w/p.webp" >/dev/null 2>&1
assert "webp, second run: p_2.webp"               'cmp -s "$w/p.webp" p_2.webp'
"$mm" "$w/UP.WEBP" >/dev/null 2>&1; rc=$?
assert "webp, uppercase extension kept"           '[[ $rc -eq 0 && -n "$(ls | grep -x UP.WEBP)" ]]'
"$mm" --format avif --max-width 10 "$w/UP.WEBP" "$w/o/q.webp" >/dev/null 2>&1; rc=$?
assert "webp to explicit .webp: copied, limits and format ignored" '[[ $rc -eq 0 ]] && cmp -s "$w/p.webp" "$w/o/q.webp"'
"$mm" "$w/p.webp" "$w/o/p.jpg" >/dev/null 2>"$w/err"; rc=$?
assert "webp to .jpg: exit 1, nothing written, names --convert-webp" '[[ $rc -eq 1 && ! -e "$w/o/p.jpg" ]] && grep -q "^output must end in .webp.*--convert-webp" "$w/err"'
"$mm" --convert-webp --max-width 10 "$w/p.webp" "$w/o/p.jpg" >/dev/null 2>&1; rc=$?
assert "--convert-webp to .jpg: real jpeg, limit applied" '[[ $rc -eq 0 && "$(vipsheader -f vips-loader "$w/o/p.jpg")" == jpegload && "$(vipsheader -f width "$w/o/p.jpg")" == 10 ]]'
MM_CONVERT_WEBP=1 "$mm" "$w/p.webp" >/dev/null 2>&1; rc=$?
assert "MM_CONVERT_WEBP=1, no output: p.jpg"      '[[ $rc -eq 0 && "$(vipsheader -f vips-loader p.jpg)" == jpegload ]]'
"$mm" --convert-webp "$w/p.webp" "$w/o/r.webp" >/dev/null 2>"$w/err"; rc=$?
assert "--convert-webp to .webp: exit 1, nothing written" '[[ $rc -eq 1 && ! -e "$w/o/r.webp" ]] && grep -q "^output must end in .jpg for --format jpg" "$w/err"'

print "failures: $fails"; exit $(( fails > 0 ))
