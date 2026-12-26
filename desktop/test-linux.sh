#!/bin/sh
# Builds the Windows and Linux app on Linux, in Docker, and runs the tests there against a pretend Eilik.
# Usage: desktop/test-linux.sh      (needs Docker; the first run takes several minutes)
set -e
cd "$(dirname "$0")/.."
docker build -q -t eilik-linux-test -f desktop/linux-test.Dockerfile desktop >/dev/null
docker run --rm -v "$PWD":/src:ro -v eilik-linux-target:/target -v eilik-linux-cargo:/usr/local/cargo/registry \
  -e CARGO_TARGET_DIR=/target eilik-linux-test sh -c '
    set -e
    # The build writes beside the source, so it works on a copy and your folder stays untouched.
    mkdir /work && cd /src && tar -c --exclude=target --exclude=build --exclude=.git --exclude="*.app" . | tar -x -C /work
    cd /work/desktop/src-tauri && cargo build --release 2>&1 | grep -E "^error|Finished" | head -20
    B=/target/release/eilik-playroom
    cd /work
    cargo test --release --manifest-path desktop/src-tauri/Cargo.toml 2>&1 | grep "test result"
    python3 -B test/fake_eilik.py $B | grep -E "FAIL|ALL PASS"
    xvfb-run -a dbus-run-session -- sh -c "python3 -B test/agents_test.py $B | grep -E \"FAIL|SKIP|ALL PASS|FAILED\"; $B --ticktest hidden 2>/dev/null; $B --ticktest minimized 2>/dev/null"
  '
