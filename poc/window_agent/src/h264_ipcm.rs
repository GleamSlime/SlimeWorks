//! 纯 Rust 的最小 H.264 I_PCM 编码器，供 Linux mock 生成可播放 Annex-B 流。
//!
//! 仅生成 Constrained Baseline、每帧 IDR、全 I_PCM 宏块；不做压缩和码率控制，
//! 目的是在没有硬件编码器的 Linux 环境验证流水线、封装与本地回放。

use crate::annexb::START_CODE;
use crate::pixel::bgra_to_yuv420;

/// I_PCM 编码器；宽高必须是 16 的倍数。
#[derive(Clone, Debug)]
pub struct H264IpcmEncoder {
    width: u32,
    height: u32,
    sps: Vec<u8>,
    pps: Vec<u8>,
    wrote_headers: bool,
}

impl H264IpcmEncoder {
    /// 创建编码器并预生成 SPS/PPS。
    pub fn new(width: u32, height: u32) -> anyhow::Result<Self> {
        if width == 0 || height == 0 || width % 16 != 0 || height % 16 != 0 {
            anyhow::bail!("I_PCM mock encoder requires multiples of 16, got {width}x{height}");
        }
        let level = choose_level(width, height);
        let sps = build_sps(width, height, level);
        let pps = build_pps();
        Ok(Self {
            width,
            height,
            sps,
            pps,
            wrote_headers: false,
        })
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn height(&self) -> u32 {
        self.height
    }

    /// 把一帧 BGRA 转 YUV 后编码为 Annex-B IDR 帧。
    pub fn encode_bgra(&mut self, bgra: &[u8]) -> anyhow::Result<Vec<u8>> {
        let expected = self.width as usize * self.height as usize * 4;
        if bgra.len() != expected {
            anyhow::bail!(
                "BGRA size mismatch: expected {expected}, got {}",
                bgra.len()
            );
        }
        let (y, u, v) = bgra_to_yuv420(self.width, self.height, bgra);
        Ok(self.encode_yuv(&y, &u, &v))
    }

    /// 编码 YUV420 帧；首帧自动附带 SPS/PPS。
    pub fn encode_yuv(&mut self, y: &[u8], u: &[u8], v: &[u8]) -> Vec<u8> {
        let mut out = Vec::new();
        if !self.wrote_headers {
            out.extend_from_slice(&self.sps);
            out.extend_from_slice(&self.pps);
            self.wrote_headers = true;
        }
        out.extend_from_slice(&build_idr(self.width, self.height, y, u, v));
        out
    }
}

fn choose_level(width: u32, height: u32) -> u8 {
    let mbs = (width / 16) as u64 * (height / 16) as u64;
    if mbs > 8192 {
        51 // Level 5.1
    } else if mbs > 1620 {
        40 // Level 4.0，覆盖 1080p
    } else {
        30 // Level 3.0
    }
}

fn build_sps(width: u32, height: u32, level_idc: u8) -> Vec<u8> {
    let mut bw = BitWriter::default();
    bw.u(66, 8); // profile_idc = Baseline
    bw.u(0xC0, 8); // constraint_set0/1
    bw.u(level_idc as u32, 8);
    bw.ue(0); // seq_parameter_set_id
    bw.ue(0); // log2_max_frame_num_minus4
    bw.ue(0); // pic_order_cnt_type
    bw.ue(0); // log2_max_pic_order_cnt_lsb_minus4
    bw.ue(1); // max_num_ref_frames
    bw.u(0, 1); // gaps_in_frame_num_value_allowed_flag
    bw.ue(width / 16 - 1);
    bw.ue(height / 16 - 1);
    bw.u(1, 1); // frame_mbs_only_flag
    bw.u(1, 1); // direct_8x8_inference_flag
    bw.u(0, 1); // frame_cropping_flag
    bw.u(0, 1); // vui_parameters_present_flag
    bw.trailing_bits();
    nal(0x67, &bw.finish())
}

fn build_pps() -> Vec<u8> {
    let mut bw = BitWriter::default();
    bw.ue(0); // pic_parameter_set_id
    bw.ue(0); // seq_parameter_set_id
    bw.u(0, 1); // entropy_coding_mode_flag = CAVLC
    bw.u(0, 1); // bottom_field_pic_order_in_frame_present_flag
    bw.ue(0); // num_slice_groups_minus1
    bw.ue(0); // num_ref_idx_l0_default_active_minus1
    bw.ue(0); // num_ref_idx_l1_default_active_minus1
    bw.u(0, 1); // weighted_pred_flag
    bw.u(0, 2); // weighted_bipred_idc
    bw.se(0); // pic_init_qp_minus26
    bw.se(0); // pic_init_qs_minus26
    bw.se(0); // chroma_qp_index_offset
    bw.u(0, 1); // deblocking_filter_control_present_flag
    bw.u(0, 1); // constrained_intra_pred_flag
    bw.u(0, 1); // redundant_pic_cnt_present_flag
    bw.trailing_bits();
    nal(0x68, &bw.finish())
}

fn build_idr(width: u32, height: u32, y: &[u8], u: &[u8], v: &[u8]) -> Vec<u8> {
    let w = width as usize;
    let h = height as usize;
    let cw = w / 2;
    let mut bw = BitWriter::default();
    // slice_header: IDR I slice，所有后续字段按 Baseline + 默认 PPS 推导。
    bw.ue(0); // first_mb_in_slice
    bw.ue(7); // slice_type = I (all slices in picture)
    bw.ue(0); // pic_parameter_set_id
    bw.u(0, 4); // frame_num
    bw.ue(0); // idr_pic_id
    bw.u(0, 4); // pic_order_cnt_lsb
    bw.u(0, 1); // no_output_of_prior_pics_flag
    bw.u(0, 1); // long_term_reference_flag
    bw.se(0); // slice_qp_delta

    for my in 0..h / 16 {
        for mx in 0..w / 16 {
            bw.ue(25); // I_PCM
            bw.byte_align_zero();
            for row in 0..16 {
                let start = (my * 16 + row) * w + mx * 16;
                for &sample in &y[start..start + 16] {
                    bw.u(sample as u32, 8);
                }
            }
            for plane in [u, v] {
                for row in 0..8 {
                    let start = (my * 8 + row) * cw + mx * 8;
                    for &sample in &plane[start..start + 8] {
                        bw.u(sample as u32, 8);
                    }
                }
            }
        }
    }
    bw.trailing_bits();
    nal(0x65, &bw.finish())
}

fn nal(header: u8, rbsp: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(rbsp.len() + 8);
    out.extend_from_slice(&START_CODE);
    out.push(header);
    out.extend_from_slice(&escape_rbsp(rbsp));
    out
}

fn escape_rbsp(rbsp: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(rbsp.len() + rbsp.len() / 64);
    let mut zeros = 0usize;
    for &byte in rbsp {
        if zeros >= 2 && byte <= 3 {
            out.push(3);
            zeros = 0;
        }
        out.push(byte);
        zeros = if byte == 0 { zeros + 1 } else { 0 };
    }
    out
}

#[derive(Default)]
struct BitWriter {
    bits: Vec<u8>,
}

impl BitWriter {
    fn u(&mut self, value: u32, count: u8) {
        for shift in (0..count).rev() {
            self.bits.push(((value >> shift) & 1) as u8);
        }
    }

    fn ue(&mut self, value: u32) {
        let v = value + 1;
        let n = 32 - v.leading_zeros();
        for _ in 0..n.saturating_sub(1) {
            self.bits.push(0);
        }
        self.u(v, n as u8);
    }

    fn se(&mut self, value: i32) {
        let code = if value > 0 {
            (2 * value - 1) as u32
        } else {
            (-2 * value) as u32
        };
        self.ue(code);
    }

    fn byte_align_zero(&mut self) {
        while self.bits.len() % 8 != 0 {
            self.bits.push(0);
        }
    }

    fn trailing_bits(&mut self) {
        self.bits.push(1);
        self.byte_align_zero();
    }

    fn finish(&self) -> Vec<u8> {
        let mut out = Vec::with_capacity((self.bits.len() + 7) / 8);
        for chunk in self.bits.chunks(8) {
            let mut byte = 0u8;
            for (i, bit) in chunk.iter().enumerate() {
                byte |= bit << (7 - i);
            }
            out.push(byte);
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::annexb::{has_idr, has_pps, has_sps, nal_types, split_annex_b};

    fn frame(width: u32, height: u32, fill: u8) -> Vec<u8> {
        vec![fill; (width * height * 4) as usize]
    }

    #[test]
    fn first_frame_has_headers_and_later_frames_do_not() {
        let mut enc = H264IpcmEncoder::new(160, 128).unwrap();
        let first = enc.encode_bgra(&frame(160, 128, 120)).unwrap();
        assert!(first.starts_with(&START_CODE));
        assert!(has_sps(&first) && has_pps(&first) && has_idr(&first));
        assert_eq!(nal_types(&first), vec![7, 8, 5]);
        let second = enc.encode_bgra(&frame(160, 128, 180)).unwrap();
        assert_eq!(nal_types(&second), vec![5]);
    }

    #[test]
    fn idr_payload_size_matches_i_pcm_macroblocks() {
        let mut enc = H264IpcmEncoder::new(160, 128).unwrap();
        let data = enc.encode_bgra(&frame(160, 128, 0)).unwrap();
        let nals = split_annex_b(&data);
        let idr = nals.last().unwrap();
        let mbs = (160 / 16) * (128 / 16);
        // 每个宏块约 384 字节，加上头与字节对齐，大小应稳定在合理区间。
        assert!(
            idr.len() > mbs * 380 && idr.len() < mbs * 392,
            "idr len {}",
            idr.len()
        );
    }

    #[test]
    fn rejects_dimensions_not_multiple_of_sixteen() {
        assert!(H264IpcmEncoder::new(150, 128).is_err());
    }
}
