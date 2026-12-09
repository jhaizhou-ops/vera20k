//! HarmonyOS NEXT entry point for the VERA20k client.
//!
//! The ArkTS `EntryAbility` (ohos/app) extends `NativeAbility` from
//! `@ohos-rs/ability` and names this library. openharmony-ability then calls
//! [`openharmony_app`] on the UI thread once; the winit OpenHarmony backend
//! drives the engine's `ApplicationHandler` from Ability callbacks, so nothing
//! here may block.
#![cfg(target_env = "ohos")]

mod import;
mod touch_hud;

use openharmony_ability::OpenHarmonyApp;
use openharmony_ability_derive::ability;
use winit::platform::ohos::EventLoopBuilderExtOpenHarmony;

/// Sends `log` records to hilog (domain 0x5241, tag "VERA20k"), alongside the
/// engine's own log file under the app's files folder.
struct HiLogger;

impl log::Log for HiLogger {
    fn enabled(&self, metadata: &log::Metadata) -> bool {
        metadata.level() <= log::Level::Info
    }

    fn log(&self, record: &log::Record) {
        if !self.enabled(record.metadata()) {
            return;
        }
        let line = format!("[{}] {}", record.target(), record.args());
        match record.level() {
            log::Level::Error => ohos_hilog_binding::hilog_error!(line.as_str()),
            log::Level::Warn => ohos_hilog_binding::hilog_warn!(line.as_str()),
            _ => ohos_hilog_binding::hilog_info!(line.as_str()),
        }
    }

    fn flush(&self) {}
}

/// The app's sandboxed files folder (`context.filesDir`):
/// `/data/storage/el2/base/files` on every HarmonyOS device type.
const FILES_DIR: &str = "/data/storage/el2/base/files";

#[ability]
fn openharmony_app(app: OpenHarmonyApp) {
    // winit keeps process-wide state, so a second Ability start in a process
    // whose game has quit cannot build another loop; returning would leave
    // the new page black. End the process, as Android does, so the next tap
    // is a cold start.
    static CLAIMED: std::sync::OnceLock<()> = std::sync::OnceLock::new();
    if CLAIMED.set(()).is_err() {
        ohos_hilog_binding::hilog_warn!("VERA20k: Ability started again in a live process; exiting");
        std::process::exit(0);
    }

    let data_dir = std::path::PathBuf::from(FILES_DIR);
    if let Err(error) = vera20k::entry::adopt_android_data_dir(&data_dir) {
        ohos_hilog_binding::hilog_error!(format!("cannot use the app files folder: {error:#}").as_str());
    }
    let log_path = vera20k::entry::init_logging();
    if log_path.is_none() {
        let _ = log::set_logger(&HiLogger);
        log::set_max_level(log::LevelFilter::Info);
    }
    vera20k::entry::log_banner(log_path.as_deref());
    ohos_hilog_binding::hilog_info!(format!("VERA20k starting, log file {log_path:?}").as_str());

    let back_app = app.clone();
    let event_loop: winit::event_loop::EventLoop<()> =
        match winit::event_loop::EventLoop::builder().with_openharmony_app(app).build() {
            Ok(event_loop) => event_loop,
            Err(error) => {
                log::error!("cannot create the OpenHarmony event loop: {error}");
                return;
            }
        };

    // The system back gesture (phones, tablets) and a BACK key: the game
    // answers it everywhere, as on Android — Escape in a match, the page's own
    // Back in the menus, Exit's confirmation on the main menu — so the Ability
    // never closes on its own. The proxy wakes an idle shell to answer it.
    touch_hud::set_wake(event_loop.create_proxy());
    import::install();
    touch_hud::install_display_insets();
    let back_wake = event_loop.create_proxy();
    back_app.on_back_press_intercept(move || {
        let taken = vera20k::app::android_back::press();
        if taken {
            let _ = back_wake.send_event(());
        }
        taken
    });

    let launch_mode = vera20k::app::frontend::launch::AppLaunchMode::Interactive(
        vera20k::app::frontend::startup_options::RetailStartupOptions::default(),
    );
    // Returns as soon as the Ability's callbacks are wired: the App lives on
    // in them (see `entry::run_with`).
    if let Err(error) = vera20k::entry::run_with_loop(launch_mode, false, event_loop) {
        log::error!("VERA20k stopped: {error:#}");
    }
}
