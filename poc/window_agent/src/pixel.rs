//! BGRA8 到 YUV 4:2:0（NV12 / I420）的有限范围转换（BT.709）。

use anyhow::Result;

/// 把 BGRA8 帧转为 NV12（Y 平面 + UV 交织平面）。
pub fn bgra_to_nv12(width: u32, height: u32, bgra: &[u8]) -> Result<Vec<u8>> {
    let (w, h) = checked_dims(width, height, bgra)?;
    let (y_plane, u_plane, v_plane) = bgra_to_yuv420(width, height, bgra);
    let mut nv12 = Vec::with_capacity(w * h * 3 / 2);
    nv12.extend_from_slice(&y_plane);
    for (u, v) in u_plane.iter().zip(v_plane.iter()) {
        nv12.push(*u);
        nv12.push(*v);
    }
    Ok(nv12)
}

/// 把 BGRA8 帧转为 I420（Y、U、V 三个独立平面）。
pub fn bgra_to_yuv420(width: u32, height: u32, bgra: &[u8]) -> (Vec<u8>, Vec<u8>, Vec<u8>) {
    let w = width as usize;
    let h = height as usize;
    let mut y_plane = vec![0u8; w * h];
    let cw = w / 2;
    let ch = h / 2;
    let mut u_plane = vec![0u8; cw * ch];
    let mut v_plane = vec![0u8; cw * ch];

    for y in 0..h {
        for x in 0..w {
            let px = (y * w + x) * 4;
            let (yy, cb, cr) = rgb_to_yuv(bgra[px + 2], bgra[px + 1], bgra[px]);
            y_plane[y * w + x] = yy;
            if y % 2 == 0 && x % 2 == 0 {
                let cx = x / 2;
                let cy = y / 2;
                let mut u_sum = cb as u32;
                let mut v_sum = cr as u32;
                for (ox, oy) in [(1usize, 0usize), (0, 1), (1, 1)] {
                    let p2 = ((y + oy) * w + (x + ox)) * 4;
                    let (_y2, cb2, cr2) = rgb_to_yuv(bgra[p2 + 2], bgra[p2 + 1], bgra[p2]);
                    u_sum += cb2 as u32;
                    v_sum += cr2 as u32;
                }
                u_plane[cy * cw + cx] = ((u_sum + 2) >> 2) as u8;
                v_plane[cy * cw + cx] = ((v_sum + 2) >> 2) as u8;
            }
        }
    }
    (y_plane, u_plane, v_plane)
}

/// 单个像素 BT.709 有限范围转换。
fn rgb_to_yuv(r: u8, g: u8, b: u8) -> (u8, u8, u8) {
    let r = r as i32;
    let g = g as i32;
    let b = b as i32;
    let y = ((47 * r + 157 * g + 16 * b + 128) >> 8) + 16;
    let cb = ((-26 * r - 86 * g + 112 * b + 128) >> 8) + 128;
    let cr = ((112 * r - 102 * g - 10 * b + 128) >> 8) + 128;
    (clamp_u8(y), clamp_u8(cb), clamp_u8(cr))
}

fn clamp_u8(v: i32) -> u8 {
    v.clamp(0, 255) as u8
}

fn checked_dims(width: u32, height: u32, bgra: &[u8]) -> Result<(usize, usize)> {
    let w = width as usize;
    let h = height as usize;
    if w == 0 || h == 0 || w % 2 != 0 || h % 2 != 0 {
        anyhow::bail!("NV12/I420 requires non-zero even dimensions, got {width}x{height}");
    }
    let expected = w
        .checked_mul(h)
        .and_then(|n| n.checked_mul(4))
        .ok_or_else(|| anyhow::anyhow!("frame dimensions overflow: {width}x{height}"))?;
    if bgra.len() != expected {
        anyhow::bail!(
            "BGRA buffer size mismatch: expected {expected}, got {}",
            bgra.len()
        );
    }
    Ok((w, h))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn solid(width: u32, height: u32, b: u8, g: u8, r: u8) -> Vec<u8> {
        let mut data = Vec::with_capacity((width * height * 4) as usize);
        for _ in 0..width * height {
            data.extend_from_slice(&[b, g, r, 255]);
        }
        data
    }

    #[test]
    fn black_and_white_land_in_limited_range() {
        let black = bgra_to_yuv420(2, 2, &solid(2, 2, 0, 0, 0));
        assert_eq!(black.0, vec![16, 16, 16, 16]);
        assert_eq!(black.1, vec![128]);
        assert_eq!(black.2, vec![128]);

        let white = bgra_to_yuv420(2, 2, &solid(2, 2, 255, 255, 255));
        assert!(white.0.iter().all(|v| *v == 235));
        assert!(white.1.iter().all(|v| *v == 128));
        assert!(white.2.iter().all(|v| *v == 128));
    }

    #[test]
    fn nv12_layout_and_size() {
        let bgra = solid(4, 2, 0, 0, 255);
        let nv12 = bgra_to_nv12(4, 2, &bgra).unwrap();
        assert_eq!(nv12.len(), 4 * 2 * 3 / 2);
        assert!(nv12[0] < 120, "red luma should be dark, got {}", nv12[0]);
        for pair in nv12[8..].chunks_exact(2) {
            assert!(pair[0] < 128, "Cb below neutral for red");
            assert!(pair[1] > 128, "Cr above neutral for red");
        }
    }

    #[test]
    fn rejects_odd_dimensions() {
        assert!(bgra_to_nv12(3, 2, &vec![0; 24]).is_err());
    }
}
