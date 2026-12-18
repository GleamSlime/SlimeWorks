//! Annex-B 起始码与 NAL 单元工具。

/// 4 字节 Annex-B 起始码。
pub const START_CODE: [u8; 4] = [0, 0, 0, 1];

/// 把 Annex-B 或长度前缀（AVCC）H.264 样本统一转成 Annex-B。
///
/// Media Foundation 与 VideoToolbox 都可能输出长度前缀样本；这里做兼容，
/// 避免把错误封装直接写进输出文件。
pub fn normalize_to_annex_b(input: &[u8]) -> Vec<u8> {
    if input.is_empty() {
        return Vec::new();
    }
    if starts_with_start_code(input) {
        return input.to_vec();
    }
    if let Some(nals) = parse_length_prefixed(input) {
        return nals_to_annex_b(&nals);
    }
    if contains_start_code(input) {
        return input.to_vec();
    }
    // 单个裸 NAL：补起始码，便于诊断。
    let mut out = Vec::with_capacity(input.len() + START_CODE.len());
    out.extend_from_slice(&START_CODE);
    out.extend_from_slice(input);
    out
}

/// 判断是否以 Annex-B 起始码开头（3 或 4 字节）。
pub fn starts_with_start_code(data: &[u8]) -> bool {
    data.starts_with(&[0, 0, 1]) || data.starts_with(&[0, 0, 0, 1])
}

/// 判断是否包含 Annex-B 起始码（3 或 4 字节）。
pub fn contains_start_code(data: &[u8]) -> bool {
    data.windows(3).any(|w| w == [0, 0, 1])
}

/// 把若干 NAL 单元拼成 4 字节起始码 Annex-B。
pub fn nals_to_annex_b(nals: &[&[u8]]) -> Vec<u8> {
    let mut out = Vec::new();
    for nal in nals {
        if nal.is_empty() {
            continue;
        }
        out.extend_from_slice(&START_CODE);
        out.extend_from_slice(nal);
    }
    out
}

/// 从 Annex-B 码流中切出 NAL 单元（不含起始码）。
pub fn split_annex_b(data: &[u8]) -> Vec<&[u8]> {
    let mut starts = Vec::new();
    let mut i = 0;
    while i + 2 < data.len() {
        if data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 {
            starts.push(i + 3);
            i += 3;
        } else if i + 3 < data.len()
            && data[i] == 0
            && data[i + 1] == 0
            && data[i + 2] == 0
            && data[i + 3] == 1
        {
            starts.push(i + 4);
            i += 4;
        } else {
            i += 1;
        }
    }
    let mut nals = Vec::new();
    for (idx, &start) in starts.iter().enumerate() {
        let end = if idx + 1 < starts.len() {
            // 回退到下一个 NAL 之前，去掉 3/4 字节起始码与末尾零。
            let next = starts[idx + 1];
            let mut e = next.saturating_sub(3);
            while e > start && data[e - 1] == 0 {
                e -= 1;
            }
            e
        } else {
            data.len()
        };
        if start <= end {
            nals.push(&data[start..end]);
        }
    }
    nals
}

/// 从 Annex-B 中提取 NAL 类型（nal_unit_type，低 5 位）。
pub fn nal_types(annex_b: &[u8]) -> Vec<u8> {
    split_annex_b(annex_b)
        .into_iter()
        .filter_map(|nal| nal.first().map(|b| b & 0x1f))
        .collect()
}

/// 是否包含 IDR（类型 5）。
pub fn has_idr(annex_b: &[u8]) -> bool {
    nal_types(annex_b).iter().any(|t| *t == 5)
}

/// 是否包含 SPS（类型 7）。
pub fn has_sps(annex_b: &[u8]) -> bool {
    nal_types(annex_b).iter().any(|t| *t == 7)
}

/// 是否包含 PPS（类型 8）。
pub fn has_pps(annex_b: &[u8]) -> bool {
    nal_types(annex_b).iter().any(|t| *t == 8)
}

/// 尝试把 4 字节长度前缀（或 1/2 字节）的 AVCC 样本拆成 NAL 列表。
fn parse_length_prefixed(input: &[u8]) -> Option<Vec<&[u8]>> {
    for size_len in [4usize, 2, 1] {
        if let Some(nals) = parse_with_length_size(input, size_len) {
            return Some(nals);
        }
    }
    None
}

fn parse_with_length_size(input: &[u8], size_len: usize) -> Option<Vec<&[u8]>> {
    let mut nals = Vec::new();
    let mut offset = 0usize;
    while offset < input.len() {
        if offset + size_len > input.len() {
            return None;
        }
        let mut len = 0usize;
        for byte in &input[offset..offset + size_len] {
            len = (len << 8) | *byte as usize;
        }
        offset += size_len;
        if len == 0 || offset + len > input.len() {
            return None;
        }
        nals.push(&input[offset..offset + len]);
        offset += len;
    }
    if nals.is_empty() {
        None
    } else {
        Some(nals)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn split_handles_three_and_four_byte_start_codes() {
        let data = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3];
        let nals = split_annex_b(&data);
        assert_eq!(nals, vec![&[0x67, 1, 2][..], &[0x68, 3][..]]);
        assert_eq!(nal_types(&data), vec![7, 8]);
    }

    #[test]
    fn converts_length_prefixed_to_annex_b() {
        let avcc = [0, 0, 0, 2, 0x67, 0xAA, 0, 0, 0, 1, 0x65];
        let out = normalize_to_annex_b(&avcc);
        assert_eq!(out, vec![0, 0, 0, 1, 0x67, 0xAA, 0, 0, 0, 1, 0x65]);
        assert!(has_sps(&out));
        assert!(has_idr(&out));
    }

    #[test]
    fn annex_b_passthrough_is_stable() {
        let data = [0, 0, 0, 1, 0x67, 0x42, 0, 0, 1, 0x68];
        assert_eq!(normalize_to_annex_b(&data), data);
    }
}
