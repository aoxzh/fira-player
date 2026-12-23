# `fira-node` Docker Deployment Guide

`fira-node` is the **optional** headless server for **Fira Player** (MPL-2.0). Clients work fully without a server; deploying `fira-node` adds:

- **Remote Sync Hub (`NOD-04`)**: `/api/sync/v1/*` HLC operation relay for WAN multi-device progress sync (`fira-sync::HttpSyncChannel` compatible).
- **7×24 Background Scanner (`NOD-02`)**: periodic scanning of local/mounted media folders with catalog summary and query APIs.
- **Adaptive Hardware HLS Transcoder (`NOD-03`)**: on-demand FFmpeg HLS transcoding (`480p` / `720p` / `1080p` / `original` remux) supporting VAAPI, Intel QSV, NVIDIA NVENC, Apple VideoToolbox, and software fallback.

## Build Multi-Arch Image (`amd64` / `arm64`)

Run from the repository root:

```bash
# Local single-arch build
docker build -f docker/Dockerfile -t fira-node:latest .

# Multi-arch buildx build
docker buildx build \
  --platform linux/amd64,linux/arm64 \
  -f docker/Dockerfile \
  -t ghcr.io/firaplayer/fira-node:latest \
  .
```

## Quick Start with Docker Compose

```bash
export FIRA_NODE_TOKEN="$(openssl rand -hex 32)"
# Edit /path/to/your/media in docker/docker-compose.yml first
docker compose -f docker/docker-compose.yml up -d
```

Verify health:

```bash
curl http://127.0.0.1:4533/healthz
curl -H "Authorization: Bearer $FIRA_NODE_TOKEN" http://127.0.0.1:4533/api/v1/info
```

## NAS Platform Notes

- **Synology DSM (Container Manager)**: mount `/volume1/video` to `/media:ro` and `/volume1/docker/fira-node` to `/data`. Pass `/dev/dri:/dev/dri` for Intel QuickSync / VAAPI.
- **fnOS (飞牛 OS)**: import `docker/docker-compose.yml` in Docker Compose Manager; map your media pool to `/media:ro` and enable `/dev/dri` hardware passthrough if using an Intel/AMD iGPU.
- **Unraid**: map `/mnt/user/appdata/fira-node` to `/data` and `/mnt/user/media` to `/media:ro`; add Extra Parameters `--device=/dev/dri` (Intel/AMD) or `--runtime=nvidia` (NVIDIA).
- **TrueNAS SCALE**: deploy as a Custom App or Compose stack with host paths for `/data` and `/media` (read-only) and GPU allocation enabled.

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `FIRA_NODE_BIND` | `0.0.0.0:4533` | HTTP listen address |
| `FIRA_NODE_DATA_DIR` | `./data` (`/data` in Docker) | Persistent SQLite DB, sync logs (`sync/`), and HLS scratch (`transcode/`) |
| `FIRA_NODE_MEDIA_DIRS` | *(empty)* | Comma-separated media directories registered for scanning & HLS transcoding |
| `FIRA_NODE_TOKEN` | *(empty)* | Bearer token required for all endpoints except `/healthz` |
| `FIRA_NODE_FFMPEG_PATH` | `ffmpeg` | Path or executable name for host FFmpeg |
| `FIRA_NODE_HWACCEL` | `auto` | `auto` \| `vaapi` \| `qsv` \| `nvenc` \| `videotoolbox` \| `none` |
| `FIRA_NODE_SCAN_INTERVAL_SECS` | `3600` | Periodic scan interval in seconds (`0` disables scheduled scans) |
| `FIRA_NODE_TRANSCODE_IDLE_SECS` | `300` | Idle HLS session reaper timeout in seconds |

## HTTP API Overview

All routes except `GET /healthz` require `Authorization: Bearer <FIRA_NODE_TOKEN>` when `FIRA_NODE_TOKEN` is set.

- `GET /healthz` — liveness & uptime (auth exempt)
- `GET /api/v1/info` — node version, uptime, hwaccel capabilities, library & sync summary
- `GET /api/v1/library/summary` — full viewing & library statistics
- `GET /api/v1/items?kind=movie&q=...&limit=50&offset=0` — list or search library items
- `POST /api/v1/scan` — trigger an immediate library scan (`{"probe_headers": true}`)
- `POST /api/sync/v1/push` — push HLC sync ops (`HttpPushRequest` -> `HttpPushResponse`)
- `POST /api/sync/v1/pull` — pull incremental HLC sync ops (`HttpPullRequest` -> `HttpPullResponse`)
- `GET /api/sync/v1/devices` — list known synced device IDs
- `POST /api/v1/transcode/sessions` — start an HLS session (`{"item_id": 1, "quality": "720p"}` or `{"file_path": "/media/...", "quality": "1080p"}`)
- `GET /api/v1/transcode/{id}/master.m3u8` — HLS master playlist
- `GET /api/v1/transcode/{id}/{segment}` — HLS media playlist (`index.m3u8`) or segment (`seg_00000.ts`)
- `DELETE /api/v1/transcode/{id}` — terminate FFmpeg and delete session workspace
