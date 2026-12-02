//! Running from a Windows package (the Microsoft Store's MSIX). Windows virtualises a packaged
//! app's registry writes, so the HKCU Run key would do nothing: launch at login is the startup
//! task declared in the package manifest (windows/msix/AppxManifest.xml). The Store also
//! installs, updates and removes the app, so Glint's own installer stays out of the way.

use std::sync::Mutex;
use std::time::{Duration, Instant};

use windows::core::HSTRING;
use windows::ApplicationModel::{StartupTask, StartupTaskState};
use windows::Win32::Foundation::APPMODEL_ERROR_NO_PACKAGE;
use windows::Win32::Storage::Packaging::Appx::GetCurrentPackageFullName;

/// The manifest's `TaskId`.
const TASK_ID: &str = "GlintStartup";

pub fn is_packaged() -> bool {
    let mut length = 0u32;
    // SAFETY: a size query: no buffer, and `length` outlives the call.
    let rc = unsafe { GetCurrentPackageFullName(&mut length, None) };
    rc != APPMODEL_ERROR_NO_PACKAGE
}

/// The tray menu asks on every open; Windows is asked at most this often.
const FRESH: Duration = Duration::from_secs(2);
static CACHE: Mutex<Option<(Instant, bool)>> = Mutex::new(None);

fn enabled(state: StartupTaskState) -> bool {
    state == StartupTaskState::Enabled || state == StartupTaskState::EnabledByPolicy
}

/// Runs `work` on a thread of its own: waiting for a WinRT operation on the single-threaded UI
/// thread can deadlock.
fn off_thread<T: Send + 'static>(
    work: impl FnOnce(StartupTask) -> windows::core::Result<T> + Send + 'static,
) -> Result<T, String> {
    std::thread::spawn(move || {
        StartupTask::GetAsync(&HSTRING::from(TASK_ID))
            .and_then(|op| op.join())
            .and_then(work)
            .map_err(|e| format!("Couldn't reach Windows startup apps: {}", e.message()))
    })
    .join()
    .map_err(|_| "Couldn't reach Windows startup apps.".to_string())?
}

pub fn launch_at_login() -> bool {
    let mut cache = CACHE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((at, value)) = *cache {
        if at.elapsed() < FRESH {
            return value;
        }
    }
    let value = off_thread(|task| task.State()).map(enabled).unwrap_or(false);
    *cache = Some((Instant::now(), value));
    value
}

/// Windows keeps a user's (or an administrator's) "off": then only they can turn it back on, in
/// Settings › Apps › Startup, and this returns false.
pub fn set_launch_at_login(on: bool) -> bool {
    let result = off_thread(move |task| {
        if on {
            task.RequestEnableAsync()?.join()
        } else {
            task.Disable()?;
            task.State()
        }
    });
    *CACHE.lock().unwrap_or_else(|e| e.into_inner()) = None;
    match result {
        Ok(state) => enabled(state) == on,
        Err(e) => {
            crate::glog!("startup task: {e}");
            false
        }
    }
}

/// `--package-check <file> [--login on|off]`: for CI. Optionally flips the startup task, then
/// writes what Glint sees (`packaged`, `login`) to the file and exits. A packaged GUI app has no
/// console, so the answer goes to a file.
pub fn check(args: &[String]) -> bool {
    let Some(i) = args.iter().position(|a| a == "--package-check") else { return false };
    let Some(path) = args.get(i + 1) else { return true };
    let mut report = String::new();
    if let Some(j) = args.iter().position(|a| a == "--login") {
        let on = args.get(j + 1).map(String::as_str) == Some("on");
        report.push_str(&format!("set={}\n", set_launch_at_login(on)));
    }
    report.push_str(&format!("packaged={}\nlogin={}\n", is_packaged(), launch_at_login()));
    let _ = std::fs::write(path, report);
    true
}
