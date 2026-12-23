// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//! Android JNI bootstrap: registers `JavaVM` and `Context` with `ndk-context`,
//! initializes `android_logger`, and caches a global class reference to
//! `dev.fira.fira_player.CredentialCipher` for background Rust threads.

use jni_sys::{jclass, jobject, JNIEnv, JavaVM, JNI_OK};
use std::ffi::c_void;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Once;

static INIT: Once = Once::new();

/// Global JNI reference to `dev.fira.fira_player.CredentialCipher`.
///
/// Rust credential sealing/unsealing runs on background worker threads where
/// `FindClass` uses the system classloader and cannot see app classes, so the
/// class reference is cached once on the Android main thread during startup.
static CREDENTIAL_CIPHER_CLASS: AtomicUsize = AtomicUsize::new(0);

/// Return the cached global `jclass` for `dev.fira.fira_player.CredentialCipher`
/// (or `None` if `initRustAndroidContext` has not run yet).
pub(crate) fn credential_cipher_class() -> Option<jclass> {
    let raw = CREDENTIAL_CIPHER_CLASS.load(Ordering::Relaxed);
    (raw != 0).then_some(raw as jclass)
}

/// Kotlin JNI entry point: `external fun initRustAndroidContext(context: Context)`
/// declared on `dev.fira.fira_player.MainActivity`.
///
/// Note: per the JNI specification, the underscore in `fira_player` is mangled as `_1`.
///
/// # Safety
/// Must only be invoked by the JVM via JNI with valid `env` and `context` pointers.
#[no_mangle]
pub unsafe extern "system" fn Java_dev_fira_fira_1player_MainActivity_initRustAndroidContext(
    env: *mut JNIEnv,
    _class: jclass,
    context: jobject,
) {
    INIT.call_once(|| {
        android_logger::init_once(
            android_logger::Config::default()
                .with_max_level(log::LevelFilter::Info)
                .with_tag("fira_bridge"),
        );

        // SAFETY: `env` and `context` are valid JNI pointers for the duration of this call.
        unsafe {
            if env.is_null() || (*env).is_null() {
                return;
            }
            let fns = &**env;
            let mut vm: *mut JavaVM = std::ptr::null_mut();
            let (Some(get_vm), Some(new_global)) = (fns.GetJavaVM, fns.NewGlobalRef) else {
                return;
            };
            if get_vm(env, &mut vm) != JNI_OK || vm.is_null() {
                return;
            }
            // Intentionally leaked global ref: `ndk-context` expects Context to live for the process.
            let global = new_global(env, context);
            if global.is_null() {
                return;
            }
            ndk_context::initialize_android_context(vm as *mut c_void, global as *mut c_void);
            cache_class(
                env,
                fns,
                b"dev/fira/fira_player/CredentialCipher\0",
                &CREDENTIAL_CIPHER_CLASS,
            );
        }
    });
}

/// Cache a global reference to an application class on the Java main thread.
///
/// # Safety
/// `env` must be a valid `JNIEnv*` on the Java thread, `fns` must belong to `env`,
/// and `name` must be NUL-terminated.
unsafe fn cache_class(
    env: *mut JNIEnv,
    fns: &jni_sys::JNINativeInterface_,
    name: &[u8],
    slot: &AtomicUsize,
) {
    let (
        Some(find_class),
        Some(new_global),
        Some(delete_local_ref),
        Some(exception_check),
        Some(exception_clear),
    ) = (
        fns.FindClass,
        fns.NewGlobalRef,
        fns.DeleteLocalRef,
        fns.ExceptionCheck,
        fns.ExceptionClear,
    )
    else {
        return;
    };

    // SAFETY: Caller upholds JNI thread & NUL-termination invariants.
    unsafe {
        let local = find_class(env, name.as_ptr().cast());
        if local.is_null() {
            if exception_check(env) != 0 {
                exception_clear(env);
            }
            return;
        }
        let global = new_global(env, local);
        delete_local_ref(env, local);
        if exception_check(env) != 0 {
            exception_clear(env);
            return;
        }
        if !global.is_null() {
            slot.store(global as usize, Ordering::Relaxed);
        }
    }
}
