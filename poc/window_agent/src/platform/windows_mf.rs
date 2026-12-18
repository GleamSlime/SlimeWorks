//! Windows Media Foundation 硬件 H.264 编码，失败时显式回退软件 MFT。
//!
//! 输入为 BGRA8，本地转 NV12 后送入同步 H.264 Encoder MFT；输出统一为
//! Annex-B，首帧/关键帧缺失 SPS/PPS 时自动补 sequence header。

use crate::annexb::{has_idr, has_sps, normalize_to_annex_b};
use crate::model::{CapturedFrame, EncodedPacket, EncoderInfo};
use crate::pixel::bgra_to_nv12;
use crate::traits::VideoEncoder;
use anyhow::{bail, Context, Result};
use std::mem::ManuallyDrop;
use std::ptr;
use windows::core::{Interface, GUID};
use windows::Win32::Media::MediaFoundation::{
    IMFActivate, IMFMediaType, IMFTransform, MFCreateMediaType, MFCreateMemoryBuffer,
    MFCreateSample, MFMediaType_Video, MFShutdown, MFStartup, MFTEnumEx, MFVideoFormat_H264,
    MFVideoFormat_NV12, MFVideoInterlace_Progressive, MFSTARTUP_LITE, MFT_CATEGORY_VIDEO_ENCODER,
    MFT_ENUM_FLAG, MFT_ENUM_FLAG_HARDWARE, MFT_ENUM_FLAG_SORTANDFILTER, MFT_ENUM_FLAG_SYNCMFT,
    MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, MFT_MESSAGE_NOTIFY_END_OF_STREAM,
    MFT_MESSAGE_NOTIFY_END_STREAMING, MFT_MESSAGE_NOTIFY_START_OF_STREAM, MFT_OUTPUT_DATA_BUFFER,
    MFT_OUTPUT_DATA_BUFFER_STREAM_END, MFT_OUTPUT_STREAM_PROVIDES_SAMPLES, MFT_REGISTER_TYPE_INFO,
    MF_E_TRANSFORM_NEED_MORE_INPUT, MF_LOW_LATENCY, MF_MT_ALL_SAMPLES_INDEPENDENT,
    MF_MT_AVG_BITRATE, MF_MT_FRAME_RATE, MF_MT_FRAME_SIZE, MF_MT_INTERLACE_MODE, MF_MT_MAJOR_TYPE,
    MF_MT_MPEG_SEQUENCE_HEADER, MF_MT_PIXEL_ASPECT_RATIO, MF_MT_SUBTYPE, MF_VERSION,
};
use windows::Win32::System::Com::{
    CoInitializeEx, CoTaskMemFree, CoUninitialize, COINIT_MULTITHREADED,
};

/// Media Foundation H.264 编码器。
pub struct MfH264Encoder {
    transform: IMFTransform,
    info: EncoderInfo,
    width: u32,
    height: u32,
    fps: u32,
    sequence_header: Option<Vec<u8>>,
    provides_samples: bool,
    output_buffer_size: u32,
    next_output_index: u64,
    timestamp_us: u64,
    duration_us: u64,
    stream_started: bool,
    stream_ended: bool,
    mf_started: bool,
    com_initialized: bool,
}

impl MfH264Encoder {
    /// 创建编码器：先枚举硬件 MFT，失败则回退软件 MFT 并记录原因。
    pub fn new(width: u32, height: u32, fps: u32, bitrate_kbps: u32) -> Result<Self> {
        if fps == 0 || bitrate_kbps == 0 {
            bail!("fps and bitrate must be greater than zero");
        }
        let width = width & !1;
        let height = height & !1;
        if width < 16 || height < 16 {
            bail!("window frame too small for H.264 encoder: {width}x{height}");
        }
        let com_initialized = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) }
            .ok()
            .is_ok();
        if let Err(err) = unsafe { MFStartup(MF_VERSION, MFSTARTUP_LITE) } {
            if com_initialized {
                unsafe { CoUninitialize() };
            }
            return Err(err).context("MFStartup");
        }

        let mut errors = Vec::new();
        let hw_flags = MFT_ENUM_FLAG(MFT_ENUM_FLAG_HARDWARE.0 | MFT_ENUM_FLAG_SORTANDFILTER.0);
        match Self::build_with_flags(hw_flags, width, height, fps, bitrate_kbps, true, None) {
            Ok(encoder) => return Ok(encoder),
            Err(err) => errors.push(format!("hardware: {err:#}")),
        }

        let sw_flags = MFT_ENUM_FLAG(MFT_ENUM_FLAG_SYNCMFT.0 | MFT_ENUM_FLAG_SORTANDFILTER.0);
        let reason = format!("hardware H.264 MFT unavailable ({})", errors.join("; "));
        match Self::build_with_flags(
            sw_flags,
            width,
            height,
            fps,
            bitrate_kbps,
            false,
            Some(reason.clone()),
        ) {
            Ok(encoder) => return Ok(encoder),
            Err(err) => errors.push(format!("software: {err:#}")),
        }

        unsafe {
            let _ = MFShutdown();
            if com_initialized {
                CoUninitialize();
            }
        }
        bail!(
            "no usable Media Foundation H.264 encoder MFT: {}",
            errors.join(" | ")
        )
    }

    fn build_with_flags(
        flags: MFT_ENUM_FLAG,
        width: u32,
        height: u32,
        fps: u32,
        bitrate_kbps: u32,
        hardware: bool,
        software_reason: Option<String>,
    ) -> Result<Self> {
        let activates = enumerate_mfts(flags)?;
        let mut last_err = None;
        for activate in activates {
            match Self::configure(activate, width, height, fps, bitrate_kbps) {
                Ok((transform, sequence_header, provides_samples, output_buffer_size)) => {
                    let implementation = if hardware {
                        format!("Media Foundation H.264 hardware MFT ({}x{})", width, height)
                    } else {
                        format!("Media Foundation H.264 software MFT ({}x{})", width, height)
                    };
                    return Ok(Self {
                        transform,
                        info: EncoderInfo {
                            implementation,
                            codec: "h264".to_string(),
                            hardware,
                            software_fallback: !hardware,
                            fallback_reason: software_reason,
                            note: Some(
                                "MF_LOW_LATENCY requested; input NV12 converted from BGRA on CPU"
                                    .to_string(),
                            ),
                        },
                        width,
                        height,
                        fps,
                        sequence_header,
                        provides_samples,
                        output_buffer_size,
                        next_output_index: 0,
                        timestamp_us: 0,
                        duration_us: 1_000_000 / fps as u64,
                        stream_started: true,
                        stream_ended: false,
                        mf_started: true,
                        com_initialized: true,
                    });
                }
                Err(err) => last_err = Some(err),
            }
        }
        match last_err {
            Some(err) => Err(err),
            None => bail!("no encoder MFT activate object enumerated"),
        }
    }

    fn configure(
        activate: IMFActivate,
        width: u32,
        height: u32,
        fps: u32,
        bitrate_kbps: u32,
    ) -> Result<(IMFTransform, Option<Vec<u8>>, bool, u32)> {
        let transform: IMFTransform =
            unsafe { activate.ActivateObject() }.context("activate encoder MFT")?;
        unsafe {
            if let Ok(attrs) = transform.GetAttributes() {
                let _ = attrs.SetUINT32(&MF_LOW_LATENCY, 1);
            }
        }
        let input_type = make_media_type(MFVideoFormat_NV12, width, height, fps, None)?;
        let output_type = make_media_type(
            MFVideoFormat_H264,
            width,
            height,
            fps,
            Some(bitrate_kbps * 1000),
        )?;
        unsafe {
            transform
                .SetInputType(0, &input_type, 0)
                .context("SetInputType NV12")?;
            transform
                .SetOutputType(0, &output_type, 0)
                .context("SetOutputType H.264")?;
        }
        let sequence_header = read_sequence_header(&transform);
        let (provides_samples, output_buffer_size) = unsafe {
            match transform.GetOutputStreamInfo(0) {
                Ok(info) => (
                    (info.dwFlags & MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 as u32) != 0,
                    info.cbSize,
                ),
                Err(_) => (true, 0),
            }
        };
        unsafe {
            transform
                .ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0)
                .context("MFT begin streaming")?;
            transform
                .ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0)
                .context("MFT start of stream")?;
        }
        Ok((
            transform,
            sequence_header,
            provides_samples,
            output_buffer_size,
        ))
    }

    fn drain_output(&mut self) -> Result<Vec<EncodedPacket>> {
        let mut packets = Vec::new();
        loop {
            let mut output = MFT_OUTPUT_DATA_BUFFER {
                dwStreamID: 0,
                pSample: ManuallyDrop::new(None),
                dwStatus: 0,
                pEvents: ManuallyDrop::new(None),
            };
            if !self.provides_samples {
                let sample = unsafe { MFCreateSample() }.context("MFCreateSample output")?;
                let buffer =
                    unsafe { MFCreateMemoryBuffer(self.output_buffer_size.max(1024 * 1024)) }
                        .context("MFCreateMemoryBuffer output")?;
                unsafe {
                    sample.AddBuffer(&buffer).context("AddBuffer output")?;
                }
                output.pSample = ManuallyDrop::new(Some(sample));
            }
            let mut status = 0u32;
            let result = unsafe { self.transform.ProcessOutput(0, 1, &mut output, &mut status) };
            let sample = unsafe { ManuallyDrop::take(&mut output.pSample) };
            let events = unsafe { ManuallyDrop::take(&mut output.pEvents) };
            drop(events);
            match result {
                Ok(()) => {
                    if let Some(sample) = sample {
                        if let Some(packet) = self.sample_to_packet(&sample)? {
                            packets.push(packet);
                        }
                    }
                    if output.dwStatus & MFT_OUTPUT_DATA_BUFFER_STREAM_END.0 as u32 != 0 {
                        break;
                    }
                }
                Err(err) if err.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => break,
                Err(err) => return Err(err).context("ProcessOutput"),
            }
        }
        Ok(packets)
    }

    fn sample_to_packet(
        &mut self,
        sample: &windows::Win32::Media::MediaFoundation::IMFSample,
    ) -> Result<Option<EncodedPacket>> {
        let buffer =
            unsafe { sample.ConvertToContiguousBuffer() }.context("ConvertToContiguousBuffer")?;
        let mut raw_ptr: *mut u8 = ptr::null_mut();
        let mut len = 0u32;
        unsafe {
            buffer
                .Lock(&mut raw_ptr, None, Some(&mut len))
                .context("IMFSample buffer Lock")?;
        }
        let raw = if raw_ptr.is_null() || len == 0 {
            Vec::new()
        } else {
            unsafe { std::slice::from_raw_parts(raw_ptr, len as usize) }.to_vec()
        };
        unsafe {
            let _ = buffer.Unlock();
        }
        if raw.is_empty() {
            return Ok(None);
        }
        let mut data = normalize_to_annex_b(&raw);
        let keyframe = has_idr(&data);
        if keyframe && !has_sps(&data) {
            if let Some(header) = &self.sequence_header {
                let mut prefixed = normalize_to_annex_b(header);
                prefixed.extend_from_slice(&data);
                data = prefixed;
            }
        }
        if data.is_empty() {
            return Ok(None);
        }
        // MF 样本时间单位为 100ns，转换为微秒；缺失时退回输入帧时间戳。
        let timestamp_us = unsafe { sample.GetSampleTime() }
            .ok()
            .filter(|ts| *ts >= 0)
            .map(|ts| ts as u64 / 10)
            .unwrap_or(self.timestamp_us);
        let duration_us = unsafe { sample.GetSampleDuration() }
            .ok()
            .filter(|d| *d > 0)
            .map(|d| d as u64 / 10)
            .unwrap_or(self.duration_us);
        let frame_index = self.next_output_index;
        self.next_output_index += 1;
        Ok(Some(EncodedPacket {
            frame_index,
            timestamp_us,
            duration_us,
            keyframe,
            data,
        }))
    }
}

impl VideoEncoder for MfH264Encoder {
    fn info(&self) -> EncoderInfo {
        self.info.clone()
    }

    fn encode(&mut self, frame: CapturedFrame) -> Result<Vec<EncodedPacket>> {
        frame.validate()?;
        if frame.width < self.width || frame.height < self.height {
            bail!(
                "frame {}x{} is smaller than encoder {}x{}; restart capture after window resize",
                frame.width,
                frame.height,
                self.width,
                self.height
            );
        }
        let cropped = if frame.width == self.width && frame.height == self.height {
            None
        } else {
            Some(crop_bgra_top_left(
                &frame.data,
                frame.width,
                frame.height,
                self.width,
                self.height,
            ))
        };
        let bgra = cropped.as_deref().unwrap_or(&frame.data);
        let nv12 = bgra_to_nv12(self.width, self.height, bgra)?;

        self.timestamp_us = frame.sequence.saturating_mul(1_000_000) / self.fps as u64;
        self.duration_us = 1_000_000 / self.fps as u64;

        let buffer = unsafe { MFCreateMemoryBuffer(nv12.len() as u32) }
            .context("MFCreateMemoryBuffer input")?;
        unsafe {
            let mut raw_ptr: *mut u8 = ptr::null_mut();
            let mut max_len = 0u32;
            buffer
                .Lock(&mut raw_ptr, Some(&mut max_len), None)
                .context("lock input buffer")?;
            if raw_ptr.is_null() || (max_len as usize) < nv12.len() {
                let _ = buffer.Unlock();
                bail!("input buffer is smaller than NV12 frame");
            }
            ptr::copy_nonoverlapping(nv12.as_ptr(), raw_ptr, nv12.len());
            buffer.Unlock().context("unlock input buffer")?;
            buffer
                .SetCurrentLength(nv12.len() as u32)
                .context("SetCurrentLength")?;
        }
        let sample = unsafe { MFCreateSample() }.context("MFCreateSample input")?;
        unsafe {
            sample.AddBuffer(&buffer).context("AddBuffer input")?;
            // Media Foundation 样本时间单位为 100ns。
            sample
                .SetSampleTime((self.timestamp_us * 10) as i64)
                .context("SetSampleTime")?;
            sample
                .SetSampleDuration((self.duration_us * 10) as i64)
                .context("SetSampleDuration")?;
            self.transform
                .ProcessInput(0, &sample, 0)
                .context("ProcessInput")?;
        }
        self.drain_output()
    }

    fn finish(&mut self) -> Result<Vec<EncodedPacket>> {
        if self.stream_ended {
            return Ok(Vec::new());
        }
        self.stream_ended = true;
        let mut packets = Vec::new();
        unsafe {
            self.transform
                .ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0)
                .context("MFT end of stream")?;
        }
        packets.extend(self.drain_output()?);
        unsafe {
            let _ = self
                .transform
                .ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
        }
        self.stream_started = false;
        Ok(packets)
    }
}

impl Drop for MfH264Encoder {
    fn drop(&mut self) {
        unsafe {
            if self.stream_started && !self.stream_ended {
                let _ = self
                    .transform
                    .ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
            }
            if self.mf_started {
                let _ = MFShutdown();
            }
            if self.com_initialized {
                CoUninitialize();
            }
        }
    }
}

fn enumerate_mfts(flags: MFT_ENUM_FLAG) -> Result<Vec<IMFActivate>> {
    let input = MFT_REGISTER_TYPE_INFO {
        guidMajorType: MFMediaType_Video,
        guidSubtype: MFVideoFormat_NV12,
    };
    let output = MFT_REGISTER_TYPE_INFO {
        guidMajorType: MFMediaType_Video,
        guidSubtype: MFVideoFormat_H264,
    };
    let mut ptr: *mut Option<IMFActivate> = ptr::null_mut();
    let mut count = 0u32;
    unsafe {
        MFTEnumEx(
            MFT_CATEGORY_VIDEO_ENCODER,
            flags,
            Some(&input),
            Some(&output),
            &mut ptr,
            &mut count,
        )
        .context("MFTEnumEx H.264 encoder")?;
    }
    if ptr.is_null() || count == 0 {
        if !ptr.is_null() {
            unsafe { CoTaskMemFree(Some(ptr as *const core::ffi::c_void)) };
        }
        bail!("no H.264 encoder MFT matched NV12 -> H264");
    }
    let mut activates = Vec::with_capacity(count as usize);
    unsafe {
        let entries = std::slice::from_raw_parts(ptr, count as usize);
        for entry in entries {
            if let Some(activate) = entry.clone() {
                activates.push(activate);
            }
        }
        CoTaskMemFree(Some(ptr as *const core::ffi::c_void));
    }
    if activates.is_empty() {
        bail!("MFTEnumEx returned no usable activate objects");
    }
    Ok(activates)
}

fn make_media_type(
    subtype: GUID,
    width: u32,
    height: u32,
    fps: u32,
    bitrate_bps: Option<u32>,
) -> Result<IMFMediaType> {
    let media_type = unsafe { MFCreateMediaType() }.context("MFCreateMediaType")?;
    let attrs: IMFAttributes = media_type
        .cast()
        .context("cast IMFMediaType to IMFAttributes")?;
    unsafe {
        attrs
            .SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)
            .context("Set major type")?;
        attrs
            .SetGUID(&MF_MT_SUBTYPE, &subtype)
            .context("Set subtype")?;
        attrs
            .SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)
            .context("Set interlace mode")?;
        attrs
            .SetUINT32(&MF_MT_ALL_SAMPLES_INDEPENDENT, 1)
            .context("Set all samples independent")?;
        attrs
            .SetUINT64(&MF_MT_FRAME_SIZE, ((height as u64) << 32) | width as u64)
            .context("Set frame size")?;
        attrs
            .SetUINT64(&MF_MT_FRAME_RATE, ((fps as u64) << 32) | 1)
            .context("Set frame rate")?;
        attrs
            .SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, (1u64 << 32) | 1)
            .context("Set pixel aspect ratio")?;
        if let Some(bps) = bitrate_bps {
            attrs
                .SetUINT32(&MF_MT_AVG_BITRATE, bps)
                .context("Set average bitrate")?;
        }
    }
    Ok(media_type)
}

fn read_sequence_header(transform: &IMFTransform) -> Option<Vec<u8>> {
    unsafe {
        let media_type = transform.GetOutputCurrentType(0).ok()?;
        let attrs: IMFAttributes = media_type.cast().ok()?;
        let size = attrs.GetBlobSize(&MF_MT_MPEG_SEQUENCE_HEADER).ok()?;
        if size == 0 {
            return None;
        }
        let mut buf = vec![0u8; size as usize];
        attrs
            .GetBlob(&MF_MT_MPEG_SEQUENCE_HEADER, &mut buf, None)
            .ok()?;
        Some(buf)
    }
}

fn crop_bgra_top_left(
    src: &[u8],
    src_width: u32,
    _src_height: u32,
    dst_width: u32,
    dst_height: u32,
) -> Vec<u8> {
    let sw = src_width as usize;
    let dw = dst_width as usize;
    let row_bytes = dw * 4;
    let mut out = Vec::with_capacity(row_bytes * dst_height as usize);
    for row in 0..dst_height as usize {
        let start = row * sw * 4;
        out.extend_from_slice(&src[start..start + row_bytes]);
    }
    out
}
