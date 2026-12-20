// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 提供方级线程安全熔断器（`tmdb` / `bangumi`）。
//!
//! 连续失败达到阈值（默认 3 次）后进入冷却窗口（默认 60 秒）快速拒绝请求，
//! 冷却期满转入半开态（Half-Open）允许探测请求，探测成功则完全复位，失败则重新熔断。

use std::sync::Mutex;
use std::time::{Duration, Instant};

/// 默认连续失败触发阈值。
pub const DEFAULT_FAILURE_THRESHOLD: u32 = 3;

/// 默认熔断冷却时长（60 秒）。
pub const DEFAULT_COOLDOWN: Duration = Duration::from_secs(60);

/// 熔断器当前所处状态。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CircuitState {
    /// 闭合态：允许正常请求。
    Closed,
    /// 打开态：处于冷却窗口内，拒绝请求。
    Open,
    /// 半开态：冷却期刚结束，允许探测请求验证服务是否恢复。
    HalfOpen,
}

#[derive(Debug)]
struct InnerState {
    failures: u32,
    open_until: Option<Instant>,
    half_open: bool,
}

/// 线程安全的提供方熔断器。
#[derive(Debug)]
pub struct CircuitBreaker {
    provider: String,
    threshold: u32,
    cooldown: Duration,
    inner: Mutex<InnerState>,
}

impl CircuitBreaker {
    /// 创建自定义阈值与冷却时长的熔断器。
    pub fn new(provider: impl Into<String>, threshold: u32, cooldown: Duration) -> Self {
        Self {
            provider: provider.into(),
            threshold: threshold.max(1),
            cooldown,
            inner: Mutex::new(InnerState {
                failures: 0,
                open_until: None,
                half_open: false,
            }),
        }
    }

    /// 使用默认策略（连续 3 次失败、冷却 60 秒）创建熔断器。
    pub fn with_defaults(provider: impl Into<String>) -> Self {
        Self::new(provider, DEFAULT_FAILURE_THRESHOLD, DEFAULT_COOLDOWN)
    }

    /// 熔断器绑定的提供方名称。
    pub fn provider(&self) -> &str {
        &self.provider
    }

    /// 连续失败阈值。
    pub fn threshold(&self) -> u32 {
        self.threshold
    }

    /// 熔断冷却时长。
    pub fn cooldown(&self) -> Duration {
        self.cooldown
    }

    /// 查询当前熔断状态（不修改内部状态）。
    pub fn state(&self) -> CircuitState {
        let Ok(guard) = self.inner.lock() else {
            return CircuitState::Closed;
        };
        if let Some(until) = guard.open_until {
            if Instant::now() < until {
                return CircuitState::Open;
            }
            return CircuitState::HalfOpen;
        }
        if guard.half_open {
            CircuitState::HalfOpen
        } else {
            CircuitState::Closed
        }
    }

    /// 判断当前是否允许发出请求；若冷却期已到则自动转入半开态并放行。
    pub fn allow_request(&self) -> bool {
        let Ok(mut guard) = self.inner.lock() else {
            return true;
        };
        if let Some(until) = guard.open_until {
            if Instant::now() < until {
                return false;
            }
            // 冷却期结束，进入半开态，允许探测。
            guard.open_until = None;
            guard.half_open = true;
        }
        true
    }

    /// 记录一次成功响应：清零失败计数并恢复到闭合态。
    pub fn record_success(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            guard.failures = 0;
            guard.open_until = None;
            guard.half_open = false;
        }
    }

    /// 记录一次失败响应；若本次触发或维持熔断打开，返回 `true`。
    pub fn record_failure(&self) -> bool {
        let Ok(mut guard) = self.inner.lock() else {
            return false;
        };
        guard.failures = guard.failures.saturating_add(1);
        if guard.half_open || guard.failures >= self.threshold {
            guard.open_until = Some(Instant::now() + self.cooldown);
            guard.half_open = false;
            tracing::warn!(
                target: "fira_enrich::circuit",
                provider = %self.provider,
                failures = guard.failures,
                cooldown_secs = self.cooldown.as_secs(),
                "metadata provider circuit opened"
            );
            true
        } else {
            false
        }
    }

    /// 当前累计连续失败次数。
    pub fn consecutive_failures(&self) -> u32 {
        self.inner.lock().map(|g| g.failures).unwrap_or(0)
    }

    /// 手动重置熔断器（例如用户修改了 API Key 或网络配置）。
    pub fn reset(&self) {
        self.record_success();
    }
}

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;

    #[test]
    fn opens_at_threshold_transitions_to_half_open_and_recovers() {
        let breaker = CircuitBreaker::new("tmdb", 3, Duration::from_millis(40));
        assert_eq!(breaker.state(), CircuitState::Closed);
        assert!(breaker.allow_request());

        assert!(!breaker.record_failure());
        assert!(!breaker.record_failure());
        assert_eq!(breaker.state(), CircuitState::Closed);

        // 第 3 次失败触发熔断
        assert!(breaker.record_failure());
        assert_eq!(breaker.state(), CircuitState::Open);
        assert!(!breaker.allow_request());
        assert_eq!(breaker.consecutive_failures(), 3);

        // 等待冷却期结束，进入半开态
        std::thread::sleep(Duration::from_millis(55));
        assert_eq!(breaker.state(), CircuitState::HalfOpen);
        assert!(breaker.allow_request());
        assert_eq!(breaker.state(), CircuitState::HalfOpen);

        // 探测成功 -> 闭合复位
        breaker.record_success();
        assert_eq!(breaker.state(), CircuitState::Closed);
        assert_eq!(breaker.consecutive_failures(), 0);
    }

    #[test]
    fn half_open_failure_reopens_immediately() {
        let breaker = CircuitBreaker::new("bangumi", 2, Duration::from_millis(30));
        assert!(!breaker.record_failure());
        assert!(breaker.record_failure());
        assert_eq!(breaker.state(), CircuitState::Open);

        std::thread::sleep(Duration::from_millis(45));
        assert!(breaker.allow_request());
        assert_eq!(breaker.state(), CircuitState::HalfOpen);

        assert!(breaker.record_failure());
        assert_eq!(breaker.state(), CircuitState::Open);
        assert!(!breaker.allow_request());
    }
}
