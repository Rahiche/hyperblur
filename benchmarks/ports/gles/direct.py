"""Move compositing into each sparse lookup, for both GPU harnesses."""


def direct(sparse):
    return sparse.replace("texture(u_src,", "readBlend(").replace(
        "void main()",
        """
uniform sampler2D u_b;
uniform sampler2D u_mask;
vec4 readBlend(vec2 uv){
  vec2 p=clamp(uv*u_size,vec2(.5),u_size-.5);
  float m=texture(u_mask,(p/32.+.5)/(ceil(u_size/32.)+1.)).r;
  return mix(texture(u_src,uv),texture(u_b,uv),m);
}
void main()""",
    )
