#!/usr/bin/env zsh
# Argument and environment validation of libexec/mediamill. Needs no media tools: vips/ffmpeg
# are replaced by `true` and the input is empty, so a valid run ends at "nothing to do".
set -u
here="${0:A:h}"; mm="$here/../libexec/mediamill"
w="$(mktemp -d)"; trap 'rm -rf -- "$w"' EXIT
fails=0
assert() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fails=$((fails+1)); fi }
export MM_VIPS=true MM_FFMPEG=true
mkdir -p "$w/in"

# run [env assignments...] -- [args...]: rc in $rc, stderr in $w/err
run() { local -a envs; while [[ "$1" != -- ]]; do envs+=("$1"); shift; done; shift
        env "${envs[@]}" "$mm" "$@" "$w/in" "$w/out" >/dev/null 2>"$w/err"; rc=$? }

for bad in 0 abc -1 2x; do
  run MM_JOBS="$bad" --
  assert "MM_JOBS='$bad': usage error (exit 1)"  '[[ $rc -eq 1 ]] && grep -q "^MM_JOBS must be a positive integer" "$w/err"'
done
run MM_JOBS=abc -- --jobs 2
assert "valid --jobs overrides bad MM_JOBS"     '[[ $rc -eq 0 ]]'
run MM_JOBS=3 --
assert "MM_JOBS=3 accepted"                     '[[ $rc -eq 0 ]]'
for bad in 0 abc; do
  run -- --jobs "$bad"
  assert "--jobs $bad: usage error (exit 1)"    '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
done
# --format: lowercase jpg|jxl|avif only; with no value it swallows the input and still fails
for bad in bmp JPG ""; do
  run -- --format "$bad"
  assert "--format '$bad': usage error (exit 1)" '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
done
run -- --format
assert "--format without a value: usage error" '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
"$mm" --format >/dev/null 2>"$w/err"; rc=$?
assert "--format as the last argument: usage error" '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
run -- --format=jxl
assert "--format=jxl accepted"                  '[[ $rc -eq 0 ]]'
run -- --format avif
assert "--format avif accepted"                 '[[ $rc -eq 0 ]]'
run MM_FORMAT=webp --
assert "MM_FORMAT=webp: usage error (exit 1)"   '[[ $rc -eq 1 ]] && grep -q "^MM_FORMAT must be one of jpg, jxl, avif, got: webp" "$w/err"'
run MM_FORMAT=webp -- --format avif
assert "valid --format overrides bad MM_FORMAT" '[[ $rc -eq 0 ]]'
run MM_FORMAT=jxl --
assert "MM_FORMAT=jxl accepted"                 '[[ $rc -eq 0 ]]'
# --encoder-opts: syntax is checked up front (the stubbed vips accepts any name, see single.test.sh)
for bad in "Q=[5]" "Q=65,," "=5"; do
  run -- --encoder-opts "$bad"
  assert "--encoder-opts '$bad': usage error"  '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
done
"$mm" --encoder-opts >/dev/null 2>"$w/err"; rc=$?
assert "--encoder-opts without a value: usage error" '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
run -- --encoder-opts 'Q=65,effort=6'
assert "--encoder-opts Q=65,effort=6 accepted" '[[ $rc -eq 0 ]]'
run -- --encoder-opts=Q=65
assert "--encoder-opts=Q=65 accepted"           '[[ $rc -eq 0 ]]'
run MM_ENCODER_OPTS='Q=]' --
assert "bad MM_ENCODER_OPTS: usage error"       '[[ $rc -eq 1 ]] && grep -q "^MM_ENCODER_OPTS must be a comma-separated list of name or name=value, got: Q=]" "$w/err"'
run MM_ENCODER_OPTS='Q=]' -- --encoder-opts Q=60
assert "valid --encoder-opts overrides bad MM_ENCODER_OPTS" '[[ $rc -eq 0 ]]'

# --max-width / --max-height: whole pixels, 1 to 10000000, no leading zero (it could read as octal)
for o in width height; do
  v="MM_MAX_${(U)o}"
  for bad in 0 abc -1 1.5 100px 010 10000001 99999999999999999999 ""; do
    run -- --max-$o "$bad"
    assert "--max-$o '$bad': usage error"       '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
  done
  run -- --max-$o=0
  assert "--max-$o=0: usage error"              '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
  "$mm" --max-$o >/dev/null 2>"$w/err"; rc=$?
  assert "--max-$o without a value: usage error" '[[ $rc -eq 1 ]] && grep -q "^usage:" "$w/err"'
  run -- --max-$o 1920
  assert "--max-$o 1920 accepted"               '[[ $rc -eq 0 ]]'
  run -- --max-$o=10000000
  assert "--max-$o=10000000 accepted"           '[[ $rc -eq 0 ]]'
  run $v=1920 --
  assert "$v=1920 accepted"                     '[[ $rc -eq 0 ]]'
  run $v=big --
  assert "bad $v: usage error"                  '[[ $rc -eq 1 ]] && grep -q "^$v must be a whole number of pixels from 1 to 10000000, got: big" "$w/err"'
  run $v=big -- --max-$o 1920
  assert "valid --max-$o overrides bad $v"      '[[ $rc -eq 0 ]]'
done

# --convert-webp / MM_CONVERT_WEBP: a switch, the variable takes 0 or 1
run -- --convert-webp
assert "--convert-webp accepted"                '[[ $rc -eq 0 ]]'
for ok in 0 1 ""; do
  run MM_CONVERT_WEBP="$ok" --
  assert "MM_CONVERT_WEBP='$ok' accepted"       '[[ $rc -eq 0 ]]'
done
run MM_CONVERT_WEBP=yes --
assert "MM_CONVERT_WEBP=yes: usage error"       '[[ $rc -eq 1 ]] && grep -q "^MM_CONVERT_WEBP must be 0 or 1, got: yes" "$w/err"'
run MM_CONVERT_WEBP=yes -- --convert-webp
assert "--convert-webp overrides bad MM_CONVERT_WEBP" '[[ $rc -eq 0 ]]'

# --help explains the options with examples; a mistake prints only the short usage
"$mm" --help >/dev/null 2>"$w/err"
assert "--help: usage, size limits and examples" 'grep -q "^usage:" "$w/err" && grep -q "^  --max-width N " "$w/err" && grep -q "^  --max-height N " "$w/err" && grep -q "^Examples:" "$w/err"'
# every option is explained, and the encoder defaults shown are the ones the worker uses
for o in "--format F" "--encoder-opts LIST" --convert-webp "--jobs N" --force --quiet --extract-only --help; do
  assert "--help explains $o"                   'grep -q -e "^  $o  " "$w/err"'
done
source "$here/../libexec/mediamill-lib.zsh"
for f in $mm_formats; do
  mm_vips_opts "$f"; defaults="${${REPLY#\[}%\]}"
  assert "--help prints the $f encoder defaults" '[[ -n "$defaults" ]] && grep -qE "^  $f +$defaults\$" "$w/err"'
done
run -- --max-width 0
assert "usage error: short text, points to --help" 'grep -q "mediamill --help" "$w/err" && ! grep -q "^Examples:" "$w/err"'

print "failures: $fails"; exit $(( fails > 0 ))
