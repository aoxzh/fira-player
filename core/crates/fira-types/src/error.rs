// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 统一错误类型（沿用 Lekis 稳定错误码规范）。

use serde::{Deserialize, Serialize};

/// 核心对外的结果类型。
pub type Result<T> = std::result::Result<T, FiraError>;

/// 稳定的错误码。**只能新增，不能修改或删除已有的值**。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ErrorCode {
    /// 目标不存在。
    NotFound,
    /// 参数不合法。
    InvalidArgument,
    /// 当前平台或当前源不支持此操作。
    Unsupported,
    /// 功能尚未实现。
    NotImplemented,
    /// 本地文件系统错误。
    Io,
    /// 网络错误（超时、连接失败、DNS 等）。
    Network,
    /// 需要登录或凭据无效。
    Auth,
    /// 数据库错误。
    Database,
    /// 媒体探测或解码错误。
    Decode,
    /// 插件错误。
    Plugin,
    /// 权限不足。
    PermissionDenied,
    /// 操作被取消。
    Cancelled,
    /// 远端限流。
    RateLimited,
    /// 内部错误。
    Internal,
}

impl ErrorCode {
    /// 错误码的稳定字符串形式。
    pub fn as_str(self) -> &'static str {
        match self {
            Self::NotFound => "not_found",
            Self::InvalidArgument => "invalid_argument",
            Self::Unsupported => "unsupported",
            Self::NotImplemented => "not_implemented",
            Self::Io => "io",
            Self::Network => "network",
            Self::Auth => "auth",
            Self::Database => "database",
            Self::Decode => "decode",
            Self::Plugin => "plugin",
            Self::PermissionDenied => "permission_denied",
            Self::Cancelled => "cancelled",
            Self::RateLimited => "rate_limited",
            Self::Internal => "internal",
        }
    }
}

/// 核心统一错误。
#[derive(Debug, Clone, thiserror::Error)]
#[error("[{}] {message}", code.as_str())]
pub struct FiraError {
    /// 稳定错误码。
    pub code: ErrorCode,
    /// 面向开发者和日志的说明（不要直接原样展示给普通用户）。
    pub message: String,
}

impl FiraError {
    /// 使用错误码和说明构造错误。
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }

    /// 功能未实现占位。
    pub fn not_implemented(what: &str) -> Self {
        Self::new(
            ErrorCode::NotImplemented,
            format!("not implemented yet: {what}"),
        )
    }

    /// 不存在。
    pub fn not_found(what: impl Into<String>) -> Self {
        Self::new(ErrorCode::NotFound, what)
    }

    /// 参数非法。
    pub fn invalid(what: impl Into<String>) -> Self {
        Self::new(ErrorCode::InvalidArgument, what)
    }

    /// 不支持。
    pub fn unsupported(what: impl Into<String>) -> Self {
        Self::new(ErrorCode::Unsupported, what)
    }

    /// 内部错误。
    pub fn internal(what: impl Into<String>) -> Self {
        Self::new(ErrorCode::Internal, what)
    }
}

impl From<std::io::Error> for FiraError {
    fn from(e: std::io::Error) -> Self {
        let code = match e.kind() {
            std::io::ErrorKind::NotFound => ErrorCode::NotFound,
            std::io::ErrorKind::PermissionDenied => ErrorCode::PermissionDenied,
            std::io::ErrorKind::TimedOut | std::io::ErrorKind::ConnectionRefused => {
                ErrorCode::Network
            }
            _ => ErrorCode::Io,
        };
        Self::new(code, e.to_string())
    }
}
