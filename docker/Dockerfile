# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# Multi-arch (linux/amd64, linux/arm64) Dockerfile for fira-node (NOD-01).
# Build from the repository root:
#   docker build -f docker/Dockerfile -t fira-node:latest .

FROM rust:1.86-slim-bookworm AS builder

RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential \
      pkg-config \
      cmake \
      ca-certificates \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src

# Copy Rust core crates, vendored bindings, and fira-node manifest/sources.
COPY core/Cargo.toml core/Cargo.lock ./core/
COPY core/vendor ./core/vendor
COPY core/crates ./core/crates
COPY core/bins/fira-node ./core/bins/fira-node

# Build release binary for the target container architecture and strip symbols.
RUN cargo build --release --manifest-path core/bins/fira-node/Cargo.toml \
    && strip /src/core/bins/fira-node/target/release/fira-node

# Minimal runtime image (multi-arch: amd64 / arm64) with host FFmpeg for HLS transcoding.
FROM debian:bookworm-slim AS runtime

RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      ffmpeg \
      tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 1000 fira \
    && useradd --uid 1000 --gid 1000 --home-dir /data --shell /usr/sbin/nologin --create-home fira \
    && mkdir -p /data /media \
    && chown -R fira:fira /data

COPY --from=builder /src/core/bins/fira-node/target/release/fira-node /usr/local/bin/fira-node

ENV FIRA_NODE_BIND=0.0.0.0:4533 \
    FIRA_NODE_DATA_DIR=/data \
    FIRA_NODE_MEDIA_DIRS=/media \
    FIRA_NODE_FFMPEG_PATH=ffmpeg \
    FIRA_NODE_HWACCEL=auto \
    FIRA_NODE_SCAN_INTERVAL_SECS=3600 \
    RUST_LOG=fira_node=info,fira_core=info,warn

VOLUME ["/data", "/media"]
EXPOSE 4533

USER fira:fira
WORKDIR /data

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["/usr/local/bin/fira-node", "--healthcheck"]

ENTRYPOINT ["/usr/local/bin/fira-node"]
