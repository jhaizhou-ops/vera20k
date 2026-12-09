//! Game-file import on HarmonyOS: the startup card's "Import game files"
//! (`ui::asset_import`), as Android's `AssetImportJob.kt` does it.
//!
//! The engine asks for a picker through `util::folder_picker`; the ArkTS page
//! polls [`picker_request`], opens the system `DocumentViewPicker` and answers
//! through [`picker_result`] with the picked folder's or ZIP's path, which the
//! picker grants this process read access to. The copy then runs here on its
//! own thread: into a staging folder, renamed into an installation, and only
//! then made visible by atomically replacing `config.toml`, so a failed or
//! cancelled import leaves a working installation alone.

use std::fs;
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

use napi_derive_ohos::napi;
use vera20k::util::folder_picker::{self, Hooks};
use vera20k::util::import_status::{self, ImportEvent};

/// What the engine opens directly; a folder without these is not RA2 / YR.
const REQUIRED_ARCHIVES: [&str; 2] = ["ra2md.mix", "ra2.mix"];
/// A folder an import is still filling.
const STAGING_PREFIX: &str = "ra2-staging-";
/// A published installation; config.toml names one of these.
const INSTALLED_PREFIX: &str = "ra2-import-";
/// The free space a retail installation needs.
const REQUIRED_BYTES: u64 = 1700 << 20;
/// Progress is reported in steps: the card only draws text.
const PROGRESS_STEP_BYTES: u64 = 16 << 20;

const NONE: u32 = 0;
const FOLDER: u32 = 1;
const ZIP: u32 = 2;

/// The picker the page should open next ([`picker_request`] takes it).
static REQUEST: AtomicU32 = AtomicU32::new(NONE);
/// What the open picker picks, for [`picker_result`].
static PICKING: AtomicU32 = AtomicU32::new(NONE);
static RUNNING: AtomicBool = AtomicBool::new(false);
static CANCEL: AtomicBool = AtomicBool::new(false);
/// Set once config.toml names the new copy: too late to cancel.
static PUBLISHED: AtomicBool = AtomicBool::new(false);

pub(crate) fn install() {
    folder_picker::install(Hooks {
        folder: || request(FOLDER),
        zip: || request(ZIP),
        cancel,
    });
}

fn request(kind: u32) -> bool {
    if RUNNING.load(Ordering::SeqCst) {
        return false;
    }
    REQUEST.store(kind, Ordering::SeqCst);
    true
}

/// Held while cancel decides and while the import commits to publishing, so a
/// cancel the card accepted is never followed by a published import.
static COMMIT: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn cancel() -> bool {
    let _commit = COMMIT.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    if !RUNNING.load(Ordering::SeqCst) || PUBLISHED.load(Ordering::SeqCst) {
        return false;
    }
    CANCEL.store(true, Ordering::SeqCst);
    true
}

/// The picker the page should open now: 0 none, 1 a folder, 2 a ZIP file.
#[napi]
pub fn picker_request() -> u32 {
    let kind = REQUEST.swap(NONE, Ordering::SeqCst);
    if kind != NONE {
        PICKING.store(kind, Ordering::SeqCst);
    }
    kind
}

/// The picker's answer: the picked folder's or ZIP's path, or an empty string
/// when the player cancelled (or the picker could not open).
#[napi]
pub fn picker_result(path: String) {
    let kind = PICKING.swap(NONE, Ordering::SeqCst);
    let picked = Some(path).filter(|path| !path.is_empty());
    match &picked {
        Some(path) if !RUNNING.swap(true, Ordering::SeqCst) => {
            log::info!("asset import: picked {path}");
            CANCEL.store(false, Ordering::SeqCst);
            PUBLISHED.store(false, Ordering::SeqCst);
            // The card switches to its copying step before the first progress.
            import_status::note(ImportEvent::Started);
            let source = PathBuf::from(path);
            let spawned = std::thread::Builder::new()
                .name("asset-import".into())
                .spawn(move || {
                    let event = match run(&source, kind == ZIP) {
                        Ok(game) => {
                            log::info!("asset import: copied into {}; config.toml written", game.display());
                            ImportEvent::Done(game.display().to_string())
                        }
                        Err(Stop::Cancelled) => ImportEvent::Cancelled,
                        Err(Stop::Failed(reason)) => {
                            log::error!("asset import: {reason}");
                            ImportEvent::Failed(reason)
                        }
                    };
                    import_status::note(event);
                    RUNNING.store(false, Ordering::SeqCst);
                });
            if let Err(error) = spawned {
                RUNNING.store(false, Ordering::SeqCst);
                import_status::note(ImportEvent::Failed(format!("Could not start the copy: {error}")));
            }
        }
        Some(_) => log::warn!("asset import: a copy is already running"),
        None => log::info!("asset import: picker cancelled"),
    }
    folder_picker::deliver(picked);
}

enum Stop {
    Cancelled,
    Failed(String),
}

impl From<io::Error> for Stop {
    fn from(error: io::Error) -> Self {
        Stop::Failed(error.to_string())
    }
}

fn check_cancelled() -> Result<(), Stop> {
    if CANCEL.load(Ordering::SeqCst) { Err(Stop::Cancelled) } else { Ok(()) }
}

fn failed(reason: impl Into<String>) -> Stop {
    Stop::Failed(reason.into())
}

struct Progress {
    copied: u64,
    reported: u64,
}

impl Progress {
    fn add(&mut self, bytes: u64) {
        self.copied += bytes;
        if self.copied - self.reported >= PROGRESS_STEP_BYTES {
            self.reported = self.copied;
            import_status::note(ImportEvent::Progress(self.copied));
        }
    }
}

fn run(source: &Path, zip: bool) -> Result<PathBuf, Stop> {
    let files = vera20k::util::platform_dir::get()
        .ok_or_else(|| failed("The app data directory is unavailable"))?
        .to_path_buf();
    remove_abandoned(&files);
    let free = free_bytes(&files);
    if free < REQUIRED_BYTES {
        return Err(failed(format!(
            "not enough free space: {} MB free, {} MB needed",
            free >> 20,
            REQUIRED_BYTES >> 20
        )));
    }
    if !zip {
        // Refuse a folder that is not an installation before copying anything.
        let missing = missing_archives(&names_in(source)?);
        if !missing.is_empty() {
            return Err(failed(format!("that folder has no {}", missing.join(" or "))));
        }
    }
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0);
    let staging = files.join(format!("{STAGING_PREFIX}{stamp}"));
    fs::create_dir(&staging)?;
    let mut current = staging.clone();
    let result = (|| {
        let mut progress = Progress { copied: 0, reported: 0 };
        let game = if zip {
            unzip(source, &staging, &mut progress)?;
            game_folder(&staging)?
        } else {
            copy_tree(source, &staging, &mut progress)?;
            staging.clone()
        };
        check_cancelled()?;
        let installed = files.join(format!("{INSTALLED_PREFIX}{stamp}"));
        fs::rename(&staging, &installed)?;
        current = installed.clone();
        let relative = game.strip_prefix(&staging).map_err(|_| failed("the copy named a folder outside the import"))?;
        let installed_game = installed.join(relative);
        publish_config(&files, &installed_game)?;
        Ok(installed_game)
    })();
    if result.is_err() {
        let _ = fs::remove_dir_all(&current);
    }
    result
}

/// Point config.toml at the new installation, atomically.
fn publish_config(files: &Path, game: &Path) -> Result<(), Stop> {
    let config = files.join("config.toml");
    let previous = match fs::read_to_string(&config) {
        Ok(contents) => contents,
        Err(error) if error.kind() == io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(error.into()),
    };
    let contents = vera20k::util::config::set_paths_key(&previous, "ra2_dir", &game.display().to_string());
    let temporary = files.join(".config-import.tmp");
    {
        let mut out = fs::File::create(&temporary)?;
        out.write_all(contents.as_bytes())?;
        out.sync_all()?;
    }
    let _commit = COMMIT.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    check_cancelled().inspect_err(|_| {
        let _ = fs::remove_file(&temporary);
    })?;
    PUBLISHED.store(true, Ordering::SeqCst);
    fs::rename(&temporary, &config)?;
    Ok(())
}

/// Staging folders an import the process died in left behind.
fn remove_abandoned(files: &Path) {
    let Ok(entries) = fs::read_dir(files) else {
        return;
    };
    for entry in entries.flatten() {
        if entry.file_name().to_string_lossy().starts_with(STAGING_PREFIX) && entry.path().is_dir() {
            let _ = fs::remove_dir_all(entry.path());
        }
    }
}

fn free_bytes(path: &Path) -> u64 {
    let Ok(c_path) = std::ffi::CString::new(path.as_os_str().as_encoded_bytes()) else {
        return u64::MAX;
    };
    let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
    // SAFETY: `c_path` is a valid C string and `stat` a writable statvfs.
    if unsafe { libc::statvfs(c_path.as_ptr(), &mut stat) } != 0 {
        return u64::MAX;
    }
    (stat.f_bavail as u64).saturating_mul(stat.f_frsize as u64)
}

fn names_in(dir: &Path) -> Result<Vec<String>, Stop> {
    let entries = fs::read_dir(dir).map_err(|error| failed(format!("cannot read that folder: {error}")))?;
    Ok(entries
        .flatten()
        .filter(|entry| entry.path().is_file())
        .map(|entry| entry.file_name().to_string_lossy().into_owned())
        .collect())
}

fn missing_archives(names: &[String]) -> Vec<&'static str> {
    REQUIRED_ARCHIVES
        .into_iter()
        .filter(|wanted| !names.iter().any(|name| name.eq_ignore_ascii_case(wanted)))
        .collect()
}

/// A child of `dir` named by the picked folder or ZIP: one plain name.
fn child(dir: &Path, name: &str) -> Result<PathBuf, Stop> {
    if name.is_empty() || name == "." || name == ".." || name.contains(['/', '\\', '\0']) {
        return Err(failed(format!("Invalid file name in the chosen folder: {name}")));
    }
    Ok(dir.join(name))
}

fn copy_file(from: &Path, to: &Path, progress: &mut Progress) -> Result<(), Stop> {
    let mut input = fs::File::open(from).map_err(|error| failed(format!("cannot read {}: {error}", from.display())))?;
    let mut output = fs::File::create(to)?;
    let mut buffer = vec![0u8; 1 << 20];
    loop {
        check_cancelled()?;
        let count = input.read(&mut buffer)?;
        if count == 0 {
            break;
        }
        output.write_all(&buffer[..count])?;
        progress.add(count as u64);
    }
    Ok(())
}

fn copy_tree(from: &Path, to: &Path, progress: &mut Progress) -> Result<(), Stop> {
    let entries = fs::read_dir(from).map_err(|error| failed(format!("cannot list {}: {error}", from.display())))?;
    for entry in entries {
        check_cancelled()?;
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        let out = child(to, &name)?;
        let kind = entry.file_type()?;
        if kind.is_dir() {
            fs::create_dir(&out)?;
            copy_tree(&entry.path(), &out, progress)?;
        } else if kind.is_file() {
            copy_file(&entry.path(), &out, progress)?;
        }
    }
    Ok(())
}

fn unzip(zip_path: &Path, to: &Path, progress: &mut Progress) -> Result<(), Stop> {
    let file = fs::File::open(zip_path).map_err(|error| failed(format!("cannot read the ZIP: {error}")))?;
    let mut archive = zip::ZipArchive::new(io::BufReader::new(file))
        .map_err(|error| failed(format!("cannot read that ZIP ({error}); copy it again or zip the game folder again")))?;
    if archive.is_empty() {
        return Err(failed("found no files in that ZIP"));
    }
    let mut buffer = vec![0u8; 1 << 20];
    for index in 0..archive.len() {
        check_cancelled()?;
        let mut entry = archive
            .by_index(index)
            .map_err(|error| failed(format!("cannot read that ZIP ({error})")))?;
        let name = entry
            .name()
            .map_err(|error| failed(format!("cannot read that ZIP ({error})")))?
            .replace('\\', "/");
        let steps: Vec<&str> = name.split('/').filter(|step| !step.is_empty() && *step != ".").collect();
        if name.starts_with('/') || steps.contains(&"..") {
            return Err(failed(format!("the ZIP has a path outside its folder: {name}")));
        }
        let mut out = to.to_path_buf();
        for step in &steps {
            out = child(&out, step)?;
        }
        if entry.is_dir() || name.ends_with('/') {
            fs::create_dir_all(&out)?;
            continue;
        }
        if let Some(parent) = out.parent() {
            fs::create_dir_all(parent)?;
        }
        let mut output = fs::File::create(&out)?;
        loop {
            check_cancelled()?;
            let count = entry.read(&mut buffer)?;
            if count == 0 {
                break;
            }
            output.write_all(&buffer[..count])?;
            progress.add(count as u64);
        }
    }
    Ok(())
}

/// The unpacked ZIP's game folder: the one folder nearest the top that holds
/// the retail archives. Two at the same level refuse the ZIP.
fn game_folder(dir: &Path) -> Result<PathBuf, Stop> {
    let mut level = vec![dir.to_path_buf()];
    while !level.is_empty() {
        let mut below = Vec::new();
        let mut games = Vec::new();
        for folder in &level {
            let names = names_in(folder)?;
            if missing_archives(&names).is_empty() {
                games.push(folder.clone());
            }
            if let Ok(entries) = fs::read_dir(folder) {
                below.extend(entries.flatten().map(|entry| entry.path()).filter(|path| path.is_dir()));
            }
        }
        match games.len() {
            0 => level = below,
            1 => return Ok(games.remove(0)),
            _ => return Err(failed("that ZIP holds more than one game folder; zip just one")),
        }
    }
    Err(failed(format!("that ZIP has no {}", REQUIRED_ARCHIVES.join(" or "))))
}
