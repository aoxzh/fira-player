//! 纯 Rust WebAssembly 插件运行时（`wasmi`，阶段 C2）。
//!
//! 对应清单里的 `"runtime": "wasm"`，与 [`crate::JsRuntime`] 共用同一套
//! [`PluginRuntime`] trait、[`HostBridge`] 权限校验和私有存储配额。
//!
//! # 核心模块 ABI（与 `plugin-sdk/wit/lekis-plugin.wit` 能力一一对应）
//!
//! 插件模块需导出：
//! - `memory`：线性内存；
//! - `lekis_alloc(len: i32) -> i32`：在 guest 线性内存中分配 `len` 字节缓冲；
//! - 可选 `lekis_dealloc(ptr: i32, len: i32)`：释放缓冲；
//! - 若干能力函数（`search`、`browse`、`stream`、`lyrics`、`artwork`、`playlist`、
//!   `album`、`artist`、`scrobble`、`importPlaylist`、`video`），签名为
//!   `(ptr: i32, len: i32) -> i64`，其中返回值高 32 位为输出指针、低 32 位为字节长度。
//!
//! 宿主在 `"lekis"` 模块下提供受权限约束的导入函数（无文件系统、无环境变量、无原生 socket）：
//! - `http_fetch(ptr, len) -> i64`
//! - `setting_get(ptr, len) -> i64`
//! - `setting_set(k_ptr, k_len, v_ptr, v_len) -> i32`
//! - `storage_get(ptr, len) -> i64`
//! - `storage_set(k_ptr, k_len, v_ptr, v_len) -> i32`
//! - `storage_del(ptr, len)`
//! - `storage_keys() -> i64`
//! - `translate(ptr, len) -> i64`
//! - `app_info() -> i64`
//! - `log(level, ptr, len)`

use std::collections::BTreeMap;
use std::sync::Arc;
use std::time::{Duration, Instant};

use async_trait::async_trait;
use fira_types::{ErrorCode, FiraError, Result};
use wasmi::{
    Caller, Config, Engine, Extern, ExternType, Linker, Module, Store, StoreLimits,
    StoreLimitsBuilder, TrapCode, ValType,
};

use crate::js_host::{HostBridge, HttpTransport, ReqwestTransport};
use crate::manifest::{Capability, PluginManifest};
use crate::permission::Permissions;
use crate::runtime::{
    capability_name, plugin_error_from_code, PluginRuntime, ALL_CAPABILITIES, DEFAULT_CALL_TIMEOUT,
    MEMORY_LIMIT,
};

/// 默认单次调用 fuel 上限（防止死循环占满 CPU）。
pub const DEFAULT_FUEL_LIMIT: u64 = 50_000_000;

/// 宿主与 guest 之间单次 JSON/字符串拷贝上限（8 MiB，防恶意长度参数导致宿主 OOM）。
const MAX_IO_BYTES: usize = 8 * 1024 * 1024;

/// 最大 WASM 表项数。
const MAX_TABLE_ELEMENTS: usize = 10_000;

/// 单次调用的 `Store` 状态（每次调用全新创建，保证跨调用隔离）。
struct WasmStoreState {
    host: Arc<HostBridge>,
    limits: StoreLimits,
    deadline: Instant,
}

impl WasmStoreState {
    fn check_deadline(&self) -> std::result::Result<(), wasmi::Error> {
        if Instant::now() >= self.deadline {
            return Err(wasmi::Error::from(TrapCode::OutOfFuel));
        }
        Ok(())
    }
}

/// 基于 `wasmi` 的沙箱 WASM 插件运行时。
///
/// 模块在加载时编译并校验一次；每次 [`PluginRuntime::call`] 都会使用独立的
/// `Store` 与实例，并施加 fuel 计量、64 MiB 内存硬上限与墙钟超时。
pub struct WasmRuntime {
    manifest: PluginManifest,
    engine: Engine,
    module: Module,
    capabilities: Vec<Capability>,
    host: Arc<HostBridge>,
    call_timeout: Duration,
    fuel_limit: u64,
    memory_limit: usize,
    gate: Arc<tokio::sync::Mutex<()>>,
}

impl std::fmt::Debug for WasmRuntime {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("WasmRuntime")
            .field("id", &self.manifest.id)
            .field("capabilities", &self.capabilities)
            .field("fuel_limit", &self.fuel_limit)
            .field("memory_limit", &self.memory_limit)
            .field("call_timeout", &self.call_timeout)
            .finish_non_exhaustive()
    }
}

impl WasmRuntime {
    /// 编译并校验 `.wasm` 二进制模块（使用默认 [`ReqwestTransport`]）。
    pub fn load(
        manifest: PluginManifest,
        permissions: Permissions,
        wasm_bytes: &[u8],
    ) -> Result<Self> {
        Self::load_with_transport(
            manifest,
            permissions,
            wasm_bytes,
            Arc::new(ReqwestTransport::new()),
        )
    }

    /// 使用自定义 [`HttpTransport`] 编译并校验 `.wasm` 模块（便于单元测试注入 mock）。
    pub fn load_with_transport(
        manifest: PluginManifest,
        permissions: Permissions,
        wasm_bytes: &[u8],
        transport: Arc<dyn HttpTransport>,
    ) -> Result<Self> {
        let mut config = Config::default();
        config.consume_fuel(true);
        let engine = Engine::new(&config);
        let module = Module::new(&engine, wasm_bytes).map_err(|e| {
            FiraError::new(
                ErrorCode::Plugin,
                format!("WASM 插件 {} 校验或编译失败：{e}", manifest.id),
            )
        })?;

        let has_memory = matches!(module.get_export("memory"), Some(ExternType::Memory(_)));
        if !has_memory {
            return Err(FiraError::new(
                ErrorCode::Plugin,
                format!("WASM 插件 {} 必须导出线性内存 `memory`", manifest.id),
            ));
        }
        let has_alloc = matches!(
            module.get_export("lekis_alloc"),
            Some(ExternType::Func(ft))
                if ft.params() == [ValType::I32] && ft.results() == [ValType::I32]
        );
        if !has_alloc {
            return Err(FiraError::new(
                ErrorCode::Plugin,
                format!(
                    "WASM 插件 {} 必须导出 `lekis_alloc(i32) -> i32`",
                    manifest.id
                ),
            ));
        }

        let mut capabilities = Vec::new();
        for cap in ALL_CAPABILITIES {
            let name = capability_name(cap);
            let ok = matches!(
                module.get_export(name),
                Some(ExternType::Func(ft))
                    if ft.params() == [ValType::I32, ValType::I32]
                        && ft.results() == [ValType::I64]
            );
            if ok {
                capabilities.push(cap);
            }
        }

        let host = Arc::new(HostBridge::new(&manifest, permissions, transport));

        // 加载期验证所有导入均满足沙箱约束，拒绝依赖 WASI / 未知宿主函数的模块。
        let runtime = Self {
            manifest,
            engine,
            module,
            capabilities,
            host,
            call_timeout: DEFAULT_CALL_TIMEOUT,
            fuel_limit: DEFAULT_FUEL_LIMIT,
            memory_limit: MEMORY_LIMIT,
            gate: Arc::new(tokio::sync::Mutex::new(())),
        };
        runtime.verify_instantiation()?;
        Ok(runtime)
    }

    /// 调整单次调用超时。
    pub fn set_call_timeout(&mut self, timeout: Duration) {
        self.call_timeout = timeout;
    }

    /// 调整单次调用 fuel 配额（指令预算）。
    pub fn set_fuel_limit(&mut self, fuel: u64) {
        self.fuel_limit = fuel.max(1);
    }

    /// 调整线性内存硬上限（字节）。
    pub fn set_memory_limit(&mut self, bytes: usize) {
        self.memory_limit = bytes;
    }

    /// 导出插件私有存储快照（供上层持久化）。
    pub fn storage_snapshot(&self) -> Result<BTreeMap<String, String>> {
        self.host.storage_snapshot()
    }

    /// 恢复插件私有存储（沿用清单配额检查）。
    pub fn restore_storage(&self, entries: BTreeMap<String, String>) -> Result<()> {
        self.host.restore_storage(entries)
    }

    /// 更新当前界面的多语言翻译词典。
    pub fn set_translations(&self, values: BTreeMap<String, String>) -> Result<()> {
        self.host.set_translations(values)
    }

    /// 导出设置项快照。
    pub fn settings_snapshot(&self) -> Result<BTreeMap<String, serde_json::Value>> {
        self.host.settings_snapshot()
    }

    /// 恢复持久化设置项。
    pub fn restore_settings(&self, values: BTreeMap<String, serde_json::Value>) -> Result<()> {
        self.host.restore_settings(values)
    }

    /// 设置当前运行时语言环境。
    pub fn set_locale(&self, locale: &str) -> Result<()> {
        self.host.set_locale(locale)
    }

    /// 内部验证：只尝试用受限 `Linker` 与 `StoreLimits` 实例化一次（捕获缺失导入 / 超限内存）。
    fn verify_instantiation(&self) -> Result<()> {
        let mut store = self.new_store(self.call_timeout)?;
        let linker = build_linker(&self.engine);
        linker
            .instantiate_and_start(&mut store, &self.module)
            .map_err(|e| map_wasmi_error(&self.manifest.id, e))?;
        Ok(())
    }

    fn new_store(&self, timeout: Duration) -> Result<Store<WasmStoreState>> {
        let limits = StoreLimitsBuilder::new()
            .memory_size(self.memory_limit)
            .table_elements(MAX_TABLE_ELEMENTS)
            .instances(1)
            .memories(1)
            .tables(4)
            .trap_on_grow_failure(true)
            .build();
        let state = WasmStoreState {
            host: Arc::clone(&self.host),
            limits,
            deadline: Instant::now() + timeout,
        };
        let mut store = Store::new(&self.engine, state);
        store.limiter(|s| &mut s.limits);
        store.set_fuel(self.fuel_limit).map_err(|e| {
            FiraError::new(ErrorCode::Plugin, format!("初始化 WASM fuel 失败：{e}"))
        })?;
        Ok(store)
    }
}

#[async_trait]
impl PluginRuntime for WasmRuntime {
    fn manifest(&self) -> &PluginManifest {
        &self.manifest
    }

    fn capabilities(&self) -> &[Capability] {
        &self.capabilities
    }

    fn storage_snapshot(&self) -> Result<BTreeMap<String, String>> {
        self.host.storage_snapshot()
    }

    fn restore_storage(&self, entries: BTreeMap<String, String>) -> Result<()> {
        self.host.restore_storage(entries)
    }

    fn settings_snapshot(&self) -> Result<BTreeMap<String, serde_json::Value>> {
        self.host.settings_snapshot()
    }

    fn restore_settings(&self, values: BTreeMap<String, serde_json::Value>) -> Result<()> {
        self.host.restore_settings(values)
    }

    fn set_locale(&self, locale: &str) -> Result<()> {
        self.host.set_locale(locale)
    }

    fn set_translations(&self, values: BTreeMap<String, String>) -> Result<()> {
        self.host.set_translations(values)
    }

    async fn call(
        &self,
        capability: Capability,
        params: serde_json::Value,
    ) -> Result<serde_json::Value> {
        if !self.capabilities.contains(&capability) {
            return Err(FiraError::unsupported(format!(
                "插件 {} 未导出能力 {}",
                self.manifest.id,
                capability_name(capability)
            )));
        }
        let params_json = serde_json::to_string(&params)
            .map_err(|e| FiraError::invalid(format!("插件参数无法序列化：{e}")))?;
        if params_json.len() > MAX_IO_BYTES {
            return Err(FiraError::invalid("插件调用参数超过 8 MiB 上限"));
        }

        let _guard = self.gate.lock().await;
        let plugin_id = self.manifest.id.clone();
        let engine = self.engine.clone();
        let module = self.module.clone();
        let host = Arc::clone(&self.host);
        let fuel_limit = self.fuel_limit;
        let memory_limit = self.memory_limit;
        let timeout = self.call_timeout;
        let fn_name = capability_name(capability);

        let handle = tokio::task::spawn_blocking(move || {
            invoke_sync(
                &plugin_id,
                &engine,
                &module,
                host,
                fuel_limit,
                memory_limit,
                timeout,
                fn_name,
                &params_json,
            )
        });

        match tokio::time::timeout(timeout + Duration::from_secs(1), handle).await {
            Ok(Ok(result)) => result,
            Ok(Err(join_err)) => Err(FiraError::new(
                ErrorCode::Plugin,
                format!("WASM 插件工作线程异常：{join_err}"),
            )),
            Err(_) => Err(FiraError::new(
                ErrorCode::Plugin,
                format!(
                    "WASM 插件 {} 调用超时（{}s）",
                    self.manifest.id,
                    timeout.as_secs()
                ),
            )),
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn invoke_sync(
    plugin_id: &str,
    engine: &Engine,
    module: &Module,
    host: Arc<HostBridge>,
    fuel_limit: u64,
    memory_limit: usize,
    timeout: Duration,
    fn_name: &str,
    params_json: &str,
) -> Result<serde_json::Value> {
    let limits = StoreLimitsBuilder::new()
        .memory_size(memory_limit)
        .table_elements(MAX_TABLE_ELEMENTS)
        .instances(1)
        .memories(1)
        .tables(4)
        .trap_on_grow_failure(true)
        .build();
    let mut store = Store::new(
        engine,
        WasmStoreState {
            host,
            limits,
            deadline: Instant::now() + timeout,
        },
    );
    store.limiter(|s| &mut s.limits);
    store
        .set_fuel(fuel_limit)
        .map_err(|e| FiraError::new(ErrorCode::Plugin, format!("设置 WASM fuel 失败：{e}")))?;

    let linker = build_linker(engine);
    let instance = linker
        .instantiate_and_start(&mut store, module)
        .map_err(|e| map_wasmi_error(plugin_id, e))?;

    let memory = instance
        .get_memory(&store, "memory")
        .ok_or_else(|| FiraError::new(ErrorCode::Plugin, "WASM 模块缺少 `memory` 导出"))?;
    let alloc = instance
        .get_typed_func::<i32, i32>(&store, "lekis_alloc")
        .map_err(|e| map_wasmi_error(plugin_id, e))?;
    let dealloc = instance
        .get_typed_func::<(i32, i32), ()>(&store, "lekis_dealloc")
        .ok();
    let func = instance
        .get_typed_func::<(i32, i32), i64>(&store, fn_name)
        .map_err(|e| map_wasmi_error(plugin_id, e))?;

    let input_bytes = params_json.as_bytes();
    let in_len =
        i32::try_from(input_bytes.len()).map_err(|_| FiraError::invalid("插件输入长度溢出"))?;
    let in_ptr = if in_len > 0 {
        let ptr = alloc
            .call(&mut store, in_len)
            .map_err(|e| map_wasmi_error(plugin_id, e))?;
        let offset = u32::try_from(ptr)
            .map_err(|_| FiraError::new(ErrorCode::Plugin, "lekis_alloc 返回非法指针"))?
            as usize;
        memory
            .write(&mut store, offset, input_bytes)
            .map_err(|e| FiraError::new(ErrorCode::Plugin, format!("写入 WASM 内存失败：{e}")))?;
        ptr
    } else {
        0
    };

    let packed = func
        .call(&mut store, (in_ptr, in_len))
        .map_err(|e| map_wasmi_error(plugin_id, e))?;

    if in_len > 0 {
        if let Some(ref f) = dealloc {
            let _ = f.call(&mut store, (in_ptr, in_len));
        }
    }

    let (out_ptr, out_len) = unpack_ptr_len(packed);
    if out_len == 0 {
        return Ok(serde_json::Value::Null);
    }
    if out_len > MAX_IO_BYTES {
        return Err(FiraError::new(
            ErrorCode::Plugin,
            format!("WASM 插件 {} 返回结果超过 8 MiB 上限", plugin_id),
        ));
    }
    let mut output = vec![0u8; out_len];
    memory
        .read(&store, out_ptr, &mut output)
        .map_err(|e| FiraError::new(ErrorCode::Plugin, format!("读取 WASM 内存失败：{e}")))?;

    if let (Some(ref f), Ok(p), Ok(l)) = (dealloc, i32::try_from(out_ptr), i32::try_from(out_len)) {
        let _ = f.call(&mut store, (p, l));
    }

    let text = String::from_utf8(output).map_err(|e| {
        FiraError::new(
            ErrorCode::Plugin,
            format!("WASM 插件 {} 返回了非 UTF-8 数据：{e}", plugin_id),
        )
    })?;
    let value: serde_json::Value = serde_json::from_str(&text).map_err(|e| {
        FiraError::new(
            ErrorCode::Plugin,
            format!("WASM 插件 {} 返回了非法 JSON：{e}", plugin_id),
        )
    })?;

    if let Some(err_obj) = value
        .get("__lekis_error")
        .and_then(serde_json::Value::as_object)
    {
        let code_str = err_obj
            .get("code")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("");
        let message = err_obj
            .get("message")
            .and_then(serde_json::Value::as_str)
            .unwrap_or("plugin error");
        if let Some(pe) = plugin_error_from_code(code_str) {
            let mut le: FiraError = pe.into();
            if !message.is_empty() {
                le.message = message.to_string();
            }
            return Err(le);
        }
        return Err(FiraError::new(ErrorCode::Plugin, message.to_string()));
    }

    Ok(value)
}

fn pack_ptr_len(ptr: u32, len: u32) -> i64 {
    (((ptr as u64) << 32) | (len as u64)) as i64
}

fn unpack_ptr_len(packed: i64) -> (usize, usize) {
    let raw = packed as u64;
    let ptr = (raw >> 32) as u32 as usize;
    let len = (raw & 0xffff_ffff) as u32 as usize;
    (ptr, len)
}

fn read_guest_string(
    caller: &mut Caller<'_, WasmStoreState>,
    ptr: i32,
    len: i32,
) -> std::result::Result<String, wasmi::Error> {
    if len == 0 {
        return Ok(String::new());
    }
    let len_u =
        usize::try_from(len).map_err(|_| wasmi::Error::from(TrapCode::MemoryOutOfBounds))?;
    if len_u > MAX_IO_BYTES {
        return Err(wasmi::Error::from(TrapCode::MemoryOutOfBounds));
    }
    let ptr_u =
        u32::try_from(ptr).map_err(|_| wasmi::Error::from(TrapCode::MemoryOutOfBounds))? as usize;
    let mem = caller
        .get_export("memory")
        .and_then(Extern::into_memory)
        .ok_or_else(|| wasmi::Error::from(TrapCode::UnreachableCodeReached))?;
    let mut buf = vec![0u8; len_u];
    mem.read(&*caller, ptr_u, &mut buf)
        .map_err(|_| wasmi::Error::from(TrapCode::MemoryOutOfBounds))?;
    Ok(String::from_utf8_lossy(&buf).into_owned())
}

fn write_guest_bytes(
    caller: &mut Caller<'_, WasmStoreState>,
    bytes: &[u8],
) -> std::result::Result<i64, wasmi::Error> {
    if bytes.is_empty() {
        return Ok(0);
    }
    if bytes.len() > MAX_IO_BYTES {
        return Err(wasmi::Error::from(TrapCode::MemoryOutOfBounds));
    }
    let len_i32 =
        i32::try_from(bytes.len()).map_err(|_| wasmi::Error::from(TrapCode::MemoryOutOfBounds))?;
    let alloc = caller
        .get_export("lekis_alloc")
        .and_then(Extern::into_func)
        .ok_or_else(|| wasmi::Error::from(TrapCode::UnreachableCodeReached))?
        .typed::<i32, i32>(&*caller)?;
    let ptr = alloc.call(&mut *caller, len_i32)?;
    let ptr_u32 =
        u32::try_from(ptr).map_err(|_| wasmi::Error::from(TrapCode::MemoryOutOfBounds))?;
    let mem = caller
        .get_export("memory")
        .and_then(Extern::into_memory)
        .ok_or_else(|| wasmi::Error::from(TrapCode::UnreachableCodeReached))?;
    mem.write(&mut *caller, ptr_u32 as usize, bytes)
        .map_err(|_| wasmi::Error::from(TrapCode::MemoryOutOfBounds))?;
    Ok(pack_ptr_len(ptr_u32, bytes.len() as u32))
}

fn build_linker(engine: &Engine) -> Linker<WasmStoreState> {
    let mut linker = Linker::new(engine);

    let _ = linker.func_wrap(
        "lekis",
        "http_fetch",
        |mut caller: Caller<'_, WasmStoreState>,
         ptr: i32,
         len: i32|
         -> std::result::Result<i64, wasmi::Error> {
            caller.data().check_deadline()?;
            let spec = read_guest_string(&mut caller, ptr, len)?;
            let host = Arc::clone(&caller.data().host);
            let reply = match host.http_json(&spec) {
                Ok(json) => json,
                Err(err) => serde_json::json!({
                    "error": { "code": err.code, "message": err.message }
                })
                .to_string(),
            };
            write_guest_bytes(&mut caller, reply.as_bytes())
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "setting_get",
        |mut caller: Caller<'_, WasmStoreState>,
         ptr: i32,
         len: i32|
         -> std::result::Result<i64, wasmi::Error> {
            caller.data().check_deadline()?;
            let key = read_guest_string(&mut caller, ptr, len)?;
            let value = caller.data().host.setting_get(&key);
            match value {
                Some(json) => write_guest_bytes(&mut caller, json.as_bytes()),
                None => Ok(0),
            }
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "setting_set",
        |mut caller: Caller<'_, WasmStoreState>,
         k_ptr: i32,
         k_len: i32,
         v_ptr: i32,
         v_len: i32|
         -> std::result::Result<i32, wasmi::Error> {
            caller.data().check_deadline()?;
            let key = read_guest_string(&mut caller, k_ptr, k_len)?;
            let value = read_guest_string(&mut caller, v_ptr, v_len)?;
            Ok(if caller.data().host.setting_set(&key, &value).is_ok() {
                0
            } else {
                -1
            })
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "storage_get",
        |mut caller: Caller<'_, WasmStoreState>,
         ptr: i32,
         len: i32|
         -> std::result::Result<i64, wasmi::Error> {
            caller.data().check_deadline()?;
            let key = read_guest_string(&mut caller, ptr, len)?;
            let value = caller.data().host.storage_get(&key);
            match value {
                Some(v) => write_guest_bytes(&mut caller, v.as_bytes()),
                None => Ok(0),
            }
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "storage_set",
        |mut caller: Caller<'_, WasmStoreState>,
         k_ptr: i32,
         k_len: i32,
         v_ptr: i32,
         v_len: i32|
         -> std::result::Result<i32, wasmi::Error> {
            caller.data().check_deadline()?;
            let key = read_guest_string(&mut caller, k_ptr, k_len)?;
            let value = read_guest_string(&mut caller, v_ptr, v_len)?;
            Ok(if caller.data().host.storage_set(&key, &value).is_ok() {
                0
            } else {
                -1
            })
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "storage_del",
        |mut caller: Caller<'_, WasmStoreState>,
         ptr: i32,
         len: i32|
         -> std::result::Result<(), wasmi::Error> {
            caller.data().check_deadline()?;
            let key = read_guest_string(&mut caller, ptr, len)?;
            caller.data().host.storage_delete(&key);
            Ok(())
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "storage_keys",
        |mut caller: Caller<'_, WasmStoreState>| -> std::result::Result<i64, wasmi::Error> {
            caller.data().check_deadline()?;
            let keys = caller.data().host.storage_keys();
            write_guest_bytes(&mut caller, keys.as_bytes())
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "translate",
        |mut caller: Caller<'_, WasmStoreState>,
         ptr: i32,
         len: i32|
         -> std::result::Result<i64, wasmi::Error> {
            caller.data().check_deadline()?;
            let key = read_guest_string(&mut caller, ptr, len)?;
            let translated = caller.data().host.translate(&key);
            write_guest_bytes(&mut caller, translated.as_bytes())
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "app_info",
        |mut caller: Caller<'_, WasmStoreState>| -> std::result::Result<i64, wasmi::Error> {
            caller.data().check_deadline()?;
            let info = caller.data().host.app_info();
            write_guest_bytes(&mut caller, info.as_bytes())
        },
    );

    let _ = linker.func_wrap(
        "lekis",
        "log",
        |mut caller: Caller<'_, WasmStoreState>,
         level: i32,
         ptr: i32,
         len: i32|
         -> std::result::Result<(), wasmi::Error> {
            caller.data().check_deadline()?;
            let message = read_guest_string(&mut caller, ptr, len)?;
            let plugin_id = caller.data().host.plugin_id().to_string();
            match level {
                0 => tracing::debug!(target: "plugin::wasm", plugin = %plugin_id, "{message}"),
                1 => tracing::info!(target: "plugin::wasm", plugin = %plugin_id, "{message}"),
                2 => tracing::warn!(target: "plugin::wasm", plugin = %plugin_id, "{message}"),
                _ => tracing::error!(target: "plugin::wasm", plugin = %plugin_id, "{message}"),
            }
            Ok(())
        },
    );

    linker
}

fn map_wasmi_error(plugin_id: &str, err: wasmi::Error) -> FiraError {
    if err.as_trap_code() == Some(TrapCode::OutOfFuel) {
        return FiraError::new(
            ErrorCode::Plugin,
            format!("WASM 插件 {plugin_id} 超出指令配额或调用超时"),
        );
    }
    FiraError::new(
        ErrorCode::Plugin,
        format!("WASM 插件 {plugin_id} 执行失败：{err}"),
    )
}

#[cfg(test)]
#[allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]
mod tests {
    use super::*;
    use crate::js_host::{HostError, HttpRequest, HttpResponse};
    use serde_json::json;
    use std::sync::Mutex;

    fn test_manifest(network: &[&str]) -> PluginManifest {
        let net_json = serde_json::to_string(network).unwrap();
        let raw = format!(
            r#"{{
              "id": "dev.lekis.test.wasm",
              "name": "Test Wasm",
              "version": "1.0.0",
              "apiVersion": "1.2",
              "minAppVersion": "0.10.0",
              "runtime": "wasm",
              "entry": "plugin.wasm",
              "kinds": ["lyrics"],
              "permissions": {{ "network": {net_json}, "storageKb": 1 }}
            }}"#
        );
        PluginManifest::parse(&raw).unwrap()
    }

    struct MockTransport {
        seen: Mutex<Vec<String>>,
    }

    impl HttpTransport for MockTransport {
        fn fetch(&self, request: HttpRequest) -> std::result::Result<HttpResponse, HostError> {
            self.seen.lock().unwrap().push(request.url);
            Ok(HttpResponse {
                status: 200,
                headers: BTreeMap::new(),
                text: r#"{"ok":true}"#.into(),
                bytes: None,
            })
        }
    }

    #[tokio::test]
    async fn wasm_echo_and_cross_call_isolation() {
        // 全局变量 `$counter` 每次调用自增，由于每次调用重建 Store，返回值永远为 1（输入原样回传）。
        let wat_src = r#"
        (module
          (memory (export "memory") 1)
          (global $heap (mut i32) (i32.const 1024))
          (global $counter (mut i32) (i32.const 0))
          (func (export "lekis_alloc") (param $len i32) (result i32)
            (local $ptr i32)
            (local.set $ptr (global.get $heap))
            (global.set $heap (i32.add (local.get $ptr) (local.get $len)))
            (local.get $ptr))
          (func (export "lyrics") (param $ptr i32) (param $len i32) (result i64)
            (global.set $counter (i32.add (global.get $counter) (i32.const 1)))
            (if (i32.ne (global.get $counter) (i32.const 1))
              (then (unreachable)))
            (i64.or
              (i64.shl (i64.extend_i32_u (local.get $ptr)) (i64.const 32))
              (i64.extend_i32_u (local.get $len))))
        )"#;
        let bytes = wat::parse_str(wat_src).unwrap();
        let manifest = test_manifest(&[]);
        let perms = Permissions::new(&manifest.permissions, &[]);
        let rt = WasmRuntime::load(manifest, perms, &bytes).unwrap();
        assert_eq!(rt.capabilities(), &[Capability::Lyrics]);

        let first = rt
            .call(Capability::Lyrics, json!({"title": "Moon", "n": 1}))
            .await
            .unwrap();
        let second = rt
            .call(Capability::Lyrics, json!({"title": "Star", "n": 2}))
            .await
            .unwrap();
        assert_eq!(first, json!({"title": "Moon", "n": 1}));
        assert_eq!(second, json!({"title": "Star", "n": 2}));

        let missing = rt.call(Capability::Search, json!({})).await.unwrap_err();
        assert_eq!(missing.code, ErrorCode::Unsupported);
    }

    #[tokio::test]
    async fn wasm_host_http_enforces_network_permissions_and_storage_persists() {
        let wat_src = r#"
        (module
          (import "lekis" "http_fetch" (func $http (param i32 i32) (result i64)))
          (import "lekis" "storage_set" (func $sset (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (global $heap (mut i32) (i32.const 2048))
          (data (i32.const 0) "last")
          (data (i32.const 16) "saved-v1")
          (func (export "lekis_alloc") (param $len i32) (result i32)
            (local $ptr i32)
            (local.set $ptr (global.get $heap))
            (global.set $heap (i32.add (local.get $ptr) (local.get $len)))
            (local.get $ptr))
          (func (export "lyrics") (param $ptr i32) (param $len i32) (result i64)
            (drop (call $sset (i32.const 0) (i32.const 4) (i32.const 16) (i32.const 8)))
            (call $http (local.get $ptr) (local.get $len)))
        )"#;
        let bytes = wat::parse_str(wat_src).unwrap();
        let manifest = test_manifest(&["lrclib.net"]);
        let perms = Permissions::new(&manifest.permissions, &[]);
        let transport = Arc::new(MockTransport {
            seen: Mutex::new(Vec::new()),
        });
        let rt =
            WasmRuntime::load_with_transport(manifest, perms, &bytes, transport.clone()).unwrap();

        let ok = rt
            .call(
                Capability::Lyrics,
                json!({"url": "https://lrclib.net/api/get"}),
            )
            .await
            .unwrap();
        assert_eq!(ok["status"], 200);
        assert_eq!(transport.seen.lock().unwrap().len(), 1);
        assert_eq!(
            rt.storage_snapshot()
                .unwrap()
                .get("last")
                .map(String::as_str),
            Some("saved-v1")
        );

        let denied = rt
            .call(
                Capability::Lyrics,
                json!({"url": "https://evil.example.com/steal"}),
            )
            .await
            .unwrap();
        assert_eq!(denied["error"]["code"], "unsupported");
        assert_eq!(transport.seen.lock().unwrap().len(), 1);
    }

    #[tokio::test]
    async fn wasm_traps_on_fuel_exhaustion_and_rejects_invalid_modules() {
        let bad = WasmRuntime::load(
            test_manifest(&[]),
            Permissions::new(&test_manifest(&[]).permissions, &[]),
            b"not-a-wasm-binary",
        );
        assert!(bad.is_err());

        // 拒绝依赖未知宿主（例如 WASI）的模块。
        let wasi_wat = r#"
        (module
          (import "wasi_snapshot_preview1" "fd_write" (func (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (func (export "lekis_alloc") (param i32) (result i32) (i32.const 0))
        )"#;
        let wasi_bytes = wat::parse_str(wasi_wat).unwrap();
        let m = test_manifest(&[]);
        assert!(WasmRuntime::load(
            m.clone(),
            Permissions::new(&m.permissions, &[]),
            &wasi_bytes
        )
        .is_err());

        // 死循环必须命中 OutOfFuel 超时错误。
        let loop_wat = r#"
        (module
          (memory (export "memory") 1)
          (func (export "lekis_alloc") (param i32) (result i32) (i32.const 64))
          (func (export "lyrics") (param i32 i32) (result i64)
            (loop $l (br $l))
            (i64.const 0))
        )"#;
        let loop_bytes = wat::parse_str(loop_wat).unwrap();
        let mut rt = WasmRuntime::load(
            m.clone(),
            Permissions::new(&m.permissions, &[]),
            &loop_bytes,
        )
        .unwrap();
        rt.set_fuel_limit(10_000);
        let err = rt.call(Capability::Lyrics, json!({})).await.unwrap_err();
        assert_eq!(err.code, ErrorCode::Plugin);
        assert!(err.message.contains("配额"));
    }

    #[tokio::test]
    async fn wasm_maps_structured_error_envelope_and_enforces_memory_limit() {
        let err_json = r#"{"__lekis_error":{"code":"signIn","message":"login required"}}"#;
        let wat_src = format!(
            r#"
        (module
          (memory (export "memory") 1)
          (data (i32.const 128) "{}")
          (func (export "lekis_alloc") (param i32) (result i32) (i32.const 512))
          (func (export "lyrics") (param i32 i32) (result i64)
            (i64.or
              (i64.shl (i64.const 128) (i64.const 32))
              (i64.const {})))
        )"#,
            err_json.replace('"', "\\\""),
            err_json.len()
        );
        let bytes = wat::parse_str(&wat_src).unwrap();
        let m = test_manifest(&[]);
        let rt =
            WasmRuntime::load(m.clone(), Permissions::new(&m.permissions, &[]), &bytes).unwrap();
        let err = rt.call(Capability::Lyrics, json!({})).await.unwrap_err();
        assert_eq!(err.code, ErrorCode::Auth);
        assert_eq!(err.message, "login required");

        // 超过内存硬上限的 memory.grow 必须 trap。
        let mem_wat = r#"
        (module
          (memory (export "memory") 1)
          (func (export "lekis_alloc") (param i32) (result i32) (i32.const 64))
          (func (export "lyrics") (param i32 i32) (result i64)
            (drop (memory.grow (i32.const 8)))
            (i64.const 0))
        )"#;
        let mem_bytes = wat::parse_str(mem_wat).unwrap();
        let mut mem_rt =
            WasmRuntime::load(m.clone(), Permissions::new(&m.permissions, &[]), &mem_bytes)
                .unwrap();
        mem_rt.set_memory_limit(128 * 1024); // 2 pages
        let mem_err = mem_rt
            .call(Capability::Lyrics, json!({}))
            .await
            .unwrap_err();
        assert_eq!(mem_err.code, ErrorCode::Plugin);
    }
}
