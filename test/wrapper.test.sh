#!/usr/bin/env zsh
# Host wrapper bin/mediamill: the podman command it assembles. podman is replaced by a stub on
# PATH that records its arguments, so this needs neither podman nor the image.
set -u
here="${0:A:h}"; wrapper="$here/../bin/mediamill"
w="$(mktemp -d)"; trap 'rm -rf -- "$w"' EXIT
w="${w:A}"   # the wrapper resolves paths (macOS: /var -> /private/var); expectations must match
fails=0
assert() { if eval "$2"; then print "ok   $1"; else print "FAIL $1"; fails=$((fails+1)); fi }
mkdir -p "$w/stub" "$w/in/sub" "$w/cwd"; touch "$w/in/a b.png"
print -r -- '#!/bin/sh
: > "$STUB_ARGS"; for a in "$@"; do printf "%s\n" "$a" >> "$STUB_ARGS"; done; exit "${STUB_RC:-0}"' > "$w/stub/podman"
chmod +x "$w/stub/podman"
export PATH="$w/stub:$PATH" STUB_ARGS="$w/args"
unset MEDIAMILL_IMAGE MM_JOBS MM_FORMAT MM_ENCODER_OPTS MM_MAX_WIDTH MM_MAX_HEIGHT MM_CONVERT_WEBP

# run [args...]: from $w/cwd, stdin not a terminal (so no -it); rc in $rc, podman argv in $got
run() { rm -f -- "$w/args"; (cd "$w/cwd" && "$wrapper" "$@" </dev/null >/dev/null 2>"$w/err"); rc=$?
        got="$(cat "$w/args" 2>/dev/null)" }
base=(run --rm --init --userns=keep-id:uid=65532,gid=65532 -w /out)
[[ "$OSTYPE" == linux* ]] && base+=(--group-add keep-groups)
img=ghcr.io/gidw/mediamill:latest
want() { print -rl -- "${base[@]}" "$@" }

run "$w/in" "$w/out"
assert "directory: ro input, output mounted, /in /out" '[[ $rc -eq 0 && "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
assert "directory: output created on the host" '[[ -d "$w/out" ]]'
run --jobs 3 --force "$w/in" "$w/out"
assert "options passed through after the image" '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img --jobs 3 --force /in /out)" ]]'
run "$w/in/a b.png"
assert "file, no output: parent ro, cwd as /out"  '[[ $rc -eq 0 && "$got" == "$(want -v "$w/in:/in:ro" -v "$w/cwd:/out" $img "/in/a b.png")" ]]'
run --quiet "$w/in/a b.png" "$w/o/deep/x.jpg"
assert "file with output: its parent as /out"     '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/o/deep:/out" $img --quiet "/in/a b.png" /out/x.jpg)" ]]'
assert "file with output: parent created"         '[[ -d "$w/o/deep" ]]'
(cd "$w/cwd" && ln -s ../in rel) && run rel/"a b.png" x.jpg
assert "relative paths resolved (through a symlink)" '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/cwd:/out" $img "/in/a b.png" /out/x.jpg)" ]]'
MM_JOBS=2 run "$w/in" "$w/out"
assert "MM_JOBS forwarded"                        '[[ "$got" == "$(want -e MM_JOBS -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
run --format avif "$w/in" "$w/out"
assert "--format and its value passed through"    '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img --format avif /in /out)" ]]'
run --format=jxl "$w/in" "$w/out"
assert "--format=jxl passed through"              '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img --format=jxl /in /out)" ]]'
MM_FORMAT=avif run "$w/in" "$w/out"
assert "MM_FORMAT forwarded"                      '[[ "$got" == "$(want -e MM_FORMAT -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
run --encoder-opts 'Q=65,effort=6' "$w/in" "$w/out"
assert "--encoder-opts and its value passed through" '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img --encoder-opts Q=65,effort=6 /in /out)" ]]'
MM_ENCODER_OPTS=Q=60 run "$w/in" "$w/out"
assert "MM_ENCODER_OPTS forwarded"                '[[ "$got" == "$(want -e MM_ENCODER_OPTS -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
run --max-width 1920 --max-height 1080 "$w/in" "$w/out"
assert "--max-width/--max-height and values passed through" '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img --max-width 1920 --max-height 1080 /in /out)" ]]'
MM_MAX_WIDTH=1920 MM_MAX_HEIGHT=1080 run "$w/in" "$w/out"
assert "MM_MAX_WIDTH and MM_MAX_HEIGHT forwarded" '[[ "$got" == "$(want -e MM_MAX_WIDTH -e MM_MAX_HEIGHT -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
run --convert-webp "$w/in" "$w/out"
assert "--convert-webp passed through"            '[[ "$got" == "$(want -v "$w/in:/in:ro" -v "$w/out:/out" $img --convert-webp /in /out)" ]]'
MM_CONVERT_WEBP=1 run "$w/in" "$w/out"
assert "MM_CONVERT_WEBP forwarded"                '[[ "$got" == "$(want -e MM_CONVERT_WEBP -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
MM_JOBS=2 MM_FORMAT=avif run "$w/in" "$w/out"
assert "MM_JOBS and MM_FORMAT forwarded"          '[[ "$got" == "$(want -e MM_JOBS -e MM_FORMAT -v "$w/in:/in:ro" -v "$w/out:/out" $img /in /out)" ]]'
MEDIAMILL_IMAGE=localhost/mediamill:dev run "$w/in" "$w/out"
assert "MEDIAMILL_IMAGE honoured"                 '[[ "$got" == *$'"'"'\nlocalhost/mediamill:dev\n'"'"'* ]]'
run --help
assert "--help runs the image's help"             '[[ $rc -eq 0 && "$got" == "$(print -l run --rm $img --help)" ]]'
STUB_RC=2 run "$w/in" "$w/out"
assert "podman exit code passed through"          '[[ $rc -eq 2 ]]'
ln -s "$wrapper" "$w/stub/mediamill"
(cd "$w/cwd" && mediamill "$w/in" "$w/out2" </dev/null >/dev/null 2>&1); rc=$?
assert "runs from PATH through a symlink"         '[[ $rc -eq 0 && -d "$w/out2" ]]'

# usage and input errors: exit 1, podman never called
for c in "" "$w/in" "$w/missing $w/out" "$w/in $w/in/sub" "$w/in $w/in" "a b c" "--format" "--format $w/in" "--encoder-opts" "--max-width" "--max-height"; do
  run ${=c}
  assert "error '${c//$w/…}': exit 1, no podman" '[[ $rc -eq 1 && ! -e "$w/args" && -s "$w/err" ]]'
done

print "failures: $fails"; exit $(( fails > 0 ))
