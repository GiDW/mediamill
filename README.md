# mediamill

Recursively converts a tree of images to optimised JPEG (libvips with mozjpeg), or on request to JPEG XL or AVIF, and animated GIFs to MP4 (ffmpeg), copying every other file unchanged, WebP included. Directory structure is mirrored, files are processed in parallel, and re-runs only touch what changed.

It runs as a container, so a Mac and a Linux server produce byte-identical output from one image: `ghcr.io/gidw/mediamill` (linux/amd64 and linux/arm64).

## What happens to each file

| Input extension (any case) | Result |
|---|---|
| `jpg` `jpeg` `jp2` `jfif` `pjpeg` `pjp` `png` `heic` | `<name>.jpg` (default), encoded with `Q=75, keep=none, trellis-quant, interlace, optimize-coding, optimize-scans, quant-table=3, subsample_mode=on`; EXIF orientation is applied to the pixels, an embedded colour profile (Display P3, CMYK) is converted to sRGB and transparency is flattened |
| the same, with `--format jxl` | `<name>.jxl` (libjxl, `Q=80`, default effort) |
| the same, with `--format avif` | `<name>.avif` (AV1 via aom, `Q=55`, 4:4:4, 8-bit, `effort=4`) |
| `gif` | `<name>.mp4`, `libx264 -crf 24 -preset slow`, `yuv420p`, even dimensions, `faststart` |
| `webp` | copied as is, animated ones too; with `--convert-webp`, converted like the images above |
| anything else (including existing `avif` and `jxl` files) | copied as is |

WebP files are usually smaller than the JPEG they would become, and converting them loses quality, so they are copied unless you ask for `--convert-webp`. That option keeps only the first frame of an animated WebP. The extension decides, not the content: WebP data in a file called `x.jpg` is converted to a real JPEG, and an `x.webp` that holds something else is copied without a check.

With `--format jxl` or `avif`, EXIF orientation is still applied, but the colour space is kept: a Display P3 photo stays P3, with its ICC profile embedded, and transparency is kept. CMYK sources are still converted to sRGB, and so are greyscale sources in AVIF (JPEG XL keeps them grey with their profile). Every other piece of metadata (EXIF, GPS, XMP, IPTC) is removed in all formats. HDR is not kept: an iPhone HDR photo comes out as its SDR base image (still P3), because the HEIC gain map is dropped. AVIF encoding is much slower than JPEG (about 13 s of CPU for a 12 MP photo, against under 1 s for JPEG).

Every output name must come from exactly one source. Before converting anything, mediamill checks the whole tree for sources that would land on the same name, such as `IMG_0001.HEIC` + `IMG_0001.PNG` (both `IMG_0001.jpg`), `clip.gif` + `clip.mp4`, or `photo.png` next to a folder called `photo.jpg`, or with `--format avif`, `x.png` next to an `x.avif` that would be copied. Names are compared case-insensitively, so `Pic.png` + `pic.heic` counts too. `x.webp` next to `x.jpg` clashes only with `--convert-webp`. If there are clashes it prints one `CLASH` line per output name, writes nothing and exits with `3`; rename the sources and run again:

```text
CLASH IMG_0001.jpg <- IMG_0001.HEIC, IMG_0001.PNG
mediamill: 1 output name(s) claimed by more than one source; rename the sources and re-run (nothing was written)
```

## Requirements

- Podman with a working rootless setup. On macOS that means a running `podman machine`; on Linux, rootless podman with `crun` (the default on Arch and Fedora).
- zsh installed on the host (the default shell on macOS; `pacman -S zsh` / `dnf install zsh` on Linux). It runs the wrapper, whatever shell you call it from. Nothing else: vips and ffmpeg live inside the image.

## Install

The wrapper, `bin/mediamill`, is a normal executable. Clone the repository and link the wrapper into a directory on your `PATH`:

```sh
git clone https://github.com/GiDW/mediamill [CHOSEN_MEDIAMILL_PATH]
mkdir -p ~/.local/bin
ln -s [CHOSEN_MEDIAMILL_PATH]/bin/mediamill ~/.local/bin/mediamill
```

`~/.local/bin` is on the `PATH` by default on most Linux distributions. On macOS, add it to your shell startup file (`export PATH="$HOME/.local/bin:$PATH"`), or link into another directory already on your `PATH`. Because it is a symlink, a `git pull` updates the wrapper in place.

Coming from the old `source …/host/mediamill.zsh` line: remove it from `~/.zshrc`. The file no longer exists, and a leftover function would shadow the executable.

The first run pulls the image (about 90 MB compressed).

## Update

There are two parts to keep current: the wrapper in your clone and the container image. Podman does not check for a newer `latest` on its own, so an update is always explicit:

```sh
git -C [CHOSEN_MEDIAMILL_PATH] pull
podman pull ghcr.io/gidw/mediamill:latest
```

Usually only the image changes; pulling the clone is needed when `bin/mediamill` changed (see `git log -- bin/`). The image is rebuilt weekly with current base packages even when nothing in this repository changed, so `podman pull` alone is worth running now and then.

To check what you have, compare the image's version label with `VERSION` on the main branch:

```sh
podman image inspect ghcr.io/gidw/mediamill:latest --format '{{index .Config.Labels "org.opencontainers.image.version"}}'
```

To stay on a fixed version instead of `latest`, set `MEDIAMILL_IMAGE` in your `~/.zshrc`. Every push publishes a `<version>` tag (the contents of `VERSION`, for example `2.0.0`) and a `sha-<short commit>` tag; weekly rebuilds add a `YYYYMMDD` tag:

```sh
export MEDIAMILL_IMAGE=ghcr.io/gidw/mediamill:2.0.0
```

Old images are not removed by a pull. Reclaim the space with `podman image prune`.

## Usage

```
mediamill [--jobs N] [--force] [--quiet] [--format jpg|jxl|avif] [--encoder-opts LIST] [--max-width N] [--max-height N] [--convert-webp] <input-dir> <output-dir>
mediamill [--force] [--quiet] [--format jpg|jxl|avif] [--encoder-opts LIST] [--max-width N] [--max-height N] [--convert-webp] <image|gif> [<output-file>]
mediamill [--jobs N] [--force] [--quiet] [--format jpg|jxl|avif] [--encoder-opts LIST] [--max-width N] [--max-height N] [--extract-only] <file.pdf> [<out-dir>]
mediamill --help
```

`--help` explains every option and prints the default encoder settings of each format.

Convert a whole tree. The output directory is created if needed and must not be the input or inside it:

```sh
mediamill ~/Pictures/2026-trip ~/Pictures/2026-trip-web
```

Convert a single file into the current directory (`IMG_0042.jpg`; a second run without `--force` skips it, a name clash gets `_2`, `_3`, …):

```sh
cd ~/Desktop
mediamill ~/Pictures/IMG_0042.heic
```

Convert a single file to an explicit path (parent directories are created):

```sh
mediamill ~/Downloads/funny.gif ~/Videos/clips/funny.mp4
```

Convert to AVIF or JPEG XL instead of JPEG. An explicit output file must have the format's extension (`.jpg` or `.jpeg` for `jpg`); otherwise mediamill exits with `1`:

```sh
mediamill --format avif ~/Pictures/2026-trip ~/Pictures/2026-trip-avif
mediamill --format jxl ~/Pictures/IMG_0042.heic ~/Desktop/IMG_0042.jxl
```

Convert WebP files too, instead of copying them. Without the option a single WebP is copied as well, and an explicit output file must then end in `.webp`; otherwise mediamill exits with `1`:

```sh
mediamill --convert-webp ~/Pictures/raw ~/Pictures/out
mediamill --convert-webp ~/Downloads/picture.webp ~/Desktop/picture.jpg
```

Change single encoder settings. Each `name=value` replaces the default setting of that name, anything new is added, and the other defaults stay (the defaults are in the table under "What happens to each file"). A switch such as `interlace` is turned off with `interlace=false`; `_` and `-` in names are interchangeable:

```sh
mediamill --format avif --encoder-opts 'Q=65,effort=6' ~/Pictures/raw ~/Pictures/out
mediamill --encoder-opts 'Q=85,interlace=false' ~/Pictures/IMG_0042.heic
```

The names are libvips save options (`vips jpegsave`, `vips jxlsave`, `vips heifsave` list them). An unknown name or a bad value stops the run with exit `1` before anything is written. Settings are applied as given, including `keep=all`, which keeps EXIF and GPS. Existing outputs are not re-encoded when only the settings change: use `--force` for that.

Shrink large files. Images and GIFs that exceed a limit are scaled down to fit, keeping their aspect ratio; smaller ones are never enlarged. Give one limit or both (the result then fits within both):

```sh
mediamill --max-width 1920 ~/Pictures/raw ~/Pictures/web
mediamill --max-width 2048 --max-height 2048 ~/Pictures/raw ~/Pictures/web   # longest side at most 2048
```

The limits apply to the picture as displayed, after EXIF rotation. MP4 dimensions are rounded down to even numbers, with a minimum of 2. Files that are copied, such as `webp` (without `--convert-webp`) and existing `mp4`, `avif` and `jxl` files, keep their size, and so does everything with `--extract-only`. As with encoder settings, changing a limit does not redo existing outputs: use `--force` for that.

Limit parallelism, for example on a shared machine:

```sh
mediamill --jobs 2 ~/Pictures/raw ~/Pictures/out
```

Silent unless something fails, for scripts and cron:

```sh
mediamill --quiet ~/Pictures/raw ~/Pictures/out || echo "some files failed"
```

### PDFs

When the input is a PDF, mediamill extracts the images embedded in it (`pdfimages -all`, native resolution and format), names them `0000.jpg`, `0001.jpg`, … in document order, and converts them like any folder. The output folder defaults to `./<stem>/` and is reused on re-runs, so an unchanged PDF is a no-op and a re-saved PDF is reconverted.

```sh
mediamill scans.pdf                 # -> ./scans/0000.jpg ...
mediamill scans.pdf ~/Pictures/scans
mediamill --extract-only scans.pdf raw/   # keep the extracted files as they are (png, jpg, ...)
```

`--extract-only` skips the optimisation step; the folder then holds the extracted files with lowercase extensions, overwritten on every run. Images `pdfimages` writes in formats mediamill does not convert (`.jb2`, `.ccitt`/`.params`, `.tif`) are kept unchanged in both modes. PDFs inside a directory tree are not extracted; they are copied like any other non-media file.

### Re-runs

A target that already exists and is newer than its source is skipped, so interrupting a run and starting it again continues where it stopped, and adding new files to the input converts only those. `--force` rewrites everything. Outputs whose source was removed are never deleted. The same goes for outputs under another name: after switching `--format` or `--convert-webp`, the earlier `x.jpg` stays next to the new `x.webp`.

Files are written to a temporary name and renamed when complete, so a killed run leaves no half-written output. Ctrl-C stops all workers.

### Options and environment

| Option / variable | Meaning | Default |
|---|---|---|
| `--jobs N` | files converted in parallel | number of CPUs visible to the container |
| `--force` | rewrite targets even when up to date | off |
| `--quiet` | print nothing on stdout; failures still go to stderr and the exit code is unchanged | off |
| `--format jpg\|jxl\|avif` | image output format | `jpg` |
| `--encoder-opts LIST` | comma-separated encoder settings that replace the format's defaults | |
| `--max-width N` | shrink images and GIFs wider than `N` pixels | no limit |
| `--max-height N` | shrink images and GIFs higher than `N` pixels | no limit |
| `--convert-webp` | convert WebP images to the output format instead of copying them | off |
| `--extract-only` | PDF input only: stop after extraction and rename, do not convert | off |
| `MM_JOBS=N` | same as `--jobs`, for the wrapper | |
| `MM_FORMAT=F` | same as `--format`, for the wrapper; `--format` wins | |
| `MM_ENCODER_OPTS=LIST` | same as `--encoder-opts`, for the wrapper; the option wins | |
| `MM_MAX_WIDTH=N`, `MM_MAX_HEIGHT=N` | same as `--max-width` and `--max-height`, for the wrapper; the options win | |
| `MM_CONVERT_WEBP=1` | same as `--convert-webp`, for the wrapper (`0` or empty: copy); the option wins | |
| `MEDIAMILL_IMAGE` | image the wrapper runs | `ghcr.io/gidw/mediamill:latest` |

Exit codes: `0` success, `1` usage or input error, `2` finished but one or more files failed (see the `FAIL` lines), `3` output name clashes, nothing converted (see the `CLASH` lines).

Output lines: `JPG` (or `JXL`, `AVIF`), `MP4`, `CP` and `SKIP` per file on stdout, `RAW` per file with `--extract-only`, and `PDF <file>: <n> images` after a PDF; `FAIL <file>: <reason>` and `CLASH <output> <- <sources>` on stderr.

## Platform notes

**macOS (podman machine).** Input and output paths must be under `/Users`, `/private` or `/var/folders`, the only directories the VM shares with the host. `/tmp` is a symlink to `/private/tmp`, so use the latter. Parallelism is capped by the CPUs assigned to the machine (`podman machine inspect`). Output files are owned by you.

**Linux (rootless podman).** The container user is mapped onto you with `--userns=keep-id:uid=65532,gid=65532` and your supplementary groups are kept with `--group-add keep-groups`, so output written to a group-shared directory (for example a `media` group) gets your user and that group. `keep-groups` requires the `crun` runtime.

## Without the wrapper

The wrapper only assembles a `podman run`. The equivalent by hand:

```sh
podman run --rm -it --init \
  --userns=keep-id:uid=65532,gid=65532 \
  -v /path/to/input:/in:ro \
  -v /path/to/output:/out \
  ghcr.io/gidw/mediamill:latest --jobs 4 /in /out
```

Inside the image the tool is `/usr/local/bin/mediamill` (from `libexec/` in this repository, not meant to run on the host); `/in` is the read-only input, `/out` the writable output and working directory.

## Development

```sh
podman build -t localhost/mediamill:dev .          # builds libvips against mozjpeg; the build fails if that linkage is lost
test/worker.test.sh                                # per-file worker: naming, encoder options, size limits, webp copy, skip/force, failure and signal cleanup
test/clash.test.sh                                 # clash preflight (vips/ffmpeg stubbed, runs anywhere)
test/cli.test.sh                                   # option and MM_JOBS validation (no media tools needed)
test/opts.test.sh                                  # --encoder-opts merging and validation (zsh only)
test/pdf.test.sh                                   # PDF input flow
test/single.test.sh                                # single-file mode per --format, --encoder-opts preflight, size limits, webp
test/wrapper.test.sh                               # host wrapper: the podman command it builds (podman stubbed)
test/syntax.test.sh                                # zsh -n on every script
```

`clash`, `cli`, `opts`, `wrapper` and `syntax` need only zsh. The others need vips, vipsheader, ffmpeg and pdfimages; the image has all of them, so the simplest way to run one is inside it:

```sh
podman run --rm -v "$PWD:/repo:ro" --entrypoint zsh localhost/mediamill:dev /repo/test/worker.test.sh
```

CI builds both architectures on native runners, smoke-tests the pushed image, runs the `test/*.test.sh` suites inside it (the image ships `vipsheader` for them) and rebuilds weekly without cache, which picks up Debian security fixes. Renovate keeps the pinned mozjpeg, libvips, ffmpeg and action versions current. Actions are pinned to commit SHAs in `.github/workflows/actions.lock`, and the build verifies the mozjpeg tag against its commit and the libvips tarball against its sha256; Renovate updates each digest together with its version. Base images stay on tags so the weekly rebuild picks up Debian updates.

## License

MIT (see `LICENSE`) for the code in this repository. The published image also bundles third-party software under its own licences: libvips (LGPL-2.1-or-later), mozjpeg (BSD-style), libheif (LGPL-3.0-or-later), libaom (BSD-2-Clause), libjxl (BSD-3-Clause), and a static ffmpeg build that includes libx264 (GPL).
