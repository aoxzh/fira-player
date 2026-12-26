// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! 有界 `flutter_rust_bridge` v2 执行器：
//! - 将 FFI `SimpleThreadPool` 固定为 4 线程（避免在 16+ 核桌面 CPU 上盲目创建 16 条工作线程）。
//! - 惰性初始化 FRB 内部异步运行时（仅 1 条工作线程 + 4 条阻塞线程）：
//!   当前全部 `#[frb]` API 均为同步 `wrap_normal` 函数，启动与日常运行阶段 0 条冗余 `tokio-rt-worker` 线程；
//!   若未来新增 `async fn` FFI，则在首次调用时自动按需启动有界运行时，保持 100% 协议兼容。

use flutter_rust_bridge::handler::{NoOpErrorListener, SimpleExecutor, SimpleHandler};
use flutter_rust_bridge::{BaseAsyncRuntime, JoinHandle, SimpleThreadPool};
use std::future::Future;
use std::panic::AssertUnwindSafe;
use std::sync::{LazyLock, OnceLock};

/// FRB 同步 FFI 调度线程池大小（`wrap_normal`）。
pub(crate) const FRB_THREAD_POOL_SIZE: usize = 4;
/// FRB 惰性异步运行时工作线程数（仅在首次 `wrap_async` 调用时初始化）。
pub(crate) const FRB_ASYNC_WORKER_THREADS: usize = 1;
/// FRB 惰性异步运行时阻塞线程上限。
pub(crate) const FRB_ASYNC_MAX_BLOCKING_THREADS: usize = 4;

/// 惰性初始化的有界 Tokio 运行时，实现 FRB [`BaseAsyncRuntime`]。
pub(crate) struct LazyFrbAsyncRuntime {
    runtime: OnceLock<AssertUnwindSafe<tokio::runtime::Runtime>>,
}

impl LazyFrbAsyncRuntime {
    const fn new() -> Self {
        Self {
            runtime: OnceLock::new(),
        }
    }

    #[cfg(test)]
    pub(crate) fn is_initialized(&self) -> bool {
        self.runtime.get().is_some()
    }
}

impl BaseAsyncRuntime for LazyFrbAsyncRuntime {
    fn spawn<F>(&self, future: F) -> JoinHandle<F::Output>
    where
        F: Future + Send + 'static,
        F::Output: Send + 'static,
    {
        let rt = self.runtime.get_or_init(|| {
            #[allow(clippy::expect_used)]
            let built = tokio::runtime::Builder::new_multi_thread()
                .enable_all()
                .worker_threads(FRB_ASYNC_WORKER_THREADS)
                .max_blocking_threads(FRB_ASYNC_MAX_BLOCKING_THREADS)
                .thread_name("fira-frb-async")
                .build()
                .expect("build bounded FRB async runtime");
            AssertUnwindSafe(built)
        });
        rt.0.spawn(future)
    }
}

/// Fira 自定义有界 FRB Handler 类型（与默认 [`flutter_rust_bridge::DefaultHandler`] 共享相同 `Handler` ABI）。
pub(crate) type BoundedFrbHandler = SimpleHandler<
    SimpleExecutor<NoOpErrorListener, SimpleThreadPool, LazyFrbAsyncRuntime>,
    NoOpErrorListener,
>;

pub(crate) fn build_bounded_thread_pool() -> SimpleThreadPool {
    let pool = threadpool::Builder::new()
        .num_threads(FRB_THREAD_POOL_SIZE)
        .thread_name("fira-frb-worker".to_string())
        .build();
    SimpleThreadPool(pool)
}

pub(crate) fn build_bounded_handler() -> BoundedFrbHandler {
    SimpleHandler::new(
        SimpleExecutor::new(
            NoOpErrorListener,
            build_bounded_thread_pool(),
            LazyFrbAsyncRuntime::new(),
        ),
        NoOpErrorListener,
    )
}

/// 替代 `frb_generated_default_handler!()` 的全局有界 FRB Handler 实例。
pub(crate) static FLUTTER_RUST_BRIDGE_HANDLER: LazyLock<BoundedFrbHandler> = LazyLock::new(|| {
    assert_eq!(
        crate::frb_generated::FLUTTER_RUST_BRIDGE_CODEGEN_VERSION,
        flutter_rust_bridge::for_generated::FLUTTER_RUST_BRIDGE_RUNTIME_VERSION,
        "Please ensure flutter_rust_bridge's codegen ({}) and runtime ({}) versions are the same",
        crate::frb_generated::FLUTTER_RUST_BRIDGE_CODEGEN_VERSION,
        flutter_rust_bridge::for_generated::FLUTTER_RUST_BRIDGE_RUNTIME_VERSION,
    );
    build_bounded_handler()
});

#[cfg(test)]
#[allow(clippy::expect_used, clippy::unwrap_used)]
mod tests {
    use super::*;
    use flutter_rust_bridge::BaseThreadPool;
    use std::sync::mpsc;

    #[test]
    fn bounded_thread_pool_caps_worker_count_and_executes_jobs() {
        let pool = build_bounded_thread_pool();
        assert_eq!(pool.0.max_count(), FRB_THREAD_POOL_SIZE);

        let (tx, rx) = mpsc::channel();
        pool.execute(move || {
            let _ = tx.send(42u32);
        });
        assert_eq!(rx.recv().expect("pool job result"), 42);
    }

    #[test]
    fn lazy_async_runtime_does_not_spawn_until_first_use() {
        let rt = LazyFrbAsyncRuntime::new();
        assert!(!rt.is_initialized());

        let (tx, rx) = mpsc::channel();
        let _handle = rt.spawn(async move {
            let _ = tx.send(7u32);
        });
        assert!(rt.is_initialized());
        assert_eq!(rx.recv().expect("async task result"), 7);
    }

    #[test]
    fn global_handler_initializes_with_matching_codegen_version() {
        let _handler = &*FLUTTER_RUST_BRIDGE_HANDLER;
    }
}
