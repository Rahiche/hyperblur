// Flutter supplies premultiplied RGBA. The source stays in private BGRA
// storage after this one conversion, including during strength animations.
kernel void hb_upload(texture2d<half,access::read> rgba,
                      texture2d<half,access::write> bgra,
                      uint2 p [[thread_position_in_grid]]) {
    bgra.write(rgba.read(p), p);
}
kernel void hb_pan(texture2d<half> src, texture2d<half,access::write> dst,
                   constant float2 &offset, uint2 p [[thread_position_in_grid]]) {
    constexpr sampler s(coord::pixel, filter::linear, address::clamp_to_edge);
    dst.write(src.sample(s,float2(p)+.5f+offset),p);
}
