#include <metal_stdlib>
using namespace metal;

kernel void panImage(texture2d<half> src, texture2d<half,access::write> dst,
                     constant float2 &offset, uint2 p [[thread_position_in_grid]]) {
    constexpr sampler s(coord::pixel,filter::linear,address::clamp_to_edge);
    dst.write(src.sample(s,float2(p)+.5f+offset),p);
}

kernel void showPair(texture2d<half> left, texture2d<half> right,
                     texture2d<half,access::write> drawable, constant float2 &settings,
                     uint2 p [[thread_position_in_grid]]) {
    constexpr sampler s(coord::normalized,filter::linear,address::clamp_to_edge);
    float2 size(drawable.get_width(),drawable.get_height());
    float2 uv=(float2(p)+.5f)/size;
    bool first=uv.x<settings.x;
    // Paired view shows the same centered crop on both sides.
    if (settings.y>0) uv.x += first ? .25f : -.25f;
    drawable.write(first ? left.sample(s,uv) : right.sample(s,uv),p);
}
