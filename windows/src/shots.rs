//! Store screenshots: `Glint.exe --shots <dir> [--lang <code>] [--dpi <n>]` draws the flyout and
//! the on-screen indicator with made-up displays and writes them as PNGs, then exits. CI runs it
//! once per language (the UI language is fixed per process); the compose step in windows/store
//! lays the images out for the Microsoft Store. Compiled only with the `shots` feature, which no
//! released build has.

use std::path::{Path, PathBuf};

use windows::core::w;
use windows::Win32::Foundation::{HWND, POINT};
use windows::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, SelectObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB,
    DIB_RGB_COLORS, HDC, HGDIOBJ,
};
use windows::Win32::Storage::Xps::{PrintWindow, PRINT_WINDOW_FLAGS};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, GetWindowRect, RegisterClassW, WINDOW_EX_STYLE, WNDCLASSW,
    WS_OVERLAPPED,
};

use crate::flyout::{Flyout, DPI_OVERRIDE};
use crate::worker::{DisplayInfo, OSD_BRIGHTNESS, OSD_MUTED, OSD_VOLUME};

fn arg(name: &str) -> Option<String> {
    let args: Vec<String> = std::env::args().collect();
    args.iter().position(|a| a == name).and_then(|i| args.get(i + 1)).cloned()
}

/// `--lang de` and friends: the language column to draw in (`None` inside: English).
pub fn language_override() -> Option<Option<usize>> {
    std::env::args()
        .any(|a| a == "--shots")
        .then(|| arg("--lang").and_then(|l| glint_core::i18n::lang_index_from_locale(&l)))
}

fn display(name: &str, brightness: f64, volume: Option<f64>, hdr: bool) -> DisplayInfo {
    DisplayInfo { name: name.into(), internal: false, brightness: Some(brightness), volume, hdr }
}

unsafe extern "system" fn plain_proc(
    hwnd: HWND,
    msg: u32,
    w: windows::Win32::Foundation::WPARAM,
    l: windows::Win32::Foundation::LPARAM,
) -> windows::Win32::Foundation::LRESULT {
    // SAFETY: default handling.
    unsafe { DefWindowProcW(hwnd, msg, w, l) }
}

/// Captures a window's pixels (BGRA, top-down) with PrintWindow.
fn capture(hwnd: HWND) -> Option<(i32, i32, Vec<u8>)> {
    // SAFETY: GDI calls on handles created and released here.
    unsafe {
        let mut r = Default::default();
        GetWindowRect(hwnd, &mut r).ok()?;
        let (w, h) = (r.right - r.left, r.bottom - r.top);
        let mem = CreateCompatibleDC(Some(HDC::default()));
        let bmi = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: w,
                biHeight: -h,
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits = std::ptr::null_mut();
        let bmp = CreateDIBSection(Some(mem), &bmi, DIB_RGB_COLORS, &mut bits, None, 0).ok()?;
        let old = SelectObject(mem, HGDIOBJ(bmp.0));
        // PW_RENDERFULLCONTENT (2): child controls and the window frame included.
        let ok = PrintWindow(hwnd, mem, PRINT_WINDOW_FLAGS(2)).as_bool();
        let out = std::slice::from_raw_parts(bits as *const u8, (w * h * 4) as usize).to_vec();
        SelectObject(mem, old);
        let _ = DeleteObject(HGDIOBJ(bmp.0));
        let _ = DeleteDC(mem);
        ok.then_some((w, h, out))
    }
}

// --- a PNG writer without compression (the images are small and CI-only) ---

fn crc32(data: &[u8]) -> u32 {
    let mut crc = 0xFFFF_FFFFu32;
    for &b in data {
        crc ^= b as u32;
        for _ in 0..8 {
            crc = if crc & 1 != 0 { (crc >> 1) ^ 0xEDB8_8320 } else { crc >> 1 };
        }
    }
    !crc
}

fn adler32(data: &[u8]) -> u32 {
    let (mut a, mut b) = (1u32, 0u32);
    for &x in data {
        a = (a + x as u32) % 65521;
        b = (b + a) % 65521;
    }
    (b << 16) | a
}

fn chunk(out: &mut Vec<u8>, kind: &[u8; 4], data: &[u8]) {
    out.extend((data.len() as u32).to_be_bytes());
    let mut body = kind.to_vec();
    body.extend(data);
    out.extend(&body);
    out.extend(crc32(&body).to_be_bytes());
}

/// RGBA, top-down.
pub fn png(w: u32, h: u32, rgba: &[u8]) -> Vec<u8> {
    let mut raw = Vec::with_capacity((w as usize * 4 + 1) * h as usize);
    for row in rgba.chunks(w as usize * 4) {
        raw.push(0);
        raw.extend(row);
    }
    let mut z = vec![0x78, 0x01];
    let mut blocks = raw.chunks(65535).peekable();
    while let Some(block) = blocks.next() {
        z.push(blocks.peek().is_none() as u8);
        z.extend((block.len() as u16).to_le_bytes());
        z.extend((!(block.len() as u16)).to_le_bytes());
        z.extend(block);
    }
    z.extend(adler32(&raw).to_be_bytes());
    let mut out = b"\x89PNG\r\n\x1a\n".to_vec();
    let mut header = Vec::new();
    header.extend(w.to_be_bytes());
    header.extend(h.to_be_bytes());
    header.extend([8, 6, 0, 0, 0]);
    chunk(&mut out, b"IHDR", &header);
    chunk(&mut out, b"IDAT", &z);
    chunk(&mut out, b"IEND", &[]);
    out
}

fn write_bgra(path: &Path, w: i32, h: i32, bgra: &[u8], opaque: bool) {
    let mut rgba = bgra.to_vec();
    for px in rgba.chunks_mut(4) {
        px.swap(0, 2);
        if opaque {
            px[3] = 255;
        }
    }
    let _ = std::fs::write(path, png(w as u32, h as u32, &rgba));
}

/// Un-premultiplies the OSD pill's pixels into straight RGBA.
fn write_osd(path: &Path, kind: usize, percent: f64, scale: f64) {
    let Some((w, h, px)) = crate::osd::snapshot(kind, percent, scale) else { return };
    let mut rgba = Vec::with_capacity(px.len() * 4);
    for p in px {
        let (a, r, g, b) = ((p >> 24) & 0xFF, (p >> 16) & 0xFF, (p >> 8) & 0xFF, p & 0xFF);
        let un = |c: u32| ((c * 255 + a / 2).checked_div(a).unwrap_or(0)).min(255) as u8;
        rgba.extend([un(r), un(g), un(b), a as u8]);
    }
    let _ = std::fs::write(path, png(w as u32, h as u32, &rgba));
}

fn flyout_scene(owner: HWND, dir: &Path, name: &str, displays: &[DisplayInfo]) {
    let Some(f) = Flyout::new(owner) else { return };
    f.show(displays, POINT { x: 900, y: 700 });
    // Let the trackbars paint themselves.
    std::thread::sleep(std::time::Duration::from_millis(400));
    if let Some(hwnd) = f.window() {
        if let Some((w, h, bgra)) = capture(hwnd) {
            write_bgra(&dir.join(format!("{name}.png")), w, h, &bgra, true);
        }
        // SAFETY: our own window.
        unsafe {
            let _ = DestroyWindow(hwnd);
        }
    }
}

/// Runs when the command line has `--shots <dir>`; returns true if it did.
pub fn run_if_asked() -> bool {
    let Some(dir) = arg("--shots") else { return false };
    let dir = PathBuf::from(dir);
    let _ = std::fs::create_dir_all(&dir);
    if let Some(dpi) = arg("--dpi").and_then(|d| d.parse().ok()) {
        DPI_OVERRIDE.with(|d| d.set(Some(dpi)));
    }
    // SAFETY: a hidden owner window for the flyout, destroyed at the end.
    unsafe {
        let Ok(instance) = GetModuleHandleW(None) else { return true };
        let class = WNDCLASSW {
            lpfnWndProc: Some(plain_proc),
            hInstance: instance.into(),
            lpszClassName: w!("GlintShots"),
            ..Default::default()
        };
        RegisterClassW(&class);
        let Ok(owner) = CreateWindowExW(
            WINDOW_EX_STYLE(0),
            w!("GlintShots"),
            w!("Glint"),
            WS_OVERLAPPED,
            0,
            0,
            0,
            0,
            None,
            None,
            Some(instance.into()),
            None,
        ) else {
            return true;
        };
        flyout_scene(
            owner,
            &dir,
            "flyout-two",
            &[display("Desk Monitor 27\"", 72.0, Some(40.0), false), display("Side Monitor 24\"", 55.0, None, false)],
        );
        flyout_scene(
            owner,
            &dir,
            "flyout-three",
            &[
                display("Desk Monitor 27\"", 85.0, Some(35.0), false),
                display("Side Monitor 24\"", 60.0, Some(35.0), false),
                display("Wall Display 32\"", 40.0, None, false),
            ],
        );
        flyout_scene(owner, &dir, "flyout-one", &[display("Desk Monitor 27\"", 64.0, Some(50.0), false)]);
        let scale = arg("--dpi").and_then(|d| d.parse::<f64>().ok()).unwrap_or(96.0) / 96.0;
        write_osd(&dir.join("osd-brightness.png"), OSD_BRIGHTNESS, 70.0, scale);
        write_osd(&dir.join("osd-volume.png"), OSD_VOLUME, 45.0, scale);
        write_osd(&dir.join("osd-muted.png"), OSD_MUTED, 0.0, scale);
        let _ = DestroyWindow(owner);
    }
    true
}
