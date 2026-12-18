//! Windows 顶层窗口枚举（Win32 EnumWindows）。

use crate::model::WindowInfo;
use crate::traits::WindowEnumerator;
use anyhow::Result;
use windows::Win32::Foundation::{LPARAM, RECT, TRUE};
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, GetWindowRect, GetWindowTextLengthW, GetWindowTextW, GetWindowThreadProcessId,
    IsIconic, IsWindowVisible,
};

/// Win32 窗口枚举器；窗口 id 即 HWND 数值。
pub struct Win32Enumerator;

impl WindowEnumerator for Win32Enumerator {
    fn backend_name(&self) -> &'static str {
        "windows"
    }

    fn list_windows(&self) -> Result<Vec<WindowInfo>> {
        let mut windows: Vec<WindowInfo> = Vec::new();
        unsafe {
            EnumWindows(
                Some(enum_proc),
                LPARAM(&mut windows as *mut Vec<WindowInfo> as isize),
            )?;
        }
        Ok(windows)
    }
}

unsafe extern "system" fn enum_proc(
    hwnd: windows::Win32::Foundation::HWND,
    lparam: LPARAM,
) -> windows::core::BOOL {
    let windows = &mut *(lparam.0 as *mut Vec<WindowInfo>);
    if let Some(info) = window_info(hwnd) {
        windows.push(info);
    }
    TRUE
}

fn window_info(hwnd: windows::Win32::Foundation::HWND) -> Option<WindowInfo> {
    unsafe {
        if !IsWindowVisible(hwnd).as_bool() {
            return None;
        }
        let title_len = GetWindowTextLengthW(hwnd);
        if title_len <= 0 {
            return None;
        }
        let mut buf = vec![0u16; title_len as usize + 1];
        let copied = GetWindowTextW(hwnd, &mut buf);
        if copied <= 0 {
            return None;
        }
        let title = String::from_utf16_lossy(&buf[..copied as usize]);
        let title = title.trim().to_string();
        if title.is_empty() {
            return None;
        }

        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, Some(&mut pid));
        let mut rect = RECT::default();
        if GetWindowRect(hwnd, &mut rect).is_err() {
            return None;
        }
        let width = (rect.right - rect.left).max(0) as u32;
        let height = (rect.bottom - rect.top).max(0) as u32;
        if width == 0 || height == 0 {
            return None;
        }
        let minimized = IsIconic(hwnd).as_bool();
        Some(WindowInfo {
            id: hwnd.0 as usize as u64,
            pid,
            app_name: "win32".to_string(),
            title,
            width,
            height,
            is_minimized: minimized,
            is_on_screen: !minimized,
            backend: "windows".to_string(),
        })
    }
}
