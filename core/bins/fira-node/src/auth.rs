// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Constant-time Bearer token authentication middleware.
//!
//! - `/healthz` is always exempt so container orchestrators and NAS health checks
//!   do not require credentials.
//! - Token comparison hashes both sides with SHA-256 and compares the fixed-length
//!   32-byte digests with `subtle::ConstantTimeEq` so neither byte values nor token
//!   length leak via timing.
//! - Tokens are never written to logs or error responses.

use axum::body::Body;
use axum::extract::State;
use axum::http::{header, Method, Request, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::json;
use sha2::{Digest, Sha256};
use std::sync::Arc;
use subtle::ConstantTimeEq;

/// Pre-hashed Bearer token verifier.
#[derive(Clone)]
pub struct BearerAuth {
    expected_digest: Option<[u8; 32]>,
}

impl BearerAuth {
    /// Construct a verifier from an optional configured token.
    ///
    /// When `token` is `None` or empty, authentication is disabled.
    pub fn new(token: Option<&str>) -> Self {
        let expected_digest = token
            .map(str::trim)
            .filter(|t| !t.is_empty())
            .map(sha256_bytes);
        Self { expected_digest }
    }

    /// Whether Bearer authentication is enforced.
    pub fn is_enabled(&self) -> bool {
        self.expected_digest.is_some()
    }

    /// Constant-time verification of a presented token string.
    pub fn verify_token(&self, presented: &str) -> bool {
        let Some(expected) = self.expected_digest else {
            return true;
        };
        let actual = sha256_bytes(presented);
        bool::from(expected.ct_eq(&actual))
    }

    /// Derive a deterministic, session-scoped HMAC-like token bound strictly to
    /// one HLS transcode `session_id` (returns `None` when auth is disabled).
    ///
    /// Embedding this scoped token in `master.m3u8` and `index.m3u8` allows
    /// browsers and native media players to fetch child playlists and `.ts`/`.m4s`
    /// segments without 401 errors while preventing master-token leakage or
    /// cross-session replay.
    pub fn hls_session_token(&self, session_id: &str) -> Option<String> {
        let expected = self.expected_digest?;
        let mut hasher = Sha256::new();
        hasher.update(expected);
        hasher.update(b":fira-hls-session-v1:");
        hasher.update(session_id.as_bytes());
        let digest = hasher.finalize();
        // 24 bytes (192 bits) lowercase hex — URL-safe with zero percent-encoding needed.
        let mut out = String::with_capacity(48);
        const HEX: &[u8; 16] = b"0123456789abcdef";
        for &b in &digest[..24] {
            out.push(HEX[(b >> 4) as usize] as char);
            out.push(HEX[(b & 0x0f) as usize] as char);
        }
        Some(out)
    }

    /// Constant-time verification of a session-scoped HLS token for `session_id`.
    pub fn verify_hls_session_token(&self, session_id: &str, presented: &str) -> bool {
        let Some(expected) = self.hls_session_token(session_id) else {
            return true;
        };
        if presented.len() != expected.len() {
            return false;
        }
        bool::from(expected.as_bytes().ct_eq(presented.as_bytes()))
    }

    /// Extract and verify the `Authorization: Bearer <token>` header value.
    pub fn verify_authorization_header(&self, header_value: Option<&str>) -> bool {
        if !self.is_enabled() {
            return true;
        }
        let Some(raw) = header_value else {
            return false;
        };
        let Some(token) = extract_bearer_token(raw) else {
            return false;
        };
        self.verify_token(token)
    }
}

fn sha256_bytes(input: &str) -> [u8; 32] {
    let digest = Sha256::digest(input.as_bytes());
    let mut out = [0u8; 32];
    out.copy_from_slice(&digest);
    out
}

/// Extract the token from an `Authorization` header using RFC 6750 Bearer scheme.
pub fn extract_bearer_token(header_value: &str) -> Option<&str> {
    let trimmed = header_value.trim();
    let (scheme, rest) = trimmed.split_once(' ')?;
    if !scheme.eq_ignore_ascii_case("bearer") {
        return None;
    }
    let token = rest.trim();
    if token.is_empty() {
        None
    } else {
        Some(token)
    }
}

fn decode_hex_nibble(b: u8) -> Option<u8> {
    match b {
        b'0'..=b'9' => Some(b - b'0'),
        b'a'..=b'f' => Some(b - b'a' + 10),
        b'A'..=b'F' => Some(b - b'A' + 10),
        _ => None,
    }
}

/// RFC 3986 percent-decoder for query parameter values (leaves literal `+` intact so raw base64
/// tokens continue to work alongside `%2B`/`%2F`/`%3D`-encoded tokens).
fn percent_decode_query_value(raw: &str) -> Option<String> {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' {
            let hi = bytes.get(i + 1).and_then(|&b| decode_hex_nibble(b))?;
            let lo = bytes.get(i + 2).and_then(|&b| decode_hex_nibble(b))?;
            out.push((hi << 4) | lo);
            i += 3;
        } else {
            out.push(bytes[i]);
            i += 1;
        }
    }
    String::from_utf8(out).ok()
}

/// RFC 3986 percent-encoder for query parameter values.
pub fn percent_encode_query_value(raw: &str) -> String {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    let mut out = String::with_capacity(raw.len());
    for &b in raw.as_bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push('%');
            out.push(HEX[(b >> 4) as usize] as char);
            out.push(HEX[(b & 0x0f) as usize] as char);
        }
    }
    out
}

/// Extract and percent-decode the `token` parameter from an HTTP query string.
pub fn extract_query_token(query: Option<&str>) -> Option<String> {
    let query = query?;
    for pair in query.split('&') {
        if let Some((k, v)) = pair.split_once('=') {
            if k == "token" && !v.trim().is_empty() {
                let decoded = percent_decode_query_value(v.trim())?;
                let trimmed = decoded.trim();
                if !trimmed.is_empty() {
                    return Some(trimmed.to_string());
                }
            }
        }
    }
    None
}

fn extract_transcode_session_id(path: &str) -> Option<&str> {
    let rest = path.strip_prefix("/api/v1/transcode/")?;
    let (session_id, _) = rest.split_once('/')?;
    if session_id.is_empty() || session_id == "sessions" {
        None
    } else {
        Some(session_id)
    }
}

fn is_item_media_asset_path(path: &str) -> bool {
    let Some(rest) = path.strip_prefix("/api/v1/items/") else {
        return false;
    };
    let Some((id_seg, tail)) = rest.split_once('/') else {
        return false;
    };
    if id_seg.is_empty() || !id_seg.bytes().all(|b| b.is_ascii_digit()) {
        return false;
    }
    tail == "stream"
        || tail == "trickplay.bif"
        || tail.starts_with("artwork/")
        || tail.starts_with("subtitles/")
}

/// Axum middleware enforcing Bearer authentication on all API paths except `/healthz`
/// and the zero-data static Web UI shell (`GET /`, `GET /web`, `GET /web/vendor/hls.min.js`).
pub async fn bearer_auth_middleware(
    State(auth): State<Arc<BearerAuth>>,
    request: Request<Body>,
    next: Next,
) -> Response {
    let path = request.uri().path();
    if path == "/healthz" {
        return next.run(request).await;
    }
    if (path == "/" || path == "/web" || path == "/web/vendor/hls.min.js")
        && matches!(*request.method(), Method::GET | Method::HEAD)
    {
        return next.run(request).await;
    }
    if !auth.is_enabled() {
        return next.run(request).await;
    }

    let header_value = request
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok());

    if auth.verify_authorization_header(header_value) {
        return next.run(request).await;
    }

    // Browser WebSocket and native HTML5 `<video>`/`<img>`/`<track>`/HLS requests cannot attach
    // custom Authorization headers; accept `?token=<secret>` strictly on WS routes and
    // read-only GET/HEAD media/asset routes using constant-time SHA-256 verification.
    // On HLS transcode artifact routes, also accept the session-scoped signed HLS token.
    let is_read_method = matches!(*request.method(), Method::GET | Method::HEAD);
    let transcode_session_id = if is_read_method {
        extract_transcode_session_id(path)
    } else {
        None
    };
    let allows_query_token = path.starts_with("/api/syncplay/v1/ws/")
        || transcode_session_id.is_some()
        || (is_read_method && is_item_media_asset_path(path));
    if allows_query_token {
        if let Some(query_token) = extract_query_token(request.uri().query()) {
            if auth.verify_token(&query_token)
                || transcode_session_id
                    .is_some_and(|sid| auth.verify_hls_session_token(sid, &query_token))
            {
                return next.run(request).await;
            }
        }
    }

    (
        StatusCode::UNAUTHORIZED,
        [(header::WWW_AUTHENTICATE, "Bearer realm=\"fira-node\"")],
        Json(json!({
            "error": "unauthorized",
            "message": "valid Bearer token required"
        })),
    )
        .into_response()
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used)]
mod tests {
    use super::*;

    #[test]
    fn disabled_auth_allows_missing_header() {
        let auth = BearerAuth::new(None);
        assert!(!auth.is_enabled());
        assert!(auth.verify_authorization_header(None));
        assert!(auth.verify_authorization_header(Some("anything")));
    }

    #[test]
    fn constant_time_token_verification() {
        let auth = BearerAuth::new(Some("my-secret-token-123"));
        assert!(auth.is_enabled());
        assert!(auth.verify_authorization_header(Some("Bearer my-secret-token-123")));
        assert!(auth.verify_authorization_header(Some("bearer my-secret-token-123")));
        assert!(!auth.verify_authorization_header(Some("Bearer my-secret-token-124")));
        assert!(!auth.verify_authorization_header(Some("Bearer short")));
        assert!(!auth.verify_authorization_header(Some("Basic dXNlcjpwYXNz")));
        assert!(!auth.verify_authorization_header(Some("Bearer   ")));
        assert!(!auth.verify_authorization_header(None));
    }

    #[test]
    fn extract_query_token_percent_decodes_special_chars() {
        assert_eq!(
            extract_query_token(Some("foo=1&token=abc%2Bdef%2Fghi%3D&bar=2")).as_deref(),
            Some("abc+def/ghi=")
        );
        assert_eq!(
            extract_query_token(Some("token=raw+plus/slash=")).as_deref(),
            Some("raw+plus/slash=")
        );
        assert_eq!(
            extract_query_token(Some("token=p%40ss%20word")).as_deref(),
            Some("p@ss word")
        );
        assert_eq!(extract_query_token(Some("token=%ZZinvalid")), None);
    }

    #[tokio::test]
    async fn middleware_allows_head_and_percent_encoded_query_token_on_media_routes() {
        use axum::middleware;
        use axum::routing::get;
        use axum::Router;
        use tower::ServiceExt;

        let auth = Arc::new(BearerAuth::new(Some("tok+en/123=")));
        let app = Router::new()
            .route(
                "/api/v1/items/42/stream",
                get(|| async { StatusCode::OK }).head(|| async { StatusCode::OK }),
            )
            .route(
                "/api/v1/transcode/hls-1/master.m3u8",
                get(|| async { StatusCode::OK })
                    .head(|| async { StatusCode::OK })
                    .post(|| async { StatusCode::OK }),
            )
            .route("/api/v1/library/items", get(|| async { StatusCode::OK }))
            .route_layer(middleware::from_fn_with_state(auth, bearer_auth_middleware));

        // HEAD on /stream with percent-encoded query token succeeds.
        let req = Request::builder()
            .method(Method::HEAD)
            .uri("/api/v1/items/42/stream?token=tok%2Ben%2F123%3D")
            .body(Body::empty())
            .unwrap();
        let resp = app.clone().oneshot(req).await.unwrap();
        assert_eq!(resp.status(), StatusCode::OK);

        // HEAD on /transcode/* with percent-encoded query token succeeds.
        let req = Request::builder()
            .method(Method::HEAD)
            .uri("/api/v1/transcode/hls-1/master.m3u8?token=tok%2Ben%2F123%3D")
            .body(Body::empty())
            .unwrap();
        let resp = app.clone().oneshot(req).await.unwrap();
        assert_eq!(resp.status(), StatusCode::OK);

        // POST on /transcode/* with query token must stay 401.
        let req = Request::builder()
            .method(Method::POST)
            .uri("/api/v1/transcode/hls-1/master.m3u8?token=tok%2Ben%2F123%3D")
            .body(Body::empty())
            .unwrap();
        let resp = app.clone().oneshot(req).await.unwrap();
        assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);

        // GET on general library API with query token must stay 401.
        let req = Request::builder()
            .method(Method::GET)
            .uri("/api/v1/library/items?token=tok%2Ben%2F123%3D")
            .body(Body::empty())
            .unwrap();
        let resp = app.oneshot(req).await.unwrap();
        assert_eq!(resp.status(), StatusCode::UNAUTHORIZED);
    }

    #[tokio::test]
    async fn hls_session_token_is_scoped_to_single_session_and_read_only() {
        use axum::middleware;
        use axum::routing::get;
        use axum::Router;
        use tower::ServiceExt;

        let auth = Arc::new(BearerAuth::new(Some("master+secret/token=")));
        let s1_tok = auth.hls_session_token("hls-session-1").unwrap();
        let s2_tok = auth.hls_session_token("hls-session-2").unwrap();
        assert_ne!(s1_tok, s2_tok);
        assert!(auth.verify_hls_session_token("hls-session-1", &s1_tok));
        assert!(!auth.verify_hls_session_token("hls-session-2", &s1_tok));
        assert!(!auth.verify_token(&s1_tok));
        assert_eq!(percent_encode_query_value("a+b/c=d e"), "a%2Bb%2Fc%3Dd%20e");

        let app = Router::new()
            .route(
                "/api/v1/transcode/{id}/{seg}",
                get(|| async { StatusCode::OK }).delete(|| async { StatusCode::NO_CONTENT }),
            )
            .route(
                "/api/v1/items/{id}/artwork/{kind}",
                get(|| async { StatusCode::OK }),
            )
            .route(
                "/api/v1/items/{id}/subtitles/{idx}",
                get(|| async { StatusCode::OK }),
            )
            .route(
                "/api/v1/items/{id}/trickplay.bif",
                get(|| async { StatusCode::OK }),
            )
            .route("/api/v1/items/{id}", get(|| async { StatusCode::OK }))
            .route_layer(middleware::from_fn_with_state(auth, bearer_auth_middleware));

        // Scoped HLS session token works for matching session playlist & segment.
        let ok = app
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(format!(
                        "/api/v1/transcode/hls-session-1/seg_00000.ts?token={s1_tok}"
                    ))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(ok.status(), StatusCode::OK);

        // Cross-session replay is rejected (401).
        let wrong_session = app
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(format!(
                        "/api/v1/transcode/hls-session-2/seg_00000.ts?token={s1_tok}"
                    ))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(wrong_session.status(), StatusCode::UNAUTHORIZED);

        // DELETE with HLS session token is rejected (401).
        let delete_denied = app
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::DELETE)
                    .uri(format!(
                        "/api/v1/transcode/hls-session-1/seg_00000.ts?token={s1_tok}"
                    ))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(delete_denied.status(), StatusCode::UNAUTHORIZED);

        // Scoped HLS token cannot access item detail or asset endpoints.
        let detail_denied = app
            .clone()
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(format!("/api/v1/items/1?token={s1_tok}"))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(detail_denied.status(), StatusCode::UNAUTHORIZED);

        // Master query token works on artwork, subtitles, and trickplay asset routes, but not JSON item detail.
        let enc_master = percent_encode_query_value("master+secret/token=");
        for asset_path in [
            "/api/v1/items/7/artwork/poster",
            "/api/v1/items/7/subtitles/0",
            "/api/v1/items/7/trickplay.bif",
        ] {
            let resp = app
                .clone()
                .oneshot(
                    Request::builder()
                        .method(Method::GET)
                        .uri(format!("{asset_path}?token={enc_master}"))
                        .body(Body::empty())
                        .unwrap(),
                )
                .await
                .unwrap();
            assert_eq!(
                resp.status(),
                StatusCode::OK,
                "asset {asset_path} should allow query token"
            );
        }
        let json_denied = app
            .oneshot(
                Request::builder()
                    .method(Method::GET)
                    .uri(format!("/api/v1/items/7?token={enc_master}"))
                    .body(Body::empty())
                    .unwrap(),
            )
            .await
            .unwrap();
        assert_eq!(json_denied.status(), StatusCode::UNAUTHORIZED);
    }
}
