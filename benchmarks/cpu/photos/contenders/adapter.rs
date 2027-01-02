// Thin single-threaded wrappers for the public libblur 0.24.5 API.
// Caller passes two distinct, tightly packed w*h*4 buffers. For in-place
// algorithms the destination already contains a fresh copy before timing.
use libblur::*;

#[no_mangle]
pub unsafe extern "C" fn rust_blur(
    src: *const u8, dst: *mut u8, w: u32, h: u32, method: u32, parameter: u32,
) -> i32 {
    let len = 4 * (w * h) as usize;
    let channels = FastBlurChannels::Channels4;
    let image = BlurImage::borrow(std::slice::from_raw_parts(src, len), w, h, channels);
    let mut out = BlurImageMut::borrow(std::slice::from_raw_parts_mut(dst, len), w, h, channels);
    let radius = AnisotropicRadius::new(parameter);
    let policy = ThreadingPolicy::Single;
    let edge = EdgeMode2D::new(EdgeMode::Clamp);
    let result = match method {
        0 => fast_gaussian(&mut out, radius, policy, edge),
        1 => fast_gaussian_next(&mut out, radius, policy, edge),
        2 => stack_blur(&mut out, radius, policy),
        3 => gaussian_box_blur(&image, &mut out, CLTParameters::new(parameter as f32), policy),
        _ => return -1,
    };
    result.is_err() as i32
}
