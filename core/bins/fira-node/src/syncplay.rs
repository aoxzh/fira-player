// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Clean-room SyncPlay (Watch Together / 一起看) real-time room hub for `fira-node`.
//!
//! Provides:
//! - `POST /api/syncplay/v1/rooms` — allocate a 6-character uppercase room code (`ABCDEF`).
//! - `GET /api/syncplay/v1/rooms/{code}` — inspect room state and connected participants.
//! - `GET /api/syncplay/v1/ws/{code}` — Axum WebSocket room broadcast (`Join`, `Leave`, `Play`,
//!   `Pause`, `Seek`, `Buffering`, `ChangeMedia`, `Heartbeat`, `StateSync`) stamped with
//!   server UTC epoch milliseconds for client-side drift correction, automatic host handoff
//!   when the host disconnects, and an idle room reaper.

use axum::extract::ws::{Message, WebSocket};
use futures_util::{SinkExt, StreamExt};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::sync::{broadcast, watch, RwLock};
use tokio::task::JoinHandle;
use tracing::{debug, info};
use uuid::Uuid;

/// Number of characters in a SyncPlay room code.
pub const ROOM_CODE_LEN: usize = 6;

/// Default maximum idle duration for an empty room before the reaper removes it.
pub const DEFAULT_ROOM_IDLE_SECS: u64 = 1800;

/// Broadcast channel capacity per room.
const ROOM_CHANNEL_CAPACITY: usize = 128;

/// Unambiguous uppercase ASCII alphabet for 6-char room codes.
const ROOM_ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ";

/// Current UTC epoch timestamp in milliseconds.
pub fn now_epoch_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// Normalize and validate a 6-character alphanumeric room code.
pub fn normalize_room_code(raw: &str) -> Option<String> {
    let trimmed = raw.trim().to_ascii_uppercase();
    if trimmed.len() != ROOM_CODE_LEN || !trimmed.bytes().all(|b| b.is_ascii_alphanumeric()) {
        return None;
    }
    Some(trimmed)
}

fn generate_room_code() -> String {
    let bytes = *Uuid::new_v4().as_bytes();
    let mut code = String::with_capacity(ROOM_CODE_LEN);
    for b in &bytes[..ROOM_CODE_LEN] {
        let idx = usize::from(*b) % ROOM_ALPHABET.len();
        code.push(char::from(ROOM_ALPHABET[idx]));
    }
    code
}

/// Request body for `POST /api/syncplay/v1/rooms`.
#[derive(Debug, Default, Deserialize)]
pub struct CreateRoomRequest {
    /// Optional media item identifier being watched.
    #[serde(default, alias = "mediaId")]
    pub media_id: String,
    /// Optional human-readable media title.
    #[serde(default)]
    pub title: String,
    /// Optional initial playback position in milliseconds.
    #[serde(default, alias = "positionMs")]
    pub position_ms: u64,
}

/// Response body for `POST /api/syncplay/v1/rooms`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct CreateRoomResponse {
    /// 6-character uppercase room code (e.g. `ABCDEF`).
    pub room_code: String,
    /// Current media identifier.
    pub media_id: String,
    /// Current media title.
    pub title: String,
    /// Relative WebSocket path for joining the room.
    pub ws_path: String,
    /// Room creation time in UTC epoch milliseconds.
    pub created_at_ms: u64,
}

/// Public view of a participant connected to a SyncPlay room.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ParticipantInfo {
    /// Unique participant identifier.
    pub client_id: String,
    /// Display name shown in the room roster.
    pub name: String,
    /// Whether this participant is currently the room host.
    pub is_host: bool,
    /// Whether this participant is currently buffering.
    pub buffering: bool,
}

/// Response body for `GET /api/syncplay/v1/rooms/{code}`.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RoomInfoResponse {
    /// 6-character uppercase room code.
    pub room_code: String,
    /// Current media identifier.
    pub media_id: String,
    /// Current media title.
    pub title: String,
    /// Current host client identifier (`None` if room is empty).
    pub host_client_id: Option<String>,
    /// Number of currently connected participants.
    pub participant_count: usize,
    /// Connected participants ordered by join sequence.
    pub participants: Vec<ParticipantInfo>,
    /// Whether playback is currently active.
    pub playing: bool,
    /// Drift-corrected playback position at `server_time_ms`.
    pub position_ms: u64,
    /// Active playback speed multiplier (e.g. `1.0`).
    pub playback_rate: f64,
    /// Server UTC epoch timestamp in milliseconds.
    pub server_time_ms: u64,
    /// Room creation time in UTC epoch milliseconds.
    pub created_at_ms: u64,
}

/// Incoming WebSocket command sent by a SyncPlay client.
#[derive(Debug, Clone, Deserialize)]
#[serde(tag = "type")]
pub enum SyncPlayClientMessage {
    /// Client announces or updates its display name and requests fresh state.
    #[serde(alias = "join")]
    Join {
        /// Optional updated display name.
        #[serde(default)]
        name: Option<String>,
    },
    /// Client explicitly leaves the room.
    #[serde(alias = "leave")]
    Leave,
    /// Start or resume synchronized playback at `position_ms`.
    #[serde(alias = "play")]
    Play {
        /// Playback position in milliseconds.
        #[serde(alias = "positionMs")]
        position_ms: u64,
        /// Optional playback speed multiplier (defaults to current room rate or `1.0`).
        #[serde(default, alias = "playbackRate")]
        playback_rate: Option<f64>,
    },
    /// Pause synchronized playback at `position_ms`.
    #[serde(alias = "pause")]
    Pause {
        /// Playback position in milliseconds.
        #[serde(alias = "positionMs")]
        position_ms: u64,
    },
    /// Seek synchronized playback to `position_ms`.
    #[serde(alias = "seek")]
    Seek {
        /// Target playback position in milliseconds.
        #[serde(alias = "positionMs")]
        position_ms: u64,
    },
    /// Report client buffering status.
    #[serde(alias = "buffering")]
    Buffering {
        /// Whether the client is currently buffering.
        buffering: bool,
        /// Current client playback position in milliseconds.
        #[serde(default, alias = "positionMs")]
        position_ms: Option<u64>,
    },
    /// Switch the active media item for the room.
    #[serde(alias = "change_media", alias = "changeMedia")]
    ChangeMedia {
        /// New media identifier.
        #[serde(alias = "mediaId")]
        media_id: String,
        /// New media title.
        #[serde(default)]
        title: String,
        /// Initial position in milliseconds (defaults to `0`).
        #[serde(default, alias = "positionMs")]
        position_ms: u64,
    },
    /// Periodic client heartbeat for latency/drift estimation.
    #[serde(alias = "heartbeat")]
    Heartbeat {
        /// Client's current playback position in milliseconds.
        #[serde(default, alias = "positionMs")]
        position_ms: u64,
        /// Whether the client is currently playing.
        #[serde(default)]
        playing: bool,
        /// Optional client UTC epoch ms echoed back for RTT calculation.
        #[serde(default, alias = "clientTimeMs")]
        client_time_ms: Option<u64>,
    },
    /// Request an authoritative `StateSync` snapshot.
    #[serde(alias = "state_sync", alias = "stateSync")]
    StateSync,
}

/// Outgoing WebSocket event broadcast by `fira-node` to SyncPlay room members.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type")]
pub enum SyncPlayServerMessage {
    /// A participant joined the room.
    Join {
        /// Identifier of the joined participant.
        client_id: String,
        /// Display name of the joined participant.
        name: String,
        /// Whether the joined participant is the room host.
        is_host: bool,
        /// Updated participant count.
        participant_count: usize,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// A participant left the room (possibly triggering automatic host handoff).
    Leave {
        /// Identifier of the departing participant.
        client_id: String,
        /// Display name of the departing participant.
        name: String,
        /// New host client identifier if a handoff occurred.
        new_host_client_id: Option<String>,
        /// Updated participant count.
        participant_count: usize,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Synchronized play event.
    Play {
        /// Initiating client identifier.
        client_id: String,
        /// Playback position in milliseconds at `server_time_ms`.
        position_ms: u64,
        /// Active playback rate.
        playback_rate: f64,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Synchronized pause event.
    Pause {
        /// Initiating client identifier.
        client_id: String,
        /// Paused position in milliseconds.
        position_ms: u64,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Synchronized seek event.
    Seek {
        /// Initiating client identifier.
        client_id: String,
        /// Target position in milliseconds.
        position_ms: u64,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Participant buffering status update.
    Buffering {
        /// Reporting client identifier.
        client_id: String,
        /// Whether the participant is buffering.
        buffering: bool,
        /// Position reported by the participant.
        position_ms: u64,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Room media changed.
    ChangeMedia {
        /// Initiating client identifier.
        client_id: String,
        /// New media identifier.
        media_id: String,
        /// New media title.
        title: String,
        /// Reset playback position in milliseconds.
        position_ms: u64,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Heartbeat acknowledgement with authoritative server clock for drift correction.
    Heartbeat {
        /// Reporting client identifier.
        client_id: String,
        /// Authoritative room playback position at `server_time_ms`.
        position_ms: u64,
        /// Whether the room is currently playing.
        playing: bool,
        /// Echoed client UTC epoch ms if supplied.
        client_time_ms: Option<u64>,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Full authoritative room state snapshot with drift-corrected position.
    StateSync {
        /// 6-character uppercase room code.
        room_code: String,
        /// Active media identifier.
        media_id: String,
        /// Active media title.
        title: String,
        /// Current room host identifier.
        host_client_id: Option<String>,
        /// Whether playback is currently running.
        playing: bool,
        /// Drift-corrected playback position at `server_time_ms`.
        position_ms: u64,
        /// Active playback rate.
        playback_rate: f64,
        /// Ordered room participants.
        participants: Vec<ParticipantInfo>,
        /// Number of active participants.
        participant_count: usize,
        /// Server UTC epoch milliseconds.
        server_time_ms: u64,
    },
    /// Non-fatal protocol error sent only to the offending client.
    Error {
        /// Short machine-readable error code.
        code: String,
        /// Human-readable description.
        message: String,
    },
}

#[derive(Debug, Clone)]
struct ParticipantState {
    client_id: String,
    name: String,
    joined_seq: u64,
    buffering: bool,
}

#[derive(Debug)]
struct RoomState {
    room_code: String,
    media_id: String,
    title: String,
    host_client_id: Option<String>,
    playing: bool,
    base_position_ms: u64,
    playback_rate: f64,
    state_updated_at_ms: u64,
    created_at_ms: u64,
    last_activity: Instant,
    participants: HashMap<String, ParticipantState>,
    tx: broadcast::Sender<String>,
}

impl RoomState {
    fn new(room_code: String, req: CreateRoomRequest, now_ms: u64) -> Self {
        let (tx, _) = broadcast::channel(ROOM_CHANNEL_CAPACITY);
        Self {
            room_code,
            media_id: req.media_id,
            title: req.title,
            host_client_id: None,
            playing: false,
            base_position_ms: req.position_ms,
            playback_rate: 1.0,
            state_updated_at_ms: now_ms,
            created_at_ms: now_ms,
            last_activity: Instant::now(),
            participants: HashMap::new(),
            tx,
        }
    }

    fn effective_position_ms(&self, now_ms: u64) -> u64 {
        if !self.playing {
            return self.base_position_ms;
        }
        let elapsed_ms = now_ms.saturating_sub(self.state_updated_at_ms);
        let rate = if self.playback_rate.is_finite() && self.playback_rate > 0.0 {
            self.playback_rate
        } else {
            1.0
        };
        let advance = ((elapsed_ms as f64) * rate).round().max(0.0) as u64;
        self.base_position_ms.saturating_add(advance)
    }

    fn ordered_participants(&self) -> Vec<ParticipantInfo> {
        let mut list: Vec<&ParticipantState> = self.participants.values().collect();
        list.sort_by_key(|p| p.joined_seq);
        list.into_iter()
            .map(|p| ParticipantInfo {
                client_id: p.client_id.clone(),
                name: p.name.clone(),
                is_host: self.host_client_id.as_deref() == Some(p.client_id.as_str()),
                buffering: p.buffering,
            })
            .collect()
    }

    fn snapshot_info(&self, now_ms: u64) -> RoomInfoResponse {
        let participants = self.ordered_participants();
        RoomInfoResponse {
            room_code: self.room_code.clone(),
            media_id: self.media_id.clone(),
            title: self.title.clone(),
            host_client_id: self.host_client_id.clone(),
            participant_count: participants.len(),
            participants,
            playing: self.playing,
            position_ms: self.effective_position_ms(now_ms),
            playback_rate: self.playback_rate,
            server_time_ms: now_ms,
            created_at_ms: self.created_at_ms,
        }
    }

    fn state_sync_message(&self, now_ms: u64) -> SyncPlayServerMessage {
        let participants = self.ordered_participants();
        SyncPlayServerMessage::StateSync {
            room_code: self.room_code.clone(),
            media_id: self.media_id.clone(),
            title: self.title.clone(),
            host_client_id: self.host_client_id.clone(),
            playing: self.playing,
            position_ms: self.effective_position_ms(now_ms),
            playback_rate: self.playback_rate,
            participant_count: participants.len(),
            participants,
            server_time_ms: now_ms,
        }
    }

    fn broadcast_msg(&self, msg: &SyncPlayServerMessage) {
        if let Ok(text) = serde_json::to_string(msg) {
            let _ = self.tx.send(text);
        }
    }
}

/// In-memory manager for active SyncPlay rooms and WebSocket broadcast channels.
pub struct SyncPlayHub {
    rooms: RwLock<HashMap<String, RoomState>>,
    join_seq: AtomicU64,
}

impl Default for SyncPlayHub {
    fn default() -> Self {
        Self::new()
    }
}

impl SyncPlayHub {
    /// Construct a fresh SyncPlay hub.
    pub fn new() -> Self {
        Self {
            rooms: RwLock::new(HashMap::new()),
            join_seq: AtomicU64::new(1),
        }
    }

    /// Create a new SyncPlay room with a unique 6-character uppercase code.
    pub async fn create_room(&self, req: CreateRoomRequest) -> CreateRoomResponse {
        let now_ms = now_epoch_ms();
        let mut rooms = self.rooms.write().await;

        let mut code = generate_room_code();
        while rooms.contains_key(&code) {
            code = generate_room_code();
        }

        let resp = CreateRoomResponse {
            room_code: code.clone(),
            media_id: req.media_id.clone(),
            title: req.title.clone(),
            ws_path: format!("/api/syncplay/v1/ws/{code}"),
            created_at_ms: now_ms,
        };
        rooms.insert(code.clone(), RoomState::new(code, req, now_ms));
        info!(room_code = %resp.room_code, "created SyncPlay room");
        resp
    }

    /// Fetch metadata and participant roster for an existing room.
    pub async fn get_room(&self, code: &str) -> Option<RoomInfoResponse> {
        let normalized = normalize_room_code(code)?;
        let rooms = self.rooms.read().await;
        let room = rooms.get(&normalized)?;
        Some(room.snapshot_info(now_epoch_ms()))
    }

    /// Check whether a room exists.
    pub async fn room_exists(&self, code: &str) -> bool {
        let Some(normalized) = normalize_room_code(code) else {
            return false;
        };
        let rooms = self.rooms.read().await;
        rooms.contains_key(&normalized)
    }

    /// Number of active rooms currently tracked in memory.
    pub async fn active_room_count(&self) -> usize {
        self.rooms.read().await.len()
    }

    /// Join a room, returning a broadcast receiver and initial `StateSync` payload.
    async fn join_room(
        &self,
        code: &str,
        client_id: String,
        name: String,
    ) -> Option<(broadcast::Receiver<String>, SyncPlayServerMessage)> {
        let mut rooms = self.rooms.write().await;
        let room = rooms.get_mut(code)?;
        let now_ms = now_epoch_ms();
        let seq = self.join_seq.fetch_add(1, Ordering::Relaxed);

        let rx = room.tx.subscribe();
        room.participants.insert(
            client_id.clone(),
            ParticipantState {
                client_id: client_id.clone(),
                name: name.clone(),
                joined_seq: seq,
                buffering: false,
            },
        );
        if room.host_client_id.is_none() {
            room.host_client_id = Some(client_id.clone());
        }
        let is_host = room.host_client_id.as_deref() == Some(client_id.as_str());
        room.last_activity = Instant::now();

        let join_event = SyncPlayServerMessage::Join {
            client_id,
            name,
            is_host,
            participant_count: room.participants.len(),
            server_time_ms: now_ms,
        };
        room.broadcast_msg(&join_event);

        let sync_snapshot = room.state_sync_message(now_ms);
        Some((rx, sync_snapshot))
    }

    /// Remove a participant from a room, promoting the earliest remaining member on host departure.
    async fn leave_room(&self, code: &str, client_id: &str) {
        let mut rooms = self.rooms.write().await;
        let Some(room) = rooms.get_mut(code) else {
            return;
        };
        let Some(removed) = room.participants.remove(client_id) else {
            return;
        };
        let now_ms = now_epoch_ms();
        room.last_activity = Instant::now();

        let was_host = room.host_client_id.as_deref() == Some(client_id);
        let new_host_client_id = if was_host {
            let next_host = room
                .participants
                .values()
                .min_by_key(|p| p.joined_seq)
                .map(|p| p.client_id.clone());
            room.host_client_id = next_host.clone();
            next_host
        } else {
            None
        };

        if room.participants.is_empty() {
            // Freeze drift progression while nobody is watching.
            room.base_position_ms = room.effective_position_ms(now_ms);
            room.playing = false;
            room.state_updated_at_ms = now_ms;
        }

        let leave_event = SyncPlayServerMessage::Leave {
            client_id: removed.client_id,
            name: removed.name,
            new_host_client_id: new_host_client_id.clone(),
            participant_count: room.participants.len(),
            server_time_ms: now_ms,
        };
        room.broadcast_msg(&leave_event);

        if new_host_client_id.is_some() {
            let snapshot = room.state_sync_message(now_ms);
            room.broadcast_msg(&snapshot);
        }
    }

    /// Process a single incoming client message and broadcast updates.
    ///
    /// Returns `Ok(Some(direct_msg))` when a unicast response should be sent back to the
    /// sender, `Ok(None)` when handled via room broadcast, or `Err(true)` when the client
    /// requested a clean `Leave`.
    async fn handle_client_message(
        &self,
        code: &str,
        client_id: &str,
        msg: SyncPlayClientMessage,
    ) -> Result<Option<SyncPlayServerMessage>, bool> {
        let mut rooms = self.rooms.write().await;
        let Some(room) = rooms.get_mut(code) else {
            return Err(true);
        };
        let now_ms = now_epoch_ms();
        room.last_activity = Instant::now();

        match msg {
            SyncPlayClientMessage::Join { name } => {
                if let Some(new_name) = name.map(|s| s.trim().to_string()).filter(|s| !s.is_empty())
                {
                    if let Some(p) = room.participants.get_mut(client_id) {
                        p.name = new_name;
                    }
                }
                let snapshot = room.state_sync_message(now_ms);
                Ok(Some(snapshot))
            }
            SyncPlayClientMessage::Leave => Err(true),
            SyncPlayClientMessage::Play {
                position_ms,
                playback_rate,
            } => {
                let rate = playback_rate
                    .filter(|r| r.is_finite() && *r > 0.0 && *r <= 4.0)
                    .unwrap_or(room.playback_rate);
                room.playing = true;
                room.base_position_ms = position_ms;
                room.playback_rate = rate;
                room.state_updated_at_ms = now_ms;

                let event = SyncPlayServerMessage::Play {
                    client_id: client_id.to_string(),
                    position_ms,
                    playback_rate: rate,
                    server_time_ms: now_ms,
                };
                room.broadcast_msg(&event);
                Ok(None)
            }
            SyncPlayClientMessage::Pause { position_ms } => {
                room.playing = false;
                room.base_position_ms = position_ms;
                room.state_updated_at_ms = now_ms;

                let event = SyncPlayServerMessage::Pause {
                    client_id: client_id.to_string(),
                    position_ms,
                    server_time_ms: now_ms,
                };
                room.broadcast_msg(&event);
                Ok(None)
            }
            SyncPlayClientMessage::Seek { position_ms } => {
                room.base_position_ms = position_ms;
                room.state_updated_at_ms = now_ms;

                let event = SyncPlayServerMessage::Seek {
                    client_id: client_id.to_string(),
                    position_ms,
                    server_time_ms: now_ms,
                };
                room.broadcast_msg(&event);
                Ok(None)
            }
            SyncPlayClientMessage::Buffering {
                buffering,
                position_ms,
            } => {
                if let Some(p) = room.participants.get_mut(client_id) {
                    p.buffering = buffering;
                }
                let pos = position_ms.unwrap_or_else(|| room.effective_position_ms(now_ms));
                let event = SyncPlayServerMessage::Buffering {
                    client_id: client_id.to_string(),
                    buffering,
                    position_ms: pos,
                    server_time_ms: now_ms,
                };
                room.broadcast_msg(&event);
                Ok(None)
            }
            SyncPlayClientMessage::ChangeMedia {
                media_id,
                title,
                position_ms,
            } => {
                room.media_id = media_id.clone();
                room.title = title.clone();
                room.base_position_ms = position_ms;
                room.playing = false;
                room.state_updated_at_ms = now_ms;

                let event = SyncPlayServerMessage::ChangeMedia {
                    client_id: client_id.to_string(),
                    media_id,
                    title,
                    position_ms,
                    server_time_ms: now_ms,
                };
                room.broadcast_msg(&event);
                Ok(None)
            }
            SyncPlayClientMessage::Heartbeat {
                position_ms: _,
                playing: _,
                client_time_ms,
            } => {
                let effective = room.effective_position_ms(now_ms);
                let reply = SyncPlayServerMessage::Heartbeat {
                    client_id: client_id.to_string(),
                    position_ms: effective,
                    playing: room.playing,
                    client_time_ms,
                    server_time_ms: now_ms,
                };
                Ok(Some(reply))
            }
            SyncPlayClientMessage::StateSync => {
                let snapshot = room.state_sync_message(now_ms);
                Ok(Some(snapshot))
            }
        }
    }

    /// Drive an upgraded WebSocket connection for a room participant until disconnect.
    pub async fn handle_socket(
        self: Arc<Self>,
        socket: WebSocket,
        room_code: String,
        client_id: String,
        name: String,
    ) {
        let Some((mut rx, initial_sync)) = self
            .join_room(&room_code, client_id.clone(), name.clone())
            .await
        else {
            return;
        };

        let (mut ws_tx, mut ws_rx) = socket.split();

        if let Ok(initial_text) = serde_json::to_string(&initial_sync) {
            if ws_tx
                .send(Message::Text(initial_text.into()))
                .await
                .is_err()
            {
                self.leave_room(&room_code, &client_id).await;
                return;
            }
        }

        let (direct_tx, mut direct_rx) = tokio::sync::mpsc::channel::<String>(32);

        let send_task = tokio::spawn(async move {
            loop {
                tokio::select! {
                    biased;
                    direct = direct_rx.recv() => {
                        match direct {
                            Some(text) => {
                                if ws_tx.send(Message::Text(text.into())).await.is_err() {
                                    break;
                                }
                            }
                            None => break,
                        }
                    }
                    bcast = rx.recv() => {
                        match bcast {
                            Ok(text) => {
                                if ws_tx.send(Message::Text(text.into())).await.is_err() {
                                    break;
                                }
                            }
                            Err(broadcast::error::RecvError::Lagged(skipped)) => {
                                debug!(skipped, "SyncPlay WebSocket receiver lagged");
                            }
                            Err(broadcast::error::RecvError::Closed) => break,
                        }
                    }
                }
            }
        });

        while let Some(frame) = ws_rx.next().await {
            match frame {
                Ok(Message::Text(text)) => {
                    match serde_json::from_str::<SyncPlayClientMessage>(text.as_str()) {
                        Ok(cmd) => {
                            match self
                                .handle_client_message(&room_code, &client_id, cmd)
                                .await
                            {
                                Ok(Some(reply)) => {
                                    if let Ok(encoded) = serde_json::to_string(&reply) {
                                        let _ = direct_tx.send(encoded).await;
                                    }
                                }
                                Ok(None) => {}
                                Err(_) => break,
                            }
                        }
                        Err(err) => {
                            let err_msg = SyncPlayServerMessage::Error {
                                code: "invalid_message".to_string(),
                                message: format!("invalid SyncPlay payload: {err}"),
                            };
                            if let Ok(encoded) = serde_json::to_string(&err_msg) {
                                let _ = direct_tx.send(encoded).await;
                            }
                        }
                    }
                }
                Ok(Message::Close(_)) => break,
                Ok(Message::Ping(_)) | Ok(Message::Pong(_)) | Ok(Message::Binary(_)) => {}
                Err(_) => break,
            }
        }

        drop(direct_tx);
        send_task.abort();
        self.leave_room(&room_code, &client_id).await;
    }

    /// Reap empty rooms idle for at least `max_idle` (or abandoned rooms idle for `max_idle * 6`).
    pub async fn reap_idle_rooms(&self, max_idle: Duration) -> usize {
        let mut rooms = self.rooms.write().await;
        let before = rooms.len();
        let hard_cap = max_idle.saturating_mul(6);
        rooms.retain(|code, room| {
            let idle = room.last_activity.elapsed();
            let keep = if room.participants.is_empty() {
                idle < max_idle
            } else {
                idle < hard_cap
            };
            if !keep {
                debug!(room_code = %code, "reaped idle SyncPlay room");
            }
            keep
        });
        before.saturating_sub(rooms.len())
    }

    /// Spawn a background task that periodically reaps idle SyncPlay rooms until shutdown.
    pub fn spawn_reaper(
        self: &Arc<Self>,
        max_idle: Duration,
        mut shutdown: watch::Receiver<bool>,
    ) -> JoinHandle<()> {
        let hub = Arc::clone(self);
        let poll_interval = (max_idle / 4).clamp(Duration::from_secs(5), Duration::from_secs(60));
        tokio::spawn(async move {
            let mut ticker = tokio::time::interval(poll_interval);
            ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
            loop {
                tokio::select! {
                    _ = ticker.tick() => {
                        let reaped = hub.reap_idle_rooms(max_idle).await;
                        if reaped > 0 {
                            info!(reaped, "reaped idle SyncPlay rooms");
                        }
                    }
                    changed = shutdown.changed() => {
                        if changed.is_err() || *shutdown.borrow() {
                            break;
                        }
                    }
                }
            }
        })
    }
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn room_code_generation_and_normalization() {
        let code = generate_room_code();
        assert_eq!(code.len(), ROOM_CODE_LEN);
        assert!(code.bytes().all(|b| b.is_ascii_uppercase()));

        assert_eq!(normalize_room_code("  ab12cd "), Some("AB12CD".to_string()));
        assert_eq!(normalize_room_code("ABC"), None);
        assert_eq!(normalize_room_code("ABC$EF"), None);
        assert_eq!(normalize_room_code("ABCDEFG"), None);
    }

    #[tokio::test]
    async fn drift_correction_and_idle_room_reaper() {
        let hub = SyncPlayHub::new();
        let created = hub
            .create_room(CreateRoomRequest {
                media_id: "movie-42".into(),
                title: "Interstellar".into(),
                position_ms: 10_000,
            })
            .await;
        assert_eq!(created.room_code.len(), ROOM_CODE_LEN);
        assert_eq!(hub.active_room_count().await, 1);

        // Manually backdate state_updated_at_ms to test playing drift advancement.
        {
            let mut rooms = hub.rooms.write().await;
            let room = rooms.get_mut(&created.room_code).expect("room exists");
            room.playing = true;
            room.playback_rate = 1.5;
            room.base_position_ms = 10_000;
            room.state_updated_at_ms = 1_000_000;
            assert_eq!(room.effective_position_ms(1_002_000), 13_000);
        }

        // Reaping with 0s idle timeout removes empty room immediately.
        let reaped = hub.reap_idle_rooms(Duration::ZERO).await;
        assert_eq!(reaped, 1);
        assert_eq!(hub.active_room_count().await, 0);
        assert!(hub.get_room(&created.room_code).await.is_none());
    }
}
