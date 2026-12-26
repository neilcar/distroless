#!/usr/bin/env bash
# Smoke-test a locally loaded image. Usage: test_images.sh <image-ref> <image> <variant>
set -euo pipefail
ref=$1 image=$2 variant=$3
fail() { echo "SMOKE FAIL ($image/$variant): $*" >&2; exit 1; }

user=$(docker inspect --format '{{.Config.User}}' "$ref")
if [[ "$image" == "photoprism-base" || "$image" == "debug" || "$image" == "rust" ]]; then  # root (photoprism-base: owner's decision; debug: reaches a target's files; rust: job containers write the workspace)
  [[ "$user" == "0" || "$user" == "root" || "$user" == "0:0" ]] || fail "user is '$user'"
elif [[ "$image" == "stash-base" ]]; then  # Stash's pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "stash" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "sabnzbd-base" ]]; then  # SABnzbd's pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "sabnzbd" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "servarr-base" ]]; then  # the Servarr pods run as 1000:1000
  [[ "$user" == "1000" || "$user" == "servarr" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "roon-base" ]]; then  # Roon's pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "roon" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "python-ssh" ]]; then  # the feral-janitor Job runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "janitor" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "valkey" ]]; then  # photoprism-index-redis's pod runs as 999:999
  [[ "$user" == "999" || "$user" == "valkey" || "$user" == "999:999" ]] || fail "user is '$user'"
elif [[ "$image" == "beets-base" ]]; then  # beets' pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "beets" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "flaresolverr-base" ]]; then  # FlareSolverr's pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "flaresolverr" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "jdownloader-base" ]]; then  # JDownloader's pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "jdownloader" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "postgres" || "$image" == "timescaledb" ]]; then  # the lxdk8s Postgres pods run as 70:70 (the alpine image's postgres)
  [[ "$user" == "70" || "$user" == "postgres" || "$user" == "70:70" ]] || fail "user is '$user'"
elif [[ "$image" == "runner-base" ]]; then  # the ARC runner runs as 1001, as the official runner image
  [[ "$user" == "1001" || "$user" == "runner" || "$user" == "1001:1001" ]] || fail "user is '$user'"
elif [[ "$image" == "n8n-base" ]]; then  # n8n's pods run as 1000:1000 (upstream's node user)
  [[ "$user" == "1000" || "$user" == "node" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "music-videos-base" ]]; then  # the music-video fetcher Job runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "mv" || "$user" == "1000:1000" ]] || fail "user is '$user'"
elif [[ "$image" == "litellm-base" ]]; then  # LiteLLM's pod runs as 1000:1000
  [[ "$user" == "1000" || "$user" == "litellm" || "$user" == "1000:1000" ]] || fail "user is '$user'"
else
  [[ "$user" == "65532" || "$user" == "nonroot" || "$user" == "65532:65532" ]] || fail "user is '$user'"
fi

has_file() { docker run --rm --entrypoint "" "$ref" "$@" >/dev/null 2>&1; }
tool() { docker run --rm --entrypoint "$1" "$ref" "${@:2}"; }
# Every script must find its interpreter (no shell in the image, so look from outside).
shebang_audit() {
  local root cid image_path
  root=$(mktemp -d)
  cid=$(docker create --entrypoint /none "$ref")
  docker export "$cid" | tar -x -C "$root" --exclude='dev' --exclude='dev/*'
  docker rm "$cid" >/dev/null
  image_path=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$ref" \
    | sed -n 's/^PATH=//p')
  python3 -I "$(dirname "$0")/shebang_audit.py" "$root" "${image_path:-/usr/sbin:/sbin:/usr/bin:/bin}" \
    || fail "scripts whose interpreter is missing (see above)"
  rm -rf "$root"
}
if [[ "$variant" == "runtime" ]]; then
  ! docker run --rm --entrypoint /bin/sh "$ref" -c true >/dev/null 2>&1 || fail "runtime image has a shell"
  ! docker run --rm --entrypoint /sbin/apk "$ref" --version >/dev/null 2>&1 || fail "runtime image has apk"
fi

case "$image" in
  python)
    docker run --rm "$ref" -c 'import ssl, sqlite3, zoneinfo, json; zoneinfo.ZoneInfo("Europe/London"); print(ssl.OPENSSL_VERSION)' \
      || fail "python stdlib check"
    if [[ "$variant" == "dev" ]]; then
      docker run --rm --entrypoint /bin/sh "$ref" -c 'uv --version && pip --version' || fail "dev tools"
    fi
    ;;
  nginx)
    cid=$(docker run -d -p 18080:8080 "$ref")
    trap 'docker rm -f "$cid" >/dev/null' EXIT
    for _ in $(seq 1 20); do
      code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:18080/ || true)
      [[ "$code" == "200" ]] && break
      sleep 0.5
    done
    [[ "$code" == "200" ]] || { docker logs "$cid" >&2; fail "nginx returned '$code' on 8080"; }
    if docker logs "$cid" 2>&1 | grep -E '\[(alert|emerg|crit)\]'; then fail "nginx logged alerts"; fi
    ;;
  static)
    dir=$(mktemp -d)
    (cd "$(dirname "$0")" && CGO_ENABLED=0 GOOS=linux go build -o "$dir/hello" hello.go)
    printf 'FROM %s\nCOPY hello /hello\nENTRYPOINT ["/hello"]\n' "$ref" > "$dir/Dockerfile"
    docker build -q -t smoke-static "$dir" >/dev/null
    [[ "$(docker run --rm smoke-static)" == "ok" ]] || fail "static binary"
    ;;
  photoprism-base)
    for cmd in "ffmpeg -version" "exiftool -ver" "heif-dec --version" "magick -version" \
               "vips --version" "djxl --version" "rsvg-convert --version" "mariadb --version" \
               "mariadb-dump --version" "yt-dlp --version"; do
      # shellcheck disable=SC2086  # each entry is "tool args"
      tool $cmd >/dev/null || fail "$cmd"
    done
    # distroless-libvips is built with lcms2: colour profiles can be converted.
    out=$(tool vips -l) || fail "vips -l"
    grep -q 'icc_transform' <<<"$out" || fail "libvips has no icc_transform"
    out=$(tool vips --vips-config) || fail "vips --vips-config"
    grep -q 'ICC profile support with lcms2: true' <<<"$out" || fail "libvips is built without lcms2"
    [[ "$variant" == "runtime" ]] && shebang_audit
    out=$(tool darktable-cli --version) || fail "darktable-cli --version"
    grep -q '5\.6\.2' <<<"$out" || fail "darktable-cli is not 5.6.2: $out"
    out=$(tool rawtherapee-cli -v || true)  # upstream prints the version, then exits 255
    grep -q '5\.13' <<<"$out" || fail "rawtherapee-cli is not 5.13: $out"
    if [[ "$variant" == "runtime" ]]; then
      # /usr/bin/env is the launcher's minimal env: no options.
      out=$(tool /usr/bin/env -u FOO /usr/bin/perl -e 1 2>&1) && fail "runtime env accepted an option"
      grep -q 'env: options are not supported: -u' <<<"$out" || fail "runtime env is not the launcher: $out"
    else
      # dev keeps busybox's full env.
      tool /usr/bin/env -u FOO /bin/true || fail "dev env -u FOO /bin/true"
      tool /usr/bin/env -i /bin/true || fail "dev env -i /bin/true"
    fi
    if [[ "$variant" == "dev" ]]; then
      for cmd in "go version" "node --version" "npm --version" "make --version" "bash --version" \
                 "rsync --version" "wget --version"; do
        # shellcheck disable=SC2086
        tool $cmd >/dev/null || fail "$cmd"
      done
      # PhotoPrism's `make install` needs GNU tar and coreutils, not busybox's applets.
      out=$(tool tar --version) || fail "tar --version"
      grep -q 'GNU tar' <<<"$out" || fail "tar is not GNU tar: $out"
      out=$(tool ls --version) || fail "ls --version"
      grep -q 'GNU coreutils' <<<"$out" || fail "ls is not GNU coreutils: $out"
      # The frontend build needs Node >= 24.15.
      out=$(tool node -p 'const [a, b] = process.versions.node.split(".").map(Number); a > 24 || (a == 24 && b >= 15)') \
        || fail "node version check"
      [[ "$out" == "true" ]] || fail "node is older than 24.15: $(tool node --version)"
    fi
    ;;
  stash-base)
    # Parity with today's Stash image: what live transcoding and generation use.
    out=$(tool ffmpeg -hide_banner -encoders) || fail "ffmpeg -encoders"
    for enc in libx264 libx265 libvpx libvpx-vp9 libopus aac libwebp; do
      grep -qE "^ [A-Z.]{6} $enc " <<<"$out" || fail "ffmpeg has no $enc encoder"
    done
    out=$(tool ffmpeg -hide_banner -decoders) || fail "ffmpeg -decoders"
    for dec in hevc h264 vp9 av1 mpeg4 wmv2; do
      grep -qE "^ [A-Z.]{6} $dec " <<<"$out" || fail "ffmpeg has no $dec decoder"
    done
    tool ffprobe -version >/dev/null || fail "ffprobe -version"
    out=$(tool vips -l) || fail "vips -l"
    grep -q 'icc_transform' <<<"$out" || fail "libvips has no icc_transform"
    tool vipsthumbnail --version >/dev/null || fail "vipsthumbnail --version"
    # Libraries the enabled plugins and the Python scrapers import, under both names.
    imports='import requests, requests_toolbelt, lxml.html, bs4, cloudscraper, mechanicalsoup
import stashapi.stashapp, stashapi.stashbox, stashapi.log
import apscheduler.schedulers.background, tzlocal, dateparser, regex, dateutil, pytz
assert dateparser.parse("2024-03-05").year == 2024
print("imports ok")'
    for py in python python3; do  # TZ as the chart sets it (tzlocal warns without one)
      out=$(docker run --rm -e TZ=Etc/UTC --entrypoint "$py" "$ref" -c "$imports" 2>&1) \
        || fail "$py imports: $out"
      [[ "$out" == "imports ok" ]] || fail "$py imports printed: $out"
    done
    tool python -m pip --version >/dev/null || fail "python -m pip --version"
    # The EmbeddedMetadata scraper: PyExifTool runs exiftool (`#!/usr/bin/env perl`).
    tool exiftool -ver >/dev/null || fail "exiftool -ver as uid $user"
    # PythonDepManager and py_common pip-install packages at runtime as uid 1000 (no compiler);
    # EmbeddedMetadata's pyexiv2 is a manylinux wheel. This only proves runtime pip can fetch
    # and load a glibc wheel, so the versions are pinned (a new upstream release must not fail
    # the base build). Needs PyPI: skipped when offline.
    if curl -s -o /dev/null --max-time 10 https://pypi.org/simple/pip/; then
      docker run --rm -e HOME=/tmp --entrypoint python3 "$ref" -m pip download --no-input --quiet \
        --disable-pip-version-check pyexiv2==2.16.0 --no-deps --only-binary=:all: -d /tmp/x \
        || fail "pip found no pyexiv2 wheel for this platform"
      # ... and the scraper's whole path works: pyexiv2 loads, PyExifTool drives exiftool.
      out=$(docker run --rm -e HOME=/tmp -e TZ=Etc/UTC --entrypoint python3 "$ref" -c '
import subprocess, sys
subprocess.run([sys.executable, "-m", "pip", "install", "--quiet", "--no-input", "--no-deps",
                "--disable-pip-version-check", "--only-binary=:all:", "--target", "/tmp/d",
                "pyexiv2==2.16.0", "pyexiftool==0.5.6"], check=True)
sys.path.insert(0, "/tmp/d")
import pyexiv2, exiftool
with exiftool.ExifToolHelper() as et:
    print("embedded ok", bool(et.version))' 2>&1) || fail "EmbeddedMetadata libraries: $out"
      [[ "$out" == "embedded ok True" ]] || fail "EmbeddedMetadata libraries printed: $out"
    else
      echo "smoke note ($image/$variant): PyPI unreachable, skipped the runtime pip checks"
    fi
    # Plugins start with `#!/usr/bin/env python3` (the runtime env is the launcher).
    dir=$(mktemp -d)
    printf '#!/usr/bin/env python3\nimport sys; print("env ok", sys.version_info[:2])\n' > "$dir/hello.py"
    chmod 0755 "$dir" "$dir/hello.py"
    out=$(docker run --rm -v "$dir:/smoke:ro" --entrypoint /smoke/hello.py "$ref") || fail "env python3 script"
    [[ "$out" == "env ok (3, 12)" ]] || fail "env python3 script printed '$out'"
    rm -rf "$dir"
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      out=$(tool /usr/bin/env -u FOO /usr/bin/python3 -c 1 2>&1) && fail "runtime env accepted an option"
      grep -q 'env: options are not supported: -u' <<<"$out" || fail "runtime env is not the launcher: $out"
    else
      # Stash builds from source: Go >= 1.24.3 (go.mod), Node >= 24.
      out=$(tool go env GOVERSION) || fail "go env GOVERSION"
      printf '%s\n' go1.24.3 "$out" | sort -V -C || fail "go is older than 1.24.3: $out"
      out=$(tool node -p 'Number(process.versions.node.split(".")[0]) >= 24') || fail "node version check"
      [[ "$out" == "true" ]] || fail "node is older than 24: $(tool node --version)"
      for cmd in "make --version" "gcc --version" "npm --version" "git --version"; do
        # shellcheck disable=SC2086
        tool $cmd >/dev/null || fail "$cmd"
      done
    fi
    ;;
  flaresolverr-base)
    # FlareSolverr's Python (3.11, as the stock image) with the stdlib modules it and selenium use.
    out=$(tool /usr/bin/python3 -c '
import sys, ssl, json, subprocess, zoneinfo
assert sys.version_info[:2] == (3, 11), sys.version
print("python ok", ssl.OPENSSL_VERSION)' 2>&1) || fail "python3 check: $out"
    [[ "$out" == "python ok OpenSSL "* ]] || fail "python3 check printed: $out"
    # Chromium as the pod runs it: uid 1000, read-only root, tmpfs /tmp, no capabilities, default
    # /dev/shm, HOME writable (the pod's /config is an emptyDir; Chromium's crash handler needs a HOME).
    # The shell launcher is bypassed (no shell): the chrome binary itself. A page is opened over the
    # DevTools port and must run its script (Chromium 149's --dump-dom never exits).
    out=$(docker run --rm --read-only --tmpfs /tmp --user 1000:1000 --cap-drop ALL -e HOME=/tmp \
      --entrypoint /usr/bin/python3 "$ref" -c '
import json, subprocess, time, urllib.parse, urllib.request
p = subprocess.Popen(["/usr/lib/chromium/chrome", "--headless", "--no-sandbox", "--disable-gpu",
                      "--user-data-dir=/tmp/profile", "--remote-debugging-port=9222", "about:blank"],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
title = None
try:
    for _ in range(60):
        try:
            urllib.request.urlopen("http://127.0.0.1:9222/json/version", timeout=2)
            break
        except OSError:
            time.sleep(0.5)
    url = "data:text/html,<title>t</title><script>document.title=\"rendered-\"+(6*7)</script>"
    urllib.request.urlopen(urllib.request.Request(
        "http://127.0.0.1:9222/json/new?" + urllib.parse.quote(url, safe=":,"), method="PUT"), timeout=5)
    for _ in range(40):
        tabs = json.load(urllib.request.urlopen("http://127.0.0.1:9222/json", timeout=2))
        title = next((t["title"] for t in tabs if t["title"].startswith("rendered-")), None)
        if title:
            break
        time.sleep(0.25)
finally:
    p.terminate()
    p.wait(timeout=10)
print("title", title)' 2>&1) || fail "chrome render check: $out"
    [[ "$out" == *"title rendered-42"* ]] || fail "chrome render check printed: $out"
    cv=$(tool /usr/lib/chromium/chrome --version 2>&1) || fail "chrome --version: $cv"
    dv=$(tool /usr/lib/chromium/chromedriver --version 2>&1) || fail "chromedriver --version: $dv"
    [[ $(grep -oE '[0-9]+\.' <<<"$cv" | head -1) == $(grep -oE '[0-9]+\.' <<<"$dv" | head -1) ]] \
      || fail "chrome ($cv) and chromedriver ($dv) majors differ"
    out=$(tool dumb-init --version 2>&1) || fail "dumb-init --version: $out"
    out=$(tool /usr/bin/python3 -c 'import os; s = os.stat("/config"); print(s.st_uid, s.st_gid, os.path.expanduser("~"))') \
      || fail "stat /config"
    [[ "$out" == "1000 1000 /config" ]] || fail "/config: $out"
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      out=$(tool python3 -m pip --version 2>&1) || fail "pip: $out"
      out=$(tool uv --version 2>&1) || fail "uv: $out"
    fi
    ;;
  jdownloader-base)
    # OpenJDK 21 on PATH, headless, as uid 1000 with a read-only root.
    out=$(docker run --rm --read-only --tmpfs /tmp --user 1000:1000 --cap-drop ALL --entrypoint java "$ref" \
      -Djava.awt.headless=true -XshowSettings:properties -version 2>&1) || fail "java -version: $out"
    grep -q 'openjdk version "21\.' <<<"$out" || fail "java printed: $(grep -m1 version <<<"$out")"
    grep -q 'java.awt.headless = true' <<<"$out" || fail "java is not headless"
    out=$(tool tini --version 2>&1) || fail "tini --version: $out"
    grep -q '^tini version' <<<"$out" || fail "tini printed: $out"
    for t in ffmpeg ffprobe; do
      out=$(tool $t -version 2>&1) || fail "$t -version: $out"
      grep -q "^$t version" <<<"$out" || fail "$t printed: $(head -1 <<<"$out")"
    done
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      out=$(tool curl --version 2>&1) || fail "curl: $out"
    fi
    ;;
  roon-base)
    # What Roon's self-contained .NET build loads, looked for from outside (no shell or Python in the
    # image): servarr-base's set plus libasound (RAATServer), libfreetype (Roon's harfbuzz) and the
    # full legacy provider with RC2 (broker-cert.pfx, ARC's HTTPS server) where OPENSSL_MODULES points.
    root=$(mktemp -d)
    cid=$(docker create --entrypoint /none "$ref")
    docker export "$cid" | tar -x -C "$root" --exclude='dev' --exclude='dev/*'
    docker rm "$cid" >/dev/null
    for f in usr/lib/libicuuc.so.79 usr/lib/libicui18n.so.79 usr/lib/libicudata.so.79 usr/lib/libssl.so.3 \
             usr/lib/libcrypto.so.3 usr/lib/libz.so.1 usr/lib/libstdc++.so.6 usr/lib/libgcc_s.so.1 \
             usr/lib/libasound.so.2 usr/lib/libfreetype.so.6 usr/lib/ossl-modules-legacy/legacy.so \
             usr/share/zoneinfo/Europe/London etc/ssl/certs/ca-certificates.crt; do
      [[ -e "$root/$f" ]] || fail "missing /$f"
    done
    grep -a -q 'RC2-CBC' "$root/usr/lib/ossl-modules-legacy/legacy.so" || fail "legacy.so has no RC2-CBC"
    [[ -e "$root/bin/sh" || -e "$root/usr/bin/sh" ]] && fail "/bin/sh present"
    rm -rf "$root"
    env=$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$ref")
    grep -qx 'OPENSSL_MODULES=/usr/lib/ossl-modules-legacy' <<<"$env" || fail "OPENSSL_MODULES not set: $env"
    cid=$(docker create --entrypoint /none "$ref")
    owner=$(docker export "$cid" | tar -tv --numeric-owner | awk '$NF == "var/roon/" {print $2}')
    docker rm "$cid" >/dev/null
    [[ "$owner" == "1000/1000" ]] || fail "/var/roon owner is '$owner'"
    ;;
  beets-base)
    # beets' Python: 3.12 as /usr/bin/python3 (the auto-import entry points' shebang), with the stdlib
    # modules beets and the entry points use.
    out=$(tool /usr/bin/python3 -c '
import sys, ssl, sqlite3, fcntl, zoneinfo, json, subprocess
assert sys.version_info[:2] == (3, 12), sys.version
zoneinfo.ZoneInfo("Europe/London")
print("python ok", ssl.OPENSSL_VERSION)' 2>&1) || fail "python3 check: $out"
    [[ "$out" == "python ok OpenSSL "* ]] || fail "python3 check printed: $out"
    out=$(tool tini --version 2>&1) || fail "tini --version: $out"
    grep -q '^tini version' <<<"$out" || fail "tini printed: $out"
    out=$(tool fpcalc -version 2>&1) || fail "fpcalc -version: $out"
    grep -q '^fpcalc version 1\.6\.2' <<<"$out" || fail "fpcalc printed: $out"
    for t in ffmpeg ffprobe; do
      out=$(tool $t -version 2>&1) || fail "$t -version: $out"
      grep -q "^$t version" <<<"$out" || fail "$t printed: $(head -1 <<<"$out")"
    done
    out=$(tool metaflac --version 2>&1) || fail "metaflac --version: $out"
    grep -q '^metaflac' <<<"$out" || fail "metaflac printed: $out"
    out=$(tool magick -version 2>&1) || fail "magick -version: $out"
    grep -q 'ImageMagick 7' <<<"$out" || fail "magick printed: $(head -1 <<<"$out")"
    # A round trip through ffmpeg and magick as uid 1000 in /tmp (what convert/fetchart do).
    out=$(tool /usr/bin/python3 -c '
import os, subprocess
os.chdir("/tmp")
subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono", "-t", "1", "s.flac"], check=True)
subprocess.run(["magick", "-size", "64x64", "xc:red", "a.png"], check=True)
subprocess.run(["magick", "a.png", "-resize", "32x32", "b.jpg"], check=True)
print(os.path.getsize("s.flac") > 0 and os.path.getsize("b.jpg") > 0)' 2>&1) || fail "media round trip: $out"
    [[ "$out" == "True" ]] || fail "media round trip printed: $out"
    out=$(tool /usr/bin/python3 -c 'import os; s = os.stat("/config"); print(s.st_uid, s.st_gid, os.path.expanduser("~"))') \
      || fail "stat /config"
    [[ "$out" == "1000 1000 /config" ]] || fail "/config: $out"
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      out=$(tool python3 -m pip --version 2>&1) || fail "pip: $out"
      out=$(tool uv --version 2>&1) || fail "uv: $out"
    fi
    ;;
  servarr-base)
    # Lidarr's fingerprinter (chromaprint's static release build).
    out=$(tool fpcalc -version 2>&1) || fail "fpcalc -version: $out"
    grep -q '^fpcalc version 1\.6\.2' <<<"$out" || fail "fpcalc printed: $out"
    # What the .NET apps load, looked for from outside (no shell or Python in the image).
    root=$(mktemp -d)
    cid=$(docker create --entrypoint /none "$ref")
    docker export "$cid" | tar -x -C "$root" --exclude='dev' --exclude='dev/*'
    docker rm "$cid" >/dev/null
    for f in usr/lib/libicuuc.so.79 usr/lib/libicui18n.so.79 usr/lib/libicudata.so.79 usr/lib/libssl.so.3 \
             usr/lib/libcrypto.so.3 usr/lib/libz.so.1 usr/lib/libsqlite3.so.0 usr/lib/libstdc++.so.6 \
             usr/lib/libgcc_s.so.1 usr/share/zoneinfo/Europe/London etc/ssl/certs/ca-certificates.crt; do
      [[ -e "$root/$f" ]] || fail "missing /$f"
    done
    rm -rf "$root"
    # Ownership from the tar listing (an unprivileged extract would chown to the runner).
    cid=$(docker create --entrypoint /none "$ref")
    owner=$(docker export "$cid" | tar -tv --numeric-owner | awk '$NF == "config/" {print $2}')
    docker rm "$cid" >/dev/null
    [[ "$owner" == "1000/1000" ]] || fail "/config owner is '$owner'"
    ;;
  debug)
    # The toolbox: every tool is there and runs (bash is the entrypoint).
    docker run --rm "$ref" -c '
      set -e
      for t in ls find grep sed awk ps less file tar gzip nsenter curl openssl jq yq sqlite3 dig nc ss ip \
               tcpdump strace lsof; do
        command -v "$t" >/dev/null || { echo "missing $t"; exit 1; }
      done
      curl --version >/dev/null; jq --version >/dev/null; yq --version >/dev/null
      dig -v >/dev/null 2>&1; tcpdump --version >/dev/null; strace -V >/dev/null; nsenter --version >/dev/null
      echo "{\"a\":1}" | jq -e ".a == 1" >/dev/null
      [ "$(sqlite3 :memory: "select 1")" = 1 ]
    ' || fail "debug tools"
    ;;
  ci-tools)
    # hey-furby's smoke test: curl as the entrypoint (as curlimages/curl), and busybox's chown
    # as root on a volume (`--entrypoint chown -u 0`).
    out=$(docker run --rm "$ref" --version) || fail "curl --version: $out"
    grep -q '^curl 8' <<<"$out" || fail "curl --version printed: $out"
    grep -q 'https' <<<"$out" || fail "curl has no https: $out"
    vol=ci-tools-smoke-$$
    docker volume create "$vol" >/dev/null
    docker run --rm -u 0 -v "$vol":/data --entrypoint chown "$ref" 1000:1000 /data \
      || { docker volume rm "$vol" >/dev/null; fail "chown"; }
    owner=$(docker run --rm -v "$vol":/data --entrypoint stat "$ref" -c %u:%g /data)
    docker volume rm "$vol" >/dev/null
    [[ "$owner" == "1000:1000" ]] || fail "chown left /data as $owner"
    for t in sh chown chmod stat; do
      tool which "$t" >/dev/null || fail "missing $t"
    done
    ;;
  valkey)
    # photoprism-k8s's CI service: started with no arguments, it answers on a published port.
    cid=$(docker run -d -p 16379:6379 "$ref")
    trap 'docker rm -f "$cid" >/dev/null' EXIT
    for _ in $(seq 1 20); do
      out=$(docker run --rm --network container:"$cid" --entrypoint valkey-cli "$ref" ping 2>&1 || true)
      [[ "$out" == "PONG" ]] && break
      sleep 0.5
    done
    [[ "$out" == "PONG" ]] || { docker logs "$cid" >&2; fail "valkey-cli ping: $out"; }
    # From outside the container (protected mode is off), and writes persist to /data.
    exec 3<>/dev/tcp/127.0.0.1/16379 || fail "no connection on the published port"
    printf 'SET k v\r\nSAVE\r\n' >&3
    read -r -t 5 r1 <&3; read -r -t 5 r2 <&3; exec 3<&-
    [[ "$r1" == +OK* && "$r2" == +OK* ]] || fail "SET/SAVE over the published port: $r1 $r2"
    ;;
  runner-base)
    # neilcar/actions-runner's Wolfi runner: the tools jobs expect, a C build, Python with pip and
    # venv, sudo and apk, the libraries the .NET runner loads, as uid 1001 in group docker (123).
    docker run --rm "$ref" -c '
      set -e
      for t in bash git curl jq yq gh gcc cc make pkg-config shellcheck envsubst zip unzip xz tar gzip \
               bzip2 file which ps ssh python3 pip3 sudo apk awk diff find sed grep; do
        command -v "$t" >/dev/null || { echo "missing $t"; exit 1; }
      done
      [ "$(id -u):$(id -g)" = 1001:1001 ] || { echo "id $(id)"; exit 1; }
      # The dind socket is checked by gid, not name. Wolfi baselayout already has ntp:x:123, which
      # apko keeps ahead of the docker entry it appends, so `id -n` names 123 ntp.
      id -G | tr " " "\n" | grep -qx 123 || { echo "not in gid 123: $(id)"; exit 1; }
      grep -Eq "^docker:[^:]*:123:(.*,)?runner(,|$)" /etc/group || { echo "docker group: $(grep ^docker: /etc/group)"; exit 1; }
      [ -w /home/runner ] || { echo "/home/runner not writable"; exit 1; }
      printf "int main(void){return 0;}\n" > /tmp/t.c && cc -o /tmp/t /tmp/t.c && /tmp/t
      python3 -c "import ssl, sqlite3, venv, zoneinfo"
      python3 -m venv /tmp/venv && /tmp/venv/bin/pip --version >/dev/null
      [ "$(X=ok envsubst <<<"\$X")" = ok ] || { echo "envsubst"; exit 1; }
      git --version >/dev/null; gh --version >/dev/null; shellcheck --version >/dev/null
      sudo --version >/dev/null; apk --version >/dev/null
      [ -s /etc/apk/repositories ] || { echo "no /etc/apk/repositories"; exit 1; }
      for f in /usr/lib/libicuuc.so.79 /usr/lib/libssl.so.3 /usr/lib/libgssapi_krb5.so.2 /usr/lib/libz.so.1 \
               /usr/lib/libstdc++.so.6 /etc/ssl/certs/ca-certificates.crt; do
        [ -e "$f" ] || { echo "missing $f"; exit 1; }
      done
    ' || fail "runner tools"
    ;;
  rust)
    # ollama-orchestrator's CI job and build stage: cargo fmt/clippy/test and a crate with C (cc).
    docker run --rm "$ref" -c '
      set -e
      cargo --version; rustc --version; cargo clippy --version; cargo fmt --version; git --version
      cd /tmp && cargo new -q hello && cd hello
      printf "fn main() {\n    println!(\"hello\");\n}\n" > src/main.rs
      cargo fmt --check
      cargo clippy -q -- -D warnings
      cargo build -q --release
      [ "$(./target/release/hello)" = hello ]
      printf "int seven(void) { return 7; }\n" > /tmp/seven.c && cc -c /tmp/seven.c -o /tmp/seven.o
    ' || fail "rust toolchain"
    ;;
  cc)
    # The C runtime a glibc Rust binary loads (no shell: ask ldconfig, which glibc ships).
    out=$(tool ldconfig -p) || fail "ldconfig -p"
    grep -q 'libc.so.6' <<<"$out" || fail "no libc.so.6"
    grep -q 'libgcc_s.so.1' <<<"$out" || fail "no libgcc_s.so.1"
    ;;
  nodejs)
    # homelab-mcp's discogs image: an ES module runs, with TLS, tzdata and the version the line promises.
    out=$(docker run --rm "$ref" --input-type=module -e '
import tls from "node:tls";
const tz = new Intl.DateTimeFormat("en", {timeZone: "Europe/London"}).resolvedOptions().timeZone;
console.log(process.version.split(".")[0], tz, tls.rootCertificates.length > 0, typeof fetch);') \
      || fail "node check"
    [[ "$out" == "v26 Europe/London true function" ]] || fail "node printed: $out"
    if [[ "$variant" == "prisma" ]]; then
      # Prisma's debian-openssl-3.0.x engines load OpenSSL 3's libssl and libcrypto. Node has no dlopen of a
      # plain library, but process.dlopen of a non-addon still has to load it first: "Module did not
      # self-register" (or a missing init symbol) means it loaded; "cannot open shared object" means it is absent.
      for lib in libssl.so.3 libcrypto.so.3; do
        out=$(docker run --rm --read-only --user 1000:1000 --cap-drop ALL "$ref" -e '
try { process.dlopen({exports: {}}, process.argv[1]); console.log("loaded"); }
catch (e) { console.log(/cannot open shared object/.test(e.message) ? "missing: " + e.message : "loaded"); }' "/usr/lib/$lib" 2>&1) \
          || fail "dlopen $lib: $out"
        [[ "$out" == "loaded" ]] || fail "$lib: $out"
      done
    fi
    has_file /bin/sh && fail "/bin/sh present in the $variant variant"
    ;;
  n8n-base)
    # Node 26 linked against Wolfi's libbrotli (>= 1.2.1: CVE-2026-111497), a Brotli round trip, tini
    # and gm (Edit Image) as uid 1000 with a read-only root, and the fonts gm draws with.
    run() { docker run --rm --read-only --tmpfs /tmp --user 1000:1000 --cap-drop ALL --entrypoint "$1" "$ref" "${@:2}"; }
    out=$(run /usr/bin/node -e '
const zlib = require("node:zlib");
const [maj, min, pat] = process.versions.brotli.split(".").map(Number);
const ok = maj > 1 || (maj === 1 && (min > 2 || (min === 2 && pat >= 1)));
const data = Buffer.from("n8n".repeat(1000));
const rt = zlib.brotliDecompressSync(zlib.brotliCompressSync(data)).equals(data);
console.log(process.version.split(".")[0], ok, rt, require("node:os").homedir());' 2>&1) || fail "node check: $out"
    [[ "$out" == "v26 true true /home/node" ]] || fail "node printed: $out"
    out=$(run tini --version 2>&1) || fail "tini --version: $out"
    grep -q '^tini version' <<<"$out" || fail "tini printed: $out"
    out=$(run gm convert -size 64x48 xc:red /tmp/x.png 2>&1) || fail "gm convert: $out"
    for f in /usr/share/fonts/ttf-dejavu/DejaVuSans.ttf /usr/share/fonts/font-liberation/LiberationSans-Regular.ttf; do
      has_file /usr/bin/node -e "require('fs').accessSync('$f')" || fail "font missing: $f"
    done
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      # dev: node-gyp builds a native addon against this Node's headers (what Dockerfile.n8n does).
      # Wolfi's Node uses the shared libuv, c-ares and ICU, so node.h needs uv.h from libuv-dev and
      # isolated-vm links -lcares -licui18n -licuuc from c-ares-dev and icu-dev.
      out=$(docker run --rm --user 1000:1000 --entrypoint /bin/bash "$ref" -euc '
cd /tmp && mkdir addon && cd addon
printf "%s" "{\"targets\":[{\"target_name\":\"t\",\"sources\":[\"t.c\"],\"libraries\":[\"-lcares\",\"-licui18n\",\"-licuuc\"]}]}" > binding.gyp
cat > t.c <<C
#include <node_api.h>
#include <uv.h>
static napi_value Init(napi_env env, napi_value exports) { napi_value v; napi_create_int32(env, uv_version() ? 42 : 0, &v); return v; }
NAPI_MODULE(NODE_GYP_MODULE_NAME, Init)
C
node-gyp rebuild --nodedir=/usr >/dev/null 2>&1 || node-gyp rebuild --nodedir=/usr
node -p "require(\"./build/Release/t.node\")"' 2>&1) || fail "node-gyp addon: $out"
      [[ "$(tail -1 <<<"$out")" == "42" ]] || fail "addon printed: $out"
    fi
    ;;
  music-videos-base)
    # The Job's path: stdlib Python as uid 1000 with a read-only root runs yt-dlp (which needs Node
    # for its JS runtime) and ffmpeg/ffprobe, which must encode H.264 and AAC.
    out=$(tool yt-dlp --version 2>&1) || fail "yt-dlp --version: $out"
    grep -qE '^[0-9]{4}\.[0-9]{2}\.[0-9]{2}' <<<"$out" || fail "yt-dlp printed: $out"
    out=$(tool node --version 2>&1) || fail "node --version: $out"
    grep -q '^v26\.' <<<"$out" || fail "node printed: $out"
    for t in ffmpeg ffprobe; do
      out=$(tool $t -version 2>&1) || fail "$t -version: $out"
      grep -q "^$t version" <<<"$out" || fail "$t printed: $(head -1 <<<"$out")"
    done
    out=$(tool ffmpeg -hide_banner -encoders 2>&1) || fail "ffmpeg -encoders"
    for enc in libx264 aac; do
      grep -qE "^ [A-Z.]{6} $enc " <<<"$out" || fail "ffmpeg has no $enc encoder"
    done
    # /tmp must allow exec: the vendored yt-dlp is a PyInstaller one-file binary that unpacks
    # itself into /tmp and runs from there. Docker's --tmpfs defaults to noexec; the Job's
    # emptyDir /tmp does not.
    out=$(docker run --rm --read-only --tmpfs /tmp:exec --user 1000:1000 --cap-drop ALL --entrypoint python3 "$ref" -c '
import pwd, os, subprocess
assert pwd.getpwuid(os.getuid()).pw_name == "mv"
r = subprocess.run(["yt-dlp", "--version"], capture_output=True, text=True, check=True)
assert r.stdout.strip()[:2] == "20", r.stdout
r = subprocess.run(["node", "--version"], capture_output=True, text=True, check=True)
assert r.stdout.startswith("v26."), r.stdout
subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "color=c=black:s=64x64:d=1", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=mono",
                "-t", "1", "-c:v", "libx264", "-c:a", "aac", "-movflags", "+faststart", "/tmp/t.mp4"], check=True)
r = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "stream=codec_name", "-of", "csv=p=0", "/tmp/t.mp4"], capture_output=True, text=True, check=True)
assert set(r.stdout.split()) == {"h264", "aac"}, r.stdout
print("mv ok")') || fail "python3 -> yt-dlp/node/ffmpeg: $out"
    [[ "$out" == "mv ok" ]] || fail "music-videos check printed: $out"
    if [[ "$variant" == "runtime" ]]; then
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    fi
    # No shebang audit, as for python-ssh (CPython stdlib's `#!/usr/bin/env python3` modules).
    ;;
  python-ssh)
    # The Job's path: `python3 main.py` runs ssh (OpenSSH prints its version on stderr).
    out=$(tool ssh -V 2>&1) || fail "ssh -V: $out"
    grep -q '^OpenSSH_' <<<"$out" || fail "ssh -V printed: $out"
    out=$(docker run --rm --entrypoint python3 "$ref" -c '
import pwd, os, subprocess
assert pwd.getpwuid(os.getuid()).pw_name == "janitor"
r = subprocess.run(["ssh", "-V"], capture_output=True, text=True, check=True)
assert r.stderr.startswith("OpenSSH_"), r.stderr
# ssh resolves the running uid and parses its (empty) config without a config file.
r = subprocess.run(["ssh", "-G", "example.invalid"], capture_output=True, text=True, check=True)
assert "user janitor" in r.stdout, r.stdout[:200]
print("ssh ok")') || fail "python3 -> ssh: $out"
    [[ "$out" == "ssh ok" ]] || fail "ssh check printed: $out"
    # No shebang audit, as for python and tesseract: without /usr/bin/env the CPython stdlib's
    # `#!/usr/bin/env python3` modules (base64.py, tarfile.py, ...) count as broken, and they
    # are only ever imported.
    ;;
  tesseract)
    out=$(tool tesseract --version 2>&1) || fail "tesseract --version"
    grep -q '^tesseract 5' <<<"$out" || fail "not tesseract 5: $out"
    out=$(tool tesseract --list-langs 2>&1) || fail "tesseract --list-langs"
    grep -qx 'eng' <<<"$out" || fail "no eng traineddata: $out"
    # The service's path: Python runs tesseract on a page (a blank PGM) and reads TSV.
    out=$(docker run --rm "$ref" -c '
import subprocess
open("/tmp/b.pgm", "wb").write(b"P5 64 32 255\n" + bytes([255]) * 64 * 32)
r = subprocess.run(["tesseract", "/tmp/b.pgm", "stdout", "--psm", "11", "tsv"], capture_output=True, text=True, check=True)
assert r.stdout.startswith("level"), r.stdout[:80]
print("ocr ok")') || fail "python -> tesseract tsv: $out"
    [[ "$out" == "ocr ok" ]] || fail "ocr check printed: $out"
    # The vendored fast model, as the OCR service runs it (no configs dir there).
    out=$(docker run --rm "$ref" -c '
import subprocess
open("/tmp/b.pgm", "wb").write(b"P5 64 32 255\n" + bytes([255]) * 64 * 32)
r = subprocess.run(["tesseract", "/tmp/b.pgm", "stdout", "--tessdata-dir", "/usr/share/tessdata-fast", "--psm", "11", "-c", "tessedit_create_tsv=1"], capture_output=True, text=True, check=True)
assert r.stdout.startswith("level"), r.stdout[:80]
print("fast ok")') || fail "fast model tsv: $out"
    [[ "$out" == "fast ok" ]] || fail "fast model check printed: $out"
    # The second engine: RapidOCR (vendored wheels on Wolfi's numpy/Pillow/PyYAML) reads a line it
    # is shown, with its bundled models, as the image's user on its read-only site-packages.
    out=$(docker run --rm --read-only --tmpfs /tmp "$ref" -c '
import numpy as np, cv2
from rapidocr_onnxruntime import RapidOCR
img = np.full((120, 600, 3), 255, np.uint8)
cv2.putText(img, "OnlyFans.com/test_name", (10, 70), cv2.FONT_HERSHEY_SIMPLEX, 1.2, (0, 0, 0), 2)
res, _ = RapidOCR(intra_op_num_threads=1)(img)
texts = [r[1] for r in res or []]
assert texts == ["OnlyFans.com/test_name"], texts
print("rapid ok")' 2>&1) || fail "rapidocr: $out"
    [[ "$(tail -1 <<<"$out")" == "rapid ok" ]] || fail "rapidocr check printed: $out"
    ;;
  sabnzbd-base)
    # SABnzbd's Python: 3.14 as python3, with the stdlib modules it needs.
    out=$(tool python3 -c '
import sys, ssl, sqlite3, ctypes, zoneinfo, lzma, bz2, zlib, json, uuid
assert sys.version_info[:2] == (3, 14), sys.version
zoneinfo.ZoneInfo("Europe/London")
for lib in ("libstdc++.so.6", "libgcc_s.so.1", "libgomp.so.1"):
    ctypes.CDLL(lib)  # what unrar and par2cmdline-turbo (built by sabnzbd-image) link
print("python ok", ssl.OPENSSL_VERSION)' 2>&1) || fail "python3 check: $out"
    [[ "$out" == "python ok OpenSSL "* ]] || fail "python3 check printed: $out"
    # 7-Zip as SABnzbd looks for it (`7zz` on PATH).
    out=$(tool 7zz i 2>&1) || fail "7zz i: $out"
    grep -q '^7-Zip' <<<"$out" || fail "7zz is not 7-Zip: $(head -1 <<<"$out")"
    # A round trip through 7zz, as uid 1000 in /tmp.
    out=$(tool python3 -c '
import os, subprocess
os.chdir("/tmp"); open("a.txt", "w").write("sabnzbd-base\n")
subprocess.run(["7zz", "a", "-bd", "-y", "t.7z", "a.txt"], check=True, capture_output=True)
os.remove("a.txt")
subprocess.run(["7zz", "x", "-bd", "-y", "t.7z"], check=True, capture_output=True)
print(open("a.txt").read().strip())' 2>&1) || fail "7zz round trip: $out"
    [[ "$out" == "sabnzbd-base" ]] || fail "7zz round trip printed: $out"
    # /config is the home and belongs to 1000.
    out=$(tool python3 -c 'import os; s = os.stat("/config"); print(s.st_uid, s.st_gid, os.path.expanduser("~"))') \
      || fail "stat /config"
    [[ "$out" == "1000 1000 /config" ]] || fail "/config: $out"
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
    else
      # sabnzbd-image builds unrar and par2cmdline-turbo (C++ with OpenMP) and installs
      # SABnzbd's requirements with uv.
      for cmd in "gcc --version" "g++ --version" "make --version" "uv --version" "xz --version" \
                 "bash --version" "python3 -m pip --version"; do
        # shellcheck disable=SC2086
        tool $cmd >/dev/null || fail "$cmd"
      done
      out=$(docker run -i --rm --entrypoint /bin/sh "$ref" \
        -c 'cd /tmp && cat > t.cpp && g++ -O2 -fopenmp -o t t.cpp && ./t' 2>&1 <<'CPP'
#include <omp.h>
#include <cstdio>
int main() { std::printf("omp %d\n", omp_get_max_threads() > 0); }
CPP
) || fail "g++ -fopenmp: $out"
      [[ "$out" == "omp 1" ]] || fail "g++ -fopenmp printed: $out"
    fi
    ;;
  postgres)
    # Like the lxdk8s pods: uid 70, read-only root, a data volume, emptyDirs for the socket dir and /tmp.
    # The runtime starts on a cluster made by the alpine image those pods run today (the migration);
    # the dev variant makes its own with initdb (which needs its /bin/sh).
    alpine=postgres:17.11-alpine@sha256:266d3c257594e195b309ae9d1805e54c788f1d7b375f56bf6c367aac6c917e7b
    vol=$(docker volume create)
    run=(docker run --user 70:70 --read-only --cap-drop ALL --tmpfs /tmp --tmpfs /var/run/postgresql:uid=70,gid=70
         -v "$vol":/var/lib/postgresql/data)
    init_ref=$ref
    [[ "$variant" == "runtime" ]] && init_ref=$alpine
    out=$("${run[@]}" --rm --entrypoint initdb "$init_ref" -D /var/lib/postgresql/data/pgdata -U smoke \
      --auth=trust --locale=en_US.UTF-8 2>&1) || { docker volume rm "$vol" >/dev/null; fail "initdb ($init_ref): $out"; }
    cid=$("${run[@]}" -d "$ref" -c shared_buffers=32MB)
    trap 'docker rm -f "$cid" >/dev/null; docker volume rm "$vol" >/dev/null' EXIT
    # The probe as the pods run it: pg_isready exec'd directly (no shell).
    for _ in $(seq 1 30); do
      docker exec "$cid" pg_isready -U smoke -d postgres -h 127.0.0.1 >/dev/null 2>&1 && break
      sleep 0.5
    done
    docker exec "$cid" pg_isready -U smoke -d postgres -h 127.0.0.1 >/dev/null || { docker logs "$cid" >&2; fail "pg_isready"; }
    # The clusters this replaces were initialized en_US.UTF-8: glibc must load that locale, and collate it.
    out=$(docker exec "$cid" psql -U smoke -d postgres -h 127.0.0.1 -Atc \
      "SELECT datcollate || ' ' || (SELECT string_agg(x, '' ORDER BY x) FROM unnest(ARRAY['b','A','a','B']) x)
       FROM pg_database WHERE datname = 'postgres'" 2>&1) || fail "psql: $out"
    [[ "$out" == "en_US.UTF-8 aAbB" || "$out" == "en_US.utf8 aAbB" ]] || fail "locale/collation: $out"
    out=$(docker exec "$cid" psql -U smoke -d postgres -h 127.0.0.1 -Atc 'SHOW server_version_num' 2>&1) || fail "psql: $out"
    [[ "$out" == 17* ]] || fail "server_version_num: $out"
    # What the switch runs after moving a cluster here: REINDEX, and a dump for the backup.
    out=$(docker exec "$cid" psql -U smoke -d postgres -h 127.0.0.1 -Atc 'REINDEX DATABASE postgres' 2>&1) || fail "REINDEX: $out"
    out=$(docker exec "$cid" pg_dump -U smoke -h 127.0.0.1 -d postgres --schema-only 2>&1) || fail "pg_dump: $out"
    # Contrib extensions the clusters use: Temporal's visibility database indexes with btree_gin.
    out=$(docker exec "$cid" psql -U smoke -d postgres -h 127.0.0.1 -Atc \
      'CREATE EXTENSION btree_gin; CREATE EXTENSION pg_trgm; DROP EXTENSION btree_gin; DROP EXTENSION pg_trgm' 2>&1) \
      || fail "contrib extensions: $out"
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      tool sh -c true || fail "no /bin/sh in the dev variant"
    fi
    ;;
  timescaledb)
    # Tracearr's database (lxdk8s fleet/tracearr): uid 70, read-only root, a data volume, emptyDirs for the socket
    # dir and /tmp, TimescaleDB preloaded. The dev variant makes its cluster with initdb (its /bin/sh); the
    # runtime has no shell, so the alpine postgres image makes one for it.
    alpine=postgres:17.11-alpine@sha256:266d3c257594e195b309ae9d1805e54c788f1d7b375f56bf6c367aac6c917e7b
    vol=$(docker volume create)
    run=(docker run --user 70:70 --read-only --cap-drop ALL --tmpfs /tmp --tmpfs /var/run/postgresql:uid=70,gid=70
         -v "$vol":/var/lib/postgresql/data)
    init_ref=$ref
    [[ "$variant" == "runtime" ]] && init_ref=$alpine
    out=$("${run[@]}" --rm --entrypoint initdb "$init_ref" -D /var/lib/postgresql/data/pgdata -U smoke \
      --auth=trust --locale=en_US.UTF-8 2>&1) || { docker volume rm "$vol" >/dev/null; fail "initdb ($init_ref): $out"; }
    cid=$("${run[@]}" -d "$ref" -c shared_buffers=32MB -c shared_preload_libraries=timescaledb -c max_locks_per_transaction=256)
    trap 'docker rm -f "$cid" >/dev/null; docker volume rm "$vol" >/dev/null' EXIT
    for _ in $(seq 1 30); do
      docker exec "$cid" pg_isready -U smoke -d postgres -h 127.0.0.1 >/dev/null 2>&1 && break
      sleep 0.5
    done
    docker exec "$cid" pg_isready -U smoke -d postgres -h 127.0.0.1 >/dev/null || { docker logs "$cid" >&2; fail "pg_isready"; }
    q() { docker exec "$cid" psql -U smoke -d postgres -h 127.0.0.1 -v ON_ERROR_STOP=1 -Atc "$1" 2>&1; }
    out=$(q 'SHOW server_version_num') || fail "psql: $out"
    [[ "$out" == 17* ]] || fail "server_version_num: $out"
    # What Tracearr uses: the extension (TSL part included: continuous aggregates, compression) and pg_trgm.
    out=$(q 'CREATE EXTENSION timescaledb') || fail "CREATE EXTENSION timescaledb: $out"
    out=$(q "SELECT extversion FROM pg_extension WHERE extname = 'timescaledb'") || fail "psql: $out"
    [[ "$out" == 2.* ]] || fail "timescaledb version: $out"
    out=$(q "CREATE TABLE plays (t timestamptz NOT NULL, u int); SELECT create_hypertable('plays', 't');
      INSERT INTO plays SELECT now() - i * interval '1 hour', i % 3 FROM generate_series(1, 100) i") || fail "hypertable: $out"
    out=$(q "CREATE MATERIALIZED VIEW daily WITH (timescaledb.continuous) AS
      SELECT time_bucket('1 day', t) d, count(*) n FROM plays GROUP BY d") || fail "continuous aggregate (TSL): $out"
    out=$(q "ALTER TABLE plays SET (timescaledb.compress); SELECT count(compress_chunk(c)) FROM show_chunks('plays') c") \
      || fail "compression (TSL): $out"
    out=$(q 'CREATE EXTENSION pg_trgm') || fail "pg_trgm: $out"
    if [[ "$variant" == "runtime" ]]; then
      shebang_audit
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      tool sh -c true || fail "no /bin/sh in the dev variant"
    fi
    ;;
  litellm-base)
    # LiteLLM's pod: Python 3.13 as uid 1000 with a read-only root, Node 26 for the Prisma CLI, and OpenSSL 3's
    # libssl for Prisma's debian-openssl-3.0.x engines (they load libssl.so.3 and libcrypto.so.3).
    out=$(docker run --rm --read-only --tmpfs /tmp --user 1000:1000 --cap-drop ALL --entrypoint python3.13 "$ref" -c '
import ctypes, pwd, os, ssl, subprocess
assert pwd.getpwuid(os.getuid()).pw_name == "litellm"
ctypes.CDLL("libssl.so.3"); ctypes.CDLL("libcrypto.so.3"); ctypes.CDLL("libstdc++.so.6")
assert ssl.create_default_context().cert_store_stats()["x509_ca"] > 0
r = subprocess.run(["node", "-e", "console.log(process.version)"], capture_output=True, text=True, check=True)
assert r.stdout.startswith("v26."), r.stdout
print("litellm ok")' 2>&1) || fail "python3.13 -> node/libssl: $out"
    [[ "$out" == "litellm ok" ]] || fail "litellm-base check printed: $out"
    if [[ "$variant" == "runtime" ]]; then
      has_file /bin/sh && fail "/bin/sh present in the runtime"
    else
      tool sh -c true || fail "no /bin/sh in the dev variant"
      out=$(tool npm --version 2>&1) || fail "npm --version: $out"
      out=$(tool uv --version 2>&1) || fail "uv --version: $out"
    fi
    # No shebang audit, as for python-ssh (CPython stdlib's `#!/usr/bin/env python3` modules).
    ;;
  erlang)
    # Magnetissimo's release (neilcar/pyapps-image): it carries the ERTS of the dev variant's erlang-29 and runs
    # on the runtime, so the runtime must hold every library that ERTS and its NIFs load. The dev variant checks
    # that list against the real ELF files; the runtime checks it has each of them.
    libs='libc.so.6 libm.so.6 libstdc++.so.6 libgcc_s.so.1 libcrypto.so.4 libz.so.1 libtinfo.so.6 libncursesw.so.6'
    if [[ "$variant" == "runtime" ]]; then
      out=$(tool ldconfig -p) || fail "ldconfig -p"
      for lib in libc.so.6 libm.so.6 libstdc++.so.6 libgcc_s.so.1 libcrypto.so.4 libz.so.1; do
        grep -q "$lib" <<<"$out" || fail "no $lib"
      done
      grep -qE 'libtinfo.so.6|libncursesw.so.6' <<<"$out" || fail "no terminfo library"
      shebang_audit
    else
      out=$(docker run --rm --read-only --tmpfs /tmp --user 65532:65532 --entrypoint erl "$ref" -noshell -eval '
        {ok, _} = application:ensure_all_started(crypto),
        H = binary:encode_hex(crypto:hash(sha256, <<"magnet">>)),
        io:format("~s ~s~n", [erlang:system_info(otp_release), H]), halt().' 2>&1) || fail "erl: $out"
      [[ "$out" == "29 "* ]] || fail "erl printed: $out"
      # Every library an ERTS binary or NIF links (readelf comes with gcc's binutils) is one the runtime ships.
      out=$(tool sh -c '
        find /usr/lib/erlang \( -name "*.so" -o -path "*/erts-*/bin/*" \) -type f | while read -r f; do
          head -c4 "$f" | grep -q ELF || continue
          case "$f" in */odbc*) continue ;; esac
          readelf -d "$f" | sed -n "s/.*(NEEDED).*\[\(.*\)\]/\1/p"
        done | sort -u') || fail "ldd scan"
      for need in $out; do
        case "$need" in
          ld-linux*|libpthread.so.0|libdl.so.2|librt.so.1|libutil.so.1|libresolv.so.2) ;;
          *) grep -qw -- "$need" <<<"$libs" || fail "ERTS needs $need, which the runtime does not ship" ;;
        esac
      done
      tool sh -c true || fail "no /bin/sh in the dev variant"
    fi
    ;;
esac
echo "smoke ok: $image/$variant"
