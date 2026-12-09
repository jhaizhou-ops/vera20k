//! Sound and music playback via rodio.
//!
//! Handles game audio: sound effects (weapon fire, unit responses, explosions)
//! and background music (theme.mix tracks). Audio files use Westwood's custom
//! IMA ADPCM format (.aud) and are stored in .mix archives.
//!
//! ## Dependency rules
//! - audio/ depends on: assets/ (decodes .aud files), sim/ (triggers on game events)
//! - audio/ does NOT depend on: render/, ui/, net/

pub mod arbiter;
pub(crate) mod custom_music;
pub mod events;
pub mod movie_stream;
pub mod music;
#[cfg(not(own_audio_output))]
pub(crate) mod output_health;
pub mod sfx;
pub(crate) mod theme;
pub mod voice_queue;
pub mod vox;
#[cfg(all(feature = "wasm", target_arch = "wasm32", target_os = "unknown"))]
pub mod web_output;
#[cfg(target_env = "ohos")]
pub mod ohos_output;

/// The output a platform without a CPAL host plays through
/// (`cfg(own_audio_output)`, set by build.rs): the browser's AudioWorklet or
/// HarmonyOS's OHAudio renderer. Both expose one rodio mixer.
#[cfg(own_audio_output)]
pub mod own_output {
    #[cfg(all(feature = "wasm", target_arch = "wasm32", target_os = "unknown"))]
    pub use super::web_output::WebAudioSink as OwnSink;
    #[cfg(target_env = "ohos")]
    pub use super::ohos_output::OhosAudioSink as OwnSink;
}
