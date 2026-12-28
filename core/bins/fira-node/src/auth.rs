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

fn extract_query_token(query: Option<&str>) -> Option<String> {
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

/// Axum middleware enforcing Bearer authentication on all API paths except `/healthz`
/// and the zero-data static Web UI shell (`GET /`, `GET /web`).
pub async fn bearer_auth_middleware(
    State(auth): State<Arc<BearerAuth>>,
    request: Request<Body>,
    next: Next,
) -> Response {
    let path = request.uri().path();
    if path == "/healthz" {
        return next.run(request).await;
    }
    if (path == "/" || path == "/web") && matches!(*request.method(), Method::GET | Method::HEAD) {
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

    // Browser WebSocket and native HTML5 `<video>` / player probe requests cannot attach custom
    // Authorization headers; accept `?token=<secret>` strictly on WS routes and
    // read-only GET/HEAD media stream routes using constant-time SHA-256 verification.
    let allows_query_token = path.starts_with("/api/syncplay/v1/ws/")
        || (matches!(*request.method(), Method::GET | Method::HEAD)
            && (path.starts_with("/api/v1/transcode/")
                || (path.starts_with("/api/v1/items/") && path.ends_with("/stream"))));
    if allows_query_token {
        if let Some(query_token) = extract_query_token(request.uri().query()) {
            if auth.verify_token(&query_token) {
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
}
