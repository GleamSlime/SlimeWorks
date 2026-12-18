//! Windows Graphics Capture（WGC）单窗口捕获。
//!
//! 通过 HWND 创建 GraphicsCaptureItem，使用 FreeThreaded 帧池把 DWM 合成
//! 纹理拷到 CPU BGRA 帧，经有界通道（2 帧）送入编码器；队列满时丢旧帧并计数。

use crate::model::{CapturedFrame, PixelFormat, WindowInfo};
use crate::stats::monotonic_us;
use crate::traits::{CaptureSession, WindowCapturer};
use anyhow::{bail, Context, Result};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{self, Receiver, SyncSender};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use windows::core::{factory, IInspectable, Interface};
use windows::Foundation::{TimeSpan, TypedEventHandler};
use windows::Graphics::Capture::{
    Direct3D11CaptureFramePool, GraphicsCaptureItem, GraphicsCaptureSession,
};
use windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
use windows::Graphics::DirectX::DirectXPixelFormat;
use windows::Win32::Foundation::{HMODULE, HWND};
use windows::Win32::Graphics::Direct3D::{
    D3D_DRIVER_TYPE_HARDWARE, D3D_FEATURE_LEVEL_10_0, D3D_FEATURE_LEVEL_11_0,
};
use windows::Win32::Graphics::Direct3D11::{
    D3D11CreateDevice, ID3D11Device, ID3D11DeviceContext, ID3D11Texture2D, D3D11_CPU_ACCESS_READ,
    D3D11_CREATE_DEVICE_BGRA_SUPPORT, D3D11_MAPPED_SUBRESOURCE, D3D11_MAP_READ, D3D11_SDK_VERSION,
    D3D11_TEXTURE2D_DESC, D3D11_USAGE_STAGING,
};
use windows::Win32::Graphics::Dxgi::Common::{DXGI_FORMAT_B8G8R8A8_UNORM, DXGI_SAMPLE_DESC};
use windows::Win32::Graphics::Dxgi::{IDXGIAdapter, IDXGIDevice};
use windows::Win32::System::WinRT::Direct3D11::{
    CreateDirect3D11DeviceFromDXGIDevice, IDirect3DDxgiInterfaceAccess,
};
use windows::Win32::System::WinRT::Graphics::Capture::IGraphicsCaptureItemInterop;
use windows::Win32::System::WinRT::{RoInitialize, RO_INIT_MULTITHREADED};

/// WGC 单窗口捕获器。
pub struct WgcCapturer;

impl WindowCapturer for WgcCapturer {
    fn backend_name(&self) -> &'static str {
        "windows"
    }

    fn start_capture(
        &self,
        window: &WindowInfo,
        fps: u32,
        _duration: Duration,
    ) -> Result<Box<dyn CaptureSession>> {
        if fps == 0 {
            bail!("fps must be greater than zero");
        }
        Ok(Box::new(WgcSession::start(window, fps)?))
    }
}

struct StagingState {
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    staging: Option<ID3D11Texture2D>,
    width: u32,
    height: u32,
}

struct WgcSession {
    session: GraphicsCaptureSession,
    frame_pool: Direct3D11CaptureFramePool,
    _item: GraphicsCaptureItem,
    frame_token: i64,
    rx: Receiver<Result<CapturedFrame, String>>,
    dropped: Arc<AtomicU64>,
    closed: Arc<AtomicBool>,
    stopped: bool,
    notes: Vec<String>,
}

impl WgcSession {
    fn start(window: &WindowInfo, fps: u32) -> Result<Self> {
        // WinRT 激活与 WGC 需要公寓初始化；RPC_E_CHANGED_MODE 表示已初始化，忽略。
        let _ = unsafe { RoInitialize(RO_INIT_MULTITHREADED) };
        if !unsafe { GraphicsCaptureSession::IsSupported() }? {
            bail!("Windows Graphics Capture is not supported on this device/session");
        }

        let interop: IGraphicsCaptureItemInterop =
            factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()
                .context("get IGraphicsCaptureItemInterop factory")?;
        let hwnd = HWND(window.id as usize as *mut core::ffi::c_void);
        let item: GraphicsCaptureItem = unsafe { interop.CreateForWindow(hwnd) }
            .with_context(|| format!("create WGC item for hwnd 0x{:x}", window.id))?;

        let size = item.Size().context("read capture item size")?;
        if size.Width <= 0 || size.Height <= 0 {
            bail!(
                "capture item has invalid size {}x{}",
                size.Width,
                size.Height
            );
        }

        let mut device: Option<ID3D11Device> = None;
        let mut context: Option<ID3D11DeviceContext> = None;
        let levels = [D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_0];
        unsafe {
            D3D11CreateDevice(
                None::<&IDXGIAdapter>,
                D3D_DRIVER_TYPE_HARDWARE,
                HMODULE(std::ptr::null_mut()),
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                Some(&levels),
                D3D11_SDK_VERSION,
                Some(&mut device),
                None,
                Some(&mut context),
            )
            .context("D3D11CreateDevice for WGC")?;
        }
        let device = device.context("D3D11 device was null")?;
        let context = context.context("D3D11 immediate context was null")?;
        let dxgi_device: IDXGIDevice = device.cast().context("cast IDXGIDevice")?;
        let inspectable = unsafe { CreateDirect3D11DeviceFromDXGIDevice(&dxgi_device) }
            .context("CreateDirect3D11DeviceFromDXGIDevice")?;
        let rt_device: IDirect3DDevice = inspectable.cast().context("cast IDirect3DDevice")?;

        let frame_pool = Direct3D11CaptureFramePool::CreateFreeThreaded(
            &rt_device,
            DirectXPixelFormat::B8G8R8A8UIntNormalized,
            2,
            size,
        )
        .context("create WGC frame pool")?;
        let session = frame_pool
            .CreateCaptureSession(&item)
            .context("create WGC capture session")?;

        let mut notes = Vec::new();
        if let Err(err) = session.SetIsCursorCaptureEnabled(false) {
            notes.push(format!(
                "cursor capture toggle unavailable ({err}); window cursor may appear in frames"
            ));
        }
        if let Err(err) = session.SetIncludeSecondaryWindows(true) {
            notes.push(format!(
                "secondary/popup window inclusion unavailable ({err}); only main window is captured"
            ));
        }
        let interval = 10_000_000i64 / fps as i64;
        if let Err(err) = session.SetMinUpdateInterval(TimeSpan {
            Duration: interval.max(1),
        }) {
            notes.push(format!(
                "MinUpdateInterval unavailable ({err}); encoder/pipeline still caps fps"
            ));
        }

        let (tx, rx) = mpsc::sync_channel::<Result<CapturedFrame, String>>(2);
        let dropped = Arc::new(AtomicU64::new(0));
        let closed = Arc::new(AtomicBool::new(false));
        let sequence = Arc::new(AtomicU64::new(0));
        let staging = Arc::new(Mutex::new(StagingState {
            device,
            context,
            staging: None,
            width: 0,
            height: 0,
        }));

        // 目标窗口关闭事件：通知会话自然结束。
        let closed_for_item = closed.clone();
        let closed_handler = TypedEventHandler::new(
            move |_sender: windows::core::Ref<'_, GraphicsCaptureItem>,
                  _args: windows::core::Ref<'_, IInspectable>| {
                closed_for_item.store(true, Ordering::SeqCst);
                Ok(())
            },
        );
        let _ = item.Closed(&closed_handler);

        let pool_for_handler = frame_pool.clone();
        let tx_for_handler = tx.clone();
        let dropped_for_handler = dropped.clone();
        let staging_for_handler = staging.clone();
        let handler = TypedEventHandler::new(
            move |_sender: windows::core::Ref<'_, Direct3D11CaptureFramePool>,
                  _args: windows::core::Ref<'_, IInspectable>| {
                handle_frame_arrived(
                    &pool_for_handler,
                    &tx_for_handler,
                    &dropped_for_handler,
                    &staging_for_handler,
                    &sequence,
                );
                Ok(())
            },
        );
        let frame_token = frame_pool
            .FrameArrived(&handler)
            .context("register WGC FrameArrived handler")?;
        session.StartCapture().context("start WGC capture")?;

        Ok(Self {
            session,
            frame_pool,
            _item: item,
            frame_token,
            rx,
            dropped,
            closed,
            stopped: false,
            notes,
        })
    }
}

fn handle_frame_arrived(
    pool: &Direct3D11CaptureFramePool,
    tx: &SyncSender<Result<CapturedFrame, String>>,
    dropped: &AtomicU64,
    staging: &Arc<Mutex<StagingState>>,
    sequence: &AtomicU64,
) {
    let captured_ts_us = monotonic_us();
    let frame = match pool.TryGetNextFrame() {
        Ok(frame) => frame,
        Err(err) => {
            let _ = tx.try_send(Err(format!("TryGetNextFrame failed: {err}")));
            return;
        }
    };
    let size = match frame.ContentSize() {
        Ok(size) => size,
        Err(err) => {
            let _ = frame.Close();
            let _ = tx.try_send(Err(format!("ContentSize failed: {err}")));
            return;
        }
    };
    let width = size.Width.max(0) as u32;
    let height = size.Height.max(0) as u32;
    if width == 0 || height == 0 {
        let _ = frame.Close();
        return;
    }

    let copied = copy_frame_to_bgra(&frame, width, height, staging);
    let _ = frame.Close();
    match copied {
        Ok(data) => {
            let seq = sequence.fetch_add(1, Ordering::SeqCst);
            let captured = CapturedFrame {
                sequence: seq,
                width,
                height,
                pixel_format: PixelFormat::Bgra8,
                data,
                captured_ts_us,
            };
            if tx.try_send(Ok(captured)).is_err() {
                dropped.fetch_add(1, Ordering::SeqCst);
            }
        }
        Err(msg) => {
            let _ = tx.try_send(Err(msg));
        }
    }
}

fn copy_frame_to_bgra(
    frame: &windows::Graphics::Capture::Direct3D11CaptureFrame,
    width: u32,
    height: u32,
    staging: &Arc<Mutex<StagingState>>,
) -> std::result::Result<Vec<u8>, String> {
    let surface = frame
        .Surface()
        .map_err(|err| format!("frame.Surface failed: {err}"))?;
    let access: IDirect3DDxgiInterfaceAccess = surface
        .cast()
        .map_err(|err| format!("cast IDirect3DDxgiInterfaceAccess failed: {err}"))?;
    let texture: ID3D11Texture2D = unsafe { access.GetInterface() }
        .map_err(|err| format!("GetInterface<ID3D11Texture2D> failed: {err}"))?;

    let mut state = staging
        .lock()
        .map_err(|_| "WGC staging mutex poisoned".to_string())?;
    if state.staging.is_none() || state.width != width || state.height != height {
        let desc = D3D11_TEXTURE2D_DESC {
            Width: width,
            Height: height,
            MipLevels: 1,
            ArraySize: 1,
            Format: DXGI_FORMAT_B8G8R8A8_UNORM,
            SampleDesc: DXGI_SAMPLE_DESC {
                Count: 1,
                Quality: 0,
            },
            Usage: D3D11_USAGE_STAGING,
            BindFlags: 0,
            CPUAccessFlags: D3D11_CPU_ACCESS_READ.0 as u32,
            MiscFlags: 0,
        };
        let mut texture2d: Option<ID3D11Texture2D> = None;
        unsafe {
            state
                .device
                .CreateTexture2D(&desc, None, Some(&mut texture2d))
                .map_err(|err| format!("CreateTexture2D staging failed: {err}"))?;
        }
        state.staging = texture2d;
        state.width = width;
        state.height = height;
    }
    let staging_texture = state
        .staging
        .as_ref()
        .ok_or_else(|| "staging texture missing".to_string())?;

    unsafe {
        state.context.CopyResource(staging_texture, &texture);
        let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
        state
            .context
            .Map(staging_texture, 0, D3D11_MAP_READ, 0, Some(&mut mapped))
            .map_err(|err| format!("Map staging texture failed: {err}"))?;
        let row_pitch = mapped.RowPitch as usize;
        let row_bytes = width as usize * 4;
        let total_src = row_pitch.saturating_mul(height as usize);
        let src = std::slice::from_raw_parts(mapped.pData as *const u8, total_src);
        let mut out = Vec::with_capacity(row_bytes * height as usize);
        for row in 0..height as usize {
            let start = row * row_pitch;
            out.extend_from_slice(&src[start..start + row_bytes]);
        }
        state.context.Unmap(staging_texture, 0);
        Ok(out)
    }
}

impl CaptureSession for WgcSession {
    fn next_frame(&mut self, timeout: Duration) -> Result<Option<CapturedFrame>> {
        if self.stopped {
            return Ok(None);
        }
        match self.rx.recv_timeout(timeout) {
            Ok(Ok(frame)) => Ok(Some(frame)),
            Ok(Err(msg)) => bail!("WGC capture error: {msg}"),
            Err(mpsc::RecvTimeoutError::Timeout) => Ok(None),
            Err(mpsc::RecvTimeoutError::Disconnected) => Ok(None),
        }
    }

    fn is_finished(&self) -> bool {
        self.stopped || self.closed.load(Ordering::SeqCst)
    }

    fn stop(&mut self) {
        if self.stopped {
            return;
        }
        self.stopped = true;
        let _ = self.session.Close();
        let _ = self.frame_pool.RemoveFrameArrived(self.frame_token);
        let _ = self.frame_pool.Close();
    }

    fn dropped_frames(&self) -> u64 {
        self.dropped.load(Ordering::SeqCst)
    }

    fn notes(&self) -> Vec<String> {
        self.notes.clone()
    }
}

impl Drop for WgcSession {
    fn drop(&mut self) {
        self.stop();
    }
}
