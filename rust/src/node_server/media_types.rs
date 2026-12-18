/// 媒体文件类型与容器布局判定。
///
/// 从 `media_handler.rs` 拆出的纯函数：内容类型猜测、音视频扩展名判断，
/// 以及 MP4/MOV 的 faststart 探测，便于单测与复用。

use std::fs;
use std::path::Path;

/// 判断 MP4/MOV 的 `moov` 是否在 `mdat` 之前（即已 faststart）。
///
/// 为什么这条判定值钱：`moov` 在文件末尾时，播放器必须先跳到文件尾部读索引
/// 才能开始解码。本地读无所谓，但远程访问每一次跳转都是一趟网络往返，
/// 叠加本服务端「一个连接只服务一个请求」（`Connection: close`）的约定，
/// 表现为「打开要等半天、之后播放还断续」。
///
/// 实测同一目录 16 个同编码（h264 High/720p/AAC）的视频，卡顿的 5 个全是
/// `ftyp,free,mdat,moov`，流畅的 11 个全是 `ftyp,moov,...`——与编码无关，
/// 纯粹是容器布局。
///
/// 只看文件头部若干字节的顶层 atom 头，不解码、不整读文件：
/// 遇到 mdat 就说明 moov 在后面（返回 false），遇到 moov 返回 true。
pub fn mp4_is_faststart(path: &Path) -> Option<bool> {
    use std::io::{BufReader, Read, Seek, SeekFrom};
    let file = fs::File::open(path).ok()?;
    let total = file.metadata().ok()?.len();
    let mut reader = BufReader::new(file);
    let mut offset: u64 = 0;
    // 顶层 atom 一般不超过十几个，扫 32 个足够，也防异常文件死循环
    for _ in 0..32 {
        if offset + 8 > total {
            return None;
        }
        reader.seek(SeekFrom::Start(offset)).ok()?;
        let mut header = [0u8; 8];
        reader.read_exact(&mut header).ok()?;
        let size32 = u32::from_be_bytes([header[0], header[1], header[2], header[3]]);
        let kind = &header[4..8];
        let size = match size32 {
            0 => total - offset, // 延伸到文件尾
            1 => {
                // 64 位扩展长度
                let mut ext = [0u8; 8];
                reader.read_exact(&mut ext).ok()?;
                u64::from_be_bytes(ext)
            }
            s => s as u64,
        };
        if size < 8 {
            return None; // 结构损坏，别乱判
        }
        match kind {
            b"moov" => return Some(true),
            b"mdat" => return Some(false),
            _ => {}
        }
        offset = offset.checked_add(size)?;
    }
    None
}

/// 猜测媒体文件的 Content-Type
pub fn guess_media_content_type(path: &str) -> String {
    let lower = path.to_lowercase();
    if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".bmp") {
        "image/bmp"
    } else if lower.ends_with(".heic") || lower.ends_with(".heif") {
        "image/heic"
    } else if lower.ends_with(".avif") {
        "image/avif"
    } else if lower.ends_with(".mp4") || lower.ends_with(".m4v") {
        "video/mp4"
    } else if lower.ends_with(".mov") {
        "video/quicktime"
    } else if lower.ends_with(".mkv") {
        "video/x-matroska"
    } else if lower.ends_with(".avi") {
        "video/x-msvideo"
    } else if lower.ends_with(".webm") {
        "video/webm"
    } else if lower.ends_with(".mp3") {
        "audio/mpeg"
    } else if lower.ends_with(".flac") {
        "audio/flac"
    } else if lower.ends_with(".m4a") || lower.ends_with(".aac") {
        "audio/mp4"
    } else if lower.ends_with(".ogg") || lower.ends_with(".opus") {
        "audio/ogg"
    } else if lower.ends_with(".wav") {
        "audio/wav"
    } else {
        "application/octet-stream"
    }
    .to_string()
}

/// 判断是否是图片文件
pub fn is_image_file(path: &str) -> bool {
    const IMAGE_EXTS: [&str; 9] = [
        "jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif", "avif",
    ];
    let lower = path.to_lowercase();
    IMAGE_EXTS.iter().any(|ext| lower.ends_with(ext))
}

/// 判断是否是视频文件
pub fn is_video_file(path: &str) -> bool {
    const VIDEO_EXTS: [&str; 9] = [
        "mp4", "mov", "m4v", "mkv", "avi", "webm", "wmv", "flv", "ts",
    ];
    let lower = path.to_lowercase();
    VIDEO_EXTS.iter().any(|ext| lower.ends_with(*ext))
}

/// 判断是否是音频文件
pub fn is_audio_file(path: &str) -> bool {
    const AUDIO_EXTS: [&str; 11] = [
        "mp3", "flac", "aac", "m4a", "ogg", "opus", "wav", "wma", "ape", "aiff", "alac",
    ];
    let lower = path.to_lowercase();
    AUDIO_EXTS.iter().any(|ext| lower.ends_with(*ext))
}

/// 判断是否是音频/视频文件（统一判断）
pub fn is_av_file(path: &str) -> bool {
    is_video_file(path) || is_audio_file(path)
}

/// 供发送层判断是否应对长音视频响应套用总发送时限。
pub fn is_av_path(path: &str) -> bool {
    is_av_file(path)
}
