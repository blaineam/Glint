//! What Glint leaves in a user's profile, and taking it away again.
//!
//! Glint doesn't install, update or delete itself: the Windows Installer package (`installer/`)
//! or the Microsoft Store does that. The one thing only Glint knows is which settings and log
//! are its own, so the installer runs `Glint.exe --remove-user-data` when Glint is uninstalled
//! (never when it is updated).

use windows::core::HSTRING;
use windows::Win32::System::Registry::{RegDeleteTreeW, HKEY_CURRENT_USER};

use crate::settings;

/// Deletes this user's Glint settings, log folder and, if it starts this very exe, the
/// launch-at-login entry.
pub fn remove() {
    if settings::launch_at_login() {
        settings::set_launch_at_login(false);
    }
    // SAFETY: deletes Glint's own per-user settings key.
    let _ = unsafe { RegDeleteTreeW(HKEY_CURRENT_USER, &HSTRING::from(settings::KEY)) };
    if let Some(dir) = crate::log::dir() {
        let _ = std::fs::remove_dir_all(dir);
    }
}
