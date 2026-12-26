# A Linux machine for building and testing the app. Used by test-linux.sh.
FROM rust:1-bookworm
RUN apt-get update && apt-get install -y --no-install-recommends libwebkit2gtk-4.1-dev libgtk-3-dev librsvg2-dev libssl-dev libxdo-dev \
    build-essential pkg-config xvfb xauth dbus-x11 python3 && rm -rf /var/lib/apt/lists/*
