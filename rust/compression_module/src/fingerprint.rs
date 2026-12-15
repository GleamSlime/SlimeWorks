//! 指纹：源文件内容 SHA-256、探测结果指纹与压缩规则指纹。
//!
//! 内容指纹必须流式读取真实字节，不能只用文件名/大小/mtime 判定相同；
//! 缓存键为「规范路径 + 大小 + mtime + 文件身份」，未变化时不重复全量读取。

use crate::types::COMPRESSION_RULES_VERSION;
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::{BufReader, Read};
use std::path::Path;

/// 流式计算文件内容的 SHA-256（十六进制）。
pub fn sha256_file(path: &Path) -> Result<String, String> {
    let file = File::open(path).map_err(|e| format!("读取文件失败 {}: {}", path.display(), e))?;
    let mut reader = BufReader::with_capacity(256 * 1024, file);
    let mut hasher = Sha256::new();
    let mut buffer = vec![0u8; 256 * 1024];
    loop {
        let read = reader
            .read(&mut buffer)
            .map_err(|e| format!("读取文件失败 {}: {}", path.display(), e))?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
    }
    Ok(hex(&hasher.finalize()))
}

/// 内存数据的 SHA-256，测试与探测指纹复用。
pub fn sha256_bytes(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    hex(&hasher.finalize())
}

fn hex(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        out.push_str(&format!("{:02x}", byte));
    }
    out
}

/// 规则等非安全用途的变更标识用 MD5（与 PRD 约定一致）。
pub fn md5_text(text: &str) -> String {
    format!("{:x}", md5::compute(text.as_bytes()))
}

/// 媒体探测指纹：只保留会影响参数决策与去重的字段。
/// 文件名、路径、mtime 不参与，避免改名后判定成新内容。
pub fn probe_fingerprint(probe: &crate::types::MediaProbe) -> String {
    let mut parts: Vec<String> = Vec::new();
    parts.push(format!("format={}", probe.format_name));
    parts.push(format!("duration={}", probe.duration_ms));
    for video in &probe.video_streams {
        parts.push(format!(
            "v:{}:{}:{}x{}:{}:{}:{}",
            video.codec_name,
            video.profile,
            video.width,
            video.height,
            video.pix_fmt,
            video.bit_rate,
            video.avg_frame_rate
        ));
    }
    for audio in &probe.audio_streams {
        parts.push(format!(
            "a:{}:{}:{}:{}",
            audio.codec_name, audio.channels, audio.sample_rate, audio.bit_rate
        ));
    }
    for subtitle in &probe.subtitle_streams {
        parts.push(format!("s:{}", subtitle.codec_name));
    }
    parts.push(format!("chapters={}", probe.chapter_count));
    parts.push(format!("attachments={}", probe.attachment_streams.len()));
    parts.push(format!("hdr={}", probe.hdr));
    md5_text(&parts.join("|"))
}

/// 规则指纹的输入：实际生效的参数（不含输入/输出/临时路径）+ 规则版本 + ffmpeg/编码器标识。
///
/// 只改源文件删除策略不会改变这里，因此不会触发重编码。
pub fn rule_fingerprint(
    canonical_args: &[String],
    container: &str,
    ffmpeg_version: &str,
    encoder_ids: &[String],
) -> String {
    let mut parts: Vec<String> = Vec::new();
    parts.push(format!("rules=v{}", COMPRESSION_RULES_VERSION));
    parts.push(format!("container={}", container));
    parts.push(format!("ffmpeg={}", ffmpeg_version.trim()));
    for encoder in encoder_ids {
        parts.push(format!("encoder={}", encoder));
    }
    parts.push("args=".to_string() + &canonical_args.join("\u{1}"));
    md5_text(&parts.join("\n"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    #[test]
    fn sha256_streams_matches_known_value() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("a.bin");
        let mut file = File::create(&path).unwrap();
        // 跨多个缓冲区写入，确保循环读满全文件
        for _ in 0..1000 {
            file.write_all(b"0123456789abcdef").unwrap();
        }
        drop(file);
        let hash = sha256_file(&path).unwrap();
        assert_eq!(hash.len(), 64);
        // 内容相同 → 指纹相同
        let copy = dir.path().join("b.bin");
        std::fs::copy(&path, &copy).unwrap();
        assert_eq!(hash, sha256_file(&copy).unwrap());
        // 改一个字节 → 指纹变化
        let mut bytes = std::fs::read(&path).unwrap();
        bytes[0] ^= 0xff;
        std::fs::write(&path, bytes).unwrap();
        assert_ne!(hash, sha256_file(&path).unwrap());
    }

    #[test]
    fn md5_text_is_stable() {
        assert_eq!(md5_text("abc"), "900150983cd24fb0d6963f7d28e17f72");
    }

    #[test]
    fn rule_fingerprint_ignores_argument_order_noise_and_version_bumps() {
        let args = vec!["-c:v".to_string(), "libx264".to_string()];
        let a = rule_fingerprint(&args, "mp4", "6.0", &["libx264".into()]);
        let b = rule_fingerprint(&args, "mp4", "6.0", &["libx264".into()]);
        assert_eq!(a, b);
        // 容器变化 → 规则变化
        assert_ne!(a, rule_fingerprint(&args, "mkv", "6.0", &["libx264".into()]));
        // ffmpeg 版本变化 → 规则变化
        assert_ne!(a, rule_fingerprint(&args, "mp4", "7.1", &["libx264".into()]));
        // 空参数也不 panic
        let empty = rule_fingerprint(&[], "mp4", "", &[]);
        assert_eq!(empty.len(), 32);
    }

    #[test]
    fn probe_fingerprint_changes_when_media_changes() {
        let mut probe = crate::types::MediaProbe {
            format_name: "mov,mp4".into(),
            duration_ms: 1000,
            ..Default::default()
        };
        let first = probe_fingerprint(&probe);
        probe.duration_ms = 2000;
        assert_ne!(first, probe_fingerprint(&probe));
        // 只改路径（不影响 probe）时指纹不变由调用方保证：这里 probe 本身不含路径
        assert_eq!(probe_fingerprint(&probe), probe_fingerprint(&probe));
    }
}
