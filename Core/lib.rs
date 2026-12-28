//! The two buffers are equal-sized RGBA8 frames, with row zero at the top.
//! The return value is the number of new rows, 0 for a repeat or -1 for uncertain.
use std::slice;

fn find_shift(before: &[u8], after: &[u8], width: usize, height: usize) -> i32 {
    let stride = width * 4;
    let scan = |pixels: &[u8]| {
        // A small signature per row makes the search independent of Retina scale.
        // Stay inside the edges to skip scroll bars and window shadows.
        let mut rows = Vec::with_capacity(height);
        for row in pixels.chunks_exact(stride) {
            let mut sig = [0_i16; 48];
            for (i, slot) in sig.iter_mut().enumerate() {
                let x = (i + 2) * width / 52 * 4;
                *slot = (row[x] as i16 + 2 * row[x + 1] as i16 + row[x + 2] as i16) / 4;
            }
            rows.push(sig);
        }
        rows
    };
    let a = scan(before);
    let b = scan(after);
    let margin = height / 18;
    let mut best = (f64::INFINITY, 0);
    let mut scores = Vec::new();
    for delta in 0..=height * 3 / 4 {
        let span = height - delta - 2 * margin;
        let step = (span / 96).max(1);
        let (mut error, mut samples) = (0_u32, 0_u32);
        for y in (margin..margin + span).step_by(step) {
            for (&p, &q) in a[y + delta].iter().zip(b[y].iter()) {
                error += p.abs_diff(q).min(48) as u32;
                samples += 1;
            }
        }
        let score = error as f64 / samples as f64;
        if delta == 0 && score < 0.12 {
            return 0;
        }
        if score < best.0 {
            best = (score, delta);
        }
        scores.push(score);
    }
    let runner_up = scores.iter().enumerate()
        .filter(|(offset, _)| offset.abs_diff(best.1) > 2)
        .map(|(_, score)| *score).fold(f64::INFINITY, f64::min);
    if best.0 > 3.5 || runner_up < best.0 * 1.35 + 0.25 {
        return -1; // Do not invent a seam in blank or repetitive content.
    }
    best.1 as i32
}

/// # Safety
/// Both pointers must be readable for len bytes for the duration of this call.
#[no_mangle]
pub unsafe extern "C" fn ds_scroll_delta(
    previous: *const u8, current: *const u8, len: usize, width: usize, height: usize,
) -> i32 {
    if previous.is_null() || current.is_null()
        || !(64..=16384).contains(&width) || !(64..=16384).contains(&height)
        || width * height * 4 != len {
        return -1;
    }
    find_shift(slice::from_raw_parts(previous, len), slice::from_raw_parts(current, len), width, height)
}

/// # Safety
/// rgba must point to a uniquely writable buffer of len bytes. The output is opaque.
#[no_mangle]
pub unsafe extern "C" fn ds_cover(
    rgba: *mut u8, len: usize, stride: usize, x: usize, y: usize, w: usize, h: usize,
) -> bool {
    if rgba.is_null() || len > isize::MAX as usize || stride == 0 || stride % 4 != 0 ||
        w == 0 || h == 0 || x.saturating_add(w) > stride / 4 || y.saturating_add(h) > len / stride {
        return false;
    }
    let rgba = slice::from_raw_parts_mut(rgba, len);
    for row in y..y+h {
        let start = row * stride + x * 4;
        for pixel in rgba[start..start+w*4].chunks_exact_mut(4) {
            pixel.copy_from_slice(&[14, 15, 18, 255]);
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;
    const W: usize = 96;
    const H: usize = 192;
    fn frame(top: usize, repeat: usize) -> Vec<u8> {
        (0..W*H).flat_map(|i| {
            let n = (i / W + top) % repeat;
            let x = i % W;
            let value = ((n*73 + x*37 + n*x*41) % 251) as u8;
            [value, value, value, 255]
        }).collect()
    }
    fn delta(a: &[u8], b: &[u8]) -> i32 {
        unsafe { ds_scroll_delta(a.as_ptr(), b.as_ptr(), a.len(), W, H) }
    }
    #[test]
    fn overlapping_frames() {
        for offset in [1, 16, 57, 96, 144] {
            assert_eq!(delta(&frame(0, 900), &frame(offset, 900)), offset as i32);
        }
    }
    #[test] fn same_frame() { assert_eq!(delta(&frame(0, 900), &frame(0, 900)), 0); }
    #[test] fn periodic_content() { assert_eq!(delta(&frame(0, 11), &frame(5, 11)), -1); }
    #[test] fn missing_overlap() { assert_eq!(delta(&frame(0, 900), &frame(172, 900)), -1); }
    #[test] fn small_motion() {
        let mut b = frame(25, 900);
        for y in 90..95 { b[(y*W+21)*4..(y*W+28)*4].fill(255); }
        assert_eq!(delta(&frame(0, 900), &b), 25);
    }
    #[test] fn cover_keeps_surrounding_pixels() {
        let mut img = [42; 64];
        assert!(unsafe { ds_cover(img.as_mut_ptr(), img.len(), 16, 1, 1, 2, 2) });
        for p in 0..16 {
            let expected = if [5,6,9,10].contains(&p) { [14,15,18,255] } else { [42;4] };
            assert_eq!(&img[4*p..4*p+4], &expected);
        }
    }
    #[test] fn invalid_bounds_do_not_write() {
        let mut img = [42;64];
        for x in [3,usize::MAX] {
            assert!(!unsafe { ds_cover(img.as_mut_ptr(), img.len(), 16, x, 1, 2, 2) });
        }
        assert_eq!(img,[42;64]);
        assert_eq!(unsafe { ds_scroll_delta(img.as_ptr(),img.as_ptr(),64,1,16) }, -1);
    }
}
