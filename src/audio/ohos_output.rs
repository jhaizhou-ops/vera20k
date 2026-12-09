//! HarmonyOS audio output: one OHAudio renderer fed from one rodio mixer that
//! the music and SFX players share, as the browser output does
//! (`web_output.rs`).
//!
//! CPAL has no HarmonyOS host (the target reports `target_os = "linux"` and
//! would pick ALSA, which the system does not ship), so the renderer's
//! write-data callback pulls the mixer directly. OHAudio calls it on its own
//! audio thread; `MixerSource` is `Send`, so the mixer runs there under one
//! lock, and players connect to it from the game thread as on every other
//! platform.

use std::ffi::{c_int, c_void};
use std::num::NonZero;
use std::sync::{Mutex, OnceLock};

use rodio::mixer::{Mixer, MixerSource};

/// The renderer's rate and layout; rodio converts every player to them.
const SAMPLE_RATE: u32 = 48_000;
const CHANNELS: u16 = 2;

// OHAudio (`libohaudio.so`, API 12+): only the calls this output makes.
// Values from `ohaudio/native_audiostream_base.h`.
const AUDIOSTREAM_SUCCESS: c_int = 0;
const AUDIOSTREAM_TYPE_RENDERER: c_int = 1;
const AUDIOSTREAM_SAMPLE_S16LE: c_int = 1;
const AUDIOSTREAM_ENCODING_TYPE_RAW: c_int = 0;
const AUDIOSTREAM_USAGE_GAME: c_int = 11;
const AUDIO_DATA_CALLBACK_RESULT_VALID: c_int = 0;

#[repr(C)]
struct OhAudioStreamBuilder {
    _private: [u8; 0],
}
#[repr(C)]
struct OhAudioRenderer {
    _private: [u8; 0],
}

type WriteDataCallback = unsafe extern "C" fn(
    renderer: *mut OhAudioRenderer,
    user_data: *mut c_void,
    audio_data: *mut c_void,
    audio_data_size: i32,
) -> c_int;

#[link(name = "ohaudio")]
unsafe extern "C" {
    fn OH_AudioStreamBuilder_Create(builder: *mut *mut OhAudioStreamBuilder, kind: c_int) -> c_int;
    fn OH_AudioStreamBuilder_Destroy(builder: *mut OhAudioStreamBuilder) -> c_int;
    fn OH_AudioStreamBuilder_SetSamplingRate(builder: *mut OhAudioStreamBuilder, rate: i32) -> c_int;
    fn OH_AudioStreamBuilder_SetChannelCount(builder: *mut OhAudioStreamBuilder, count: i32) -> c_int;
    fn OH_AudioStreamBuilder_SetSampleFormat(builder: *mut OhAudioStreamBuilder, format: c_int) -> c_int;
    fn OH_AudioStreamBuilder_SetEncodingType(builder: *mut OhAudioStreamBuilder, kind: c_int) -> c_int;
    fn OH_AudioStreamBuilder_SetRendererInfo(builder: *mut OhAudioStreamBuilder, usage: c_int) -> c_int;
    fn OH_AudioStreamBuilder_SetRendererWriteDataCallback(
        builder: *mut OhAudioStreamBuilder,
        callback: WriteDataCallback,
        user_data: *mut c_void,
    ) -> c_int;
    fn OH_AudioStreamBuilder_GenerateRenderer(
        builder: *mut OhAudioStreamBuilder,
        renderer: *mut *mut OhAudioRenderer,
    ) -> c_int;
    fn OH_AudioRenderer_Start(renderer: *mut OhAudioRenderer) -> c_int;
}

/// The process-wide output: the mixer handle players connect to and the
/// source the audio thread drains. The renderer lives for the process.
struct OhosOutput {
    mixer: Mixer,
    source: Mutex<MixerSource>,
}

static OUTPUT: OnceLock<Result<OhosOutput, String>> = OnceLock::new();

/// Handle to the shared HarmonyOS output. The output lives for the process,
/// so dropping a handle does not stop playback.
pub struct OhosAudioSink {
    mixer: Mixer,
}

impl OhosAudioSink {
    /// Open the shared output on first use.
    pub fn open() -> Result<Self, String> {
        match OUTPUT.get_or_init(start_output) {
            Ok(output) => {
                ensure_started();
                Ok(Self {
                    mixer: output.mixer.clone(),
                })
            }
            Err(error) => Err(error.clone()),
        }
    }

    pub fn mixer(&self) -> &Mixer {
        &self.mixer
    }
}

fn check(call: &str, result: c_int) -> Result<(), String> {
    if result == AUDIOSTREAM_SUCCESS {
        Ok(())
    } else {
        Err(format!("{call} failed with OHAudio result {result}"))
    }
}

fn start_output() -> Result<OhosOutput, String> {
    let (mixer, source) = rodio::mixer::mixer(
        NonZero::new(CHANNELS).expect("two channels"),
        NonZero::new(SAMPLE_RATE).expect("a sample rate"),
    );
    let output = OhosOutput {
        mixer,
        source: Mutex::new(source),
    };
    // The renderer is created after OUTPUT holds the output, so the callback
    // only ever sees a published value; it is started from `open` below.
    Ok(output)
}

/// Create and start the renderer. Called once, after OUTPUT is published.
fn start_renderer() -> Result<(), String> {
    let mut builder: *mut OhAudioStreamBuilder = std::ptr::null_mut();
    // SAFETY: OHAudio's documented builder sequence; `builder` is written by
    // Create and destroyed once below, and the callback's user data is unused
    // (the callback reads the process-wide OUTPUT).
    unsafe {
        check(
            "OH_AudioStreamBuilder_Create",
            OH_AudioStreamBuilder_Create(&mut builder, AUDIOSTREAM_TYPE_RENDERER),
        )?;
        let result = (|| {
            check(
                "SetSamplingRate",
                OH_AudioStreamBuilder_SetSamplingRate(builder, SAMPLE_RATE as i32),
            )?;
            check(
                "SetChannelCount",
                OH_AudioStreamBuilder_SetChannelCount(builder, i32::from(CHANNELS)),
            )?;
            check(
                "SetSampleFormat",
                OH_AudioStreamBuilder_SetSampleFormat(builder, AUDIOSTREAM_SAMPLE_S16LE),
            )?;
            check(
                "SetEncodingType",
                OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW),
            )?;
            check(
                "SetRendererInfo",
                OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_GAME),
            )?;
            check(
                "SetRendererWriteDataCallback",
                OH_AudioStreamBuilder_SetRendererWriteDataCallback(
                    builder,
                    write_data,
                    std::ptr::null_mut(),
                ),
            )?;
            let mut renderer: *mut OhAudioRenderer = std::ptr::null_mut();
            check(
                "GenerateRenderer",
                OH_AudioStreamBuilder_GenerateRenderer(builder, &mut renderer),
            )?;
            check("OH_AudioRenderer_Start", OH_AudioRenderer_Start(renderer))
        })();
        OH_AudioStreamBuilder_Destroy(builder);
        result
    }
}

/// OHAudio's write-data callback, on the system's audio thread: fill
/// `audio_data` with interleaved S16LE stereo from the mixer.
unsafe extern "C" fn write_data(
    _renderer: *mut OhAudioRenderer,
    _user_data: *mut c_void,
    audio_data: *mut c_void,
    audio_data_size: i32,
) -> c_int {
    let samples = usize::try_from(audio_data_size).unwrap_or(0) / 2;
    if audio_data.is_null() || samples == 0 {
        return AUDIO_DATA_CALLBACK_RESULT_VALID;
    }
    // SAFETY: OHAudio hands a writable buffer of `audio_data_size` bytes,
    // aligned for the S16LE format this renderer was created with.
    let out = unsafe { std::slice::from_raw_parts_mut(audio_data.cast::<i16>(), samples) };
    match OUTPUT.get() {
        Some(Ok(output)) => {
            let mut source = output.source.lock().unwrap_or_else(|e| e.into_inner());
            for sample in out.iter_mut() {
                let value = source.next().unwrap_or(0.0).clamp(-1.0, 1.0);
                *sample = (value * f32::from(i16::MAX)) as i16;
            }
        }
        _ => out.fill(0),
    }
    AUDIO_DATA_CALLBACK_RESULT_VALID
}

/// Start the renderer once the output is published. `open` calls it.
fn ensure_started() {
    static STARTED: OnceLock<()> = OnceLock::new();
    STARTED.get_or_init(|| {
        if let Err(error) = start_renderer() {
            log::error!("HarmonyOS audio output did not start: {error}");
        } else {
            log::info!("HarmonyOS audio output started ({SAMPLE_RATE} Hz stereo S16LE)");
        }
    });
}
