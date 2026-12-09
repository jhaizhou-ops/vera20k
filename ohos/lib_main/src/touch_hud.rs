//! The touch overlay's NAPI side, as `android/lib_main/src/touch_hud.rs` is
//! its JNI side: the ArkTS overlay (`ohos/app/.../hud/TouchHud.ets`) reads
//! the engine's published state, queues its buttons and asks for cameos.
//! ArkTS calls these on the UI thread, which also runs the winit loop.

use std::sync::OnceLock;

use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::Uint8Array;
use vera20k::touch_hud::{self, Picture};

/// Wakes an idle event loop so a queued button is applied at once.
static WAKE: OnceLock<winit::event_loop::EventLoopProxy<()>> = OnceLock::new();

pub(crate) fn set_wake(proxy: winit::event_loop::EventLoopProxy<()>) {
    let _ = WAKE.set(proxy);
}

/// The overlay is mounted: the engine publishes for it from now on.
#[napi]
pub fn hud_ready() {
    touch_hud::set_active(true);
}

/// The overlay was taken down (the page left).
#[napi]
pub fn hud_detach() {
    touch_hud::set_active(false);
}

/// The last published state, as the `touch_hud` protocol's JSON; empty while
/// none is published.
#[napi]
pub fn hud_state() -> String {
    touch_hud::state()
}

/// Queue one overlay command (`{"c": ...}`).
#[napi]
pub fn hud_command(json: String) {
    if touch_hud::queue(json)
        && let Some(proxy) = WAKE.get()
    {
        let _ = proxy.send_event(());
    }
}

/// A cameo: `null` while it is being drawn, an empty array when there is
/// none, else 8 bytes of little-endian width and height and then RGBA rows.
#[napi]
pub fn hud_picture(id: String) -> Option<Uint8Array> {
    let bytes = match touch_hud::picture(id, |width, height, rgba| {
        let mut data = Vec::with_capacity(8 + rgba.len());
        data.extend(width.to_le_bytes());
        data.extend(height.to_le_bytes());
        data.extend_from_slice(rgba);
        data
    }) {
        Picture::Pending => return None,
        Picture::Missing => Vec::new(),
        Picture::Ready(bytes) => bytes,
    };
    Some(Uint8Array::new(bytes))
}

/// The screen's top-left cutout and corner, in screen pixels, as the page
/// measures them (`util::display_insets`): the message lane moves in by them.
static INSET_LEFT: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);
static INSET_TOP: std::sync::atomic::AtomicI32 = std::sync::atomic::AtomicI32::new(0);

pub(crate) fn install_display_insets() {
    vera20k::util::display_insets::install(vera20k::util::display_insets::Hooks {
        insets: || vera20k::util::display_insets::Insets {
            left: INSET_LEFT.load(std::sync::atomic::Ordering::Relaxed),
            top: INSET_TOP.load(std::sync::atomic::Ordering::Relaxed),
        },
    });
}

#[napi]
pub fn set_display_insets(left: i32, top: i32) {
    INSET_LEFT.store(left.max(0), std::sync::atomic::Ordering::Relaxed);
    INSET_TOP.store(top.max(0), std::sync::atomic::Ordering::Relaxed);
}
