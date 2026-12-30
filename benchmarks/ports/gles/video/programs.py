"""Build decoder variants from the actual Flutter shaders."""

from pathlib import Path
import shutil

VERSION = "#version 300 es\n"
FLOAT = "precision highp float;\nprecision highp sampler2D;\n"
EXT = (
    VERSION
    + "#extension GL_OES_EGL_image_external_essl3 : require\n"
    + FLOAT
    + """
precision highp samplerExternalOES;
uniform samplerExternalOES u_frame;
uniform vec2 u_extent;
uniform mat4 u_matrix;
vec4 video(vec2 uv) {
  vec2 size=vec2(1920.,1080.);
  vec2 p=clamp(uv*u_extent,vec2(.5),u_extent-.5)+floor((size-u_extent)*.5);
  return texture(u_frame,(u_matrix*vec4(p/size,0.,1.)).xy);
}
"""
)
STAGE = """
uniform vec2 u_start;
uniform vec2 u_size;
out vec4 frag_color;
void main(){
  vec2 uv=(gl_FragCoord.xy-u_start)/u_size;
  frag_color=SOURCE;
}
"""


def build(dest, root):
    here = Path(__file__).resolve().parent
    for name in ["pair.vert", "pair.frag"]:
        shutil.copy(here / name, dest / name)
    shutil.copy(here.parent / "reel.mp4", dest / "reel.mp4")
    (dest / "blit").write_text(
        VERSION
        + FLOAT
        + "uniform sampler2D u_src;\n"
        + STAGE.replace("SOURCE", "texture(u_src,uv)")
    )
    (dest / "external").write_text(EXT + STAGE.replace("SOURCE", "video(uv)"))
    for key, uniform in [
        ("block", "u_image"),
        ("sparse", "u_src"),
        ("mirror", "u_src"),
    ]:
        s = (root / f"shaders/hyperblur_{key}.frag").read_text()
        s = s.replace("#include <flutter/runtime_effect.glsl>", EXT).replace(
            "FlutterFragCoord()", "gl_FragCoord"
        )
        s = s.replace(f"uniform sampler2D {uniform};", "").replace(
            f"texture({uniform},", "video("
        )
        assert uniform not in s
        (dest / ("ext" + key)).write_text(s)
    (dest / "lattice").write_text(
        EXT
        + """
out vec4 frag_color;
void main(){
  vec2 base=(floor(gl_FragCoord.xy)-2.)*32.;
  vec4 s=vec4(0.);
  for(int y=0;y<4;y++)for(int x=0;x<4;x++){
    s+=video((base+vec2(x,y)*8.+4.)/u_extent);
  }
  frag_color=s/16.;
}
"""
    )
    # Same 16 sample addresses as minimax or 32 as mirror. Issue one
    # (two for mirror) video texture lookups per fragment, then a 4x4 box.
    (dest / "scatter").write_text(
        EXT
        + """
uniform int u_kind;
out vec4 frag_color;
void main(){
  ivec2 t=ivec2(gl_FragCoord.xy);
  ivec2 cell=t/4-2;
  int i=(t.x&3)+4*(t.y&3);
  vec2 origin=vec2(cell)*32.+1.;
  vec4 sum;
  if(u_kind==0){
    const int codes[16]=int[16](6,10,1,13,8,2,15,5,3,9,4,14,11,7,12,0);
    int phase=(cell.x&3)*4+(cell.y&3);
    int s=((phase&1)*15)^(((phase>>1)&1)*6)^(((phase>>2)&1)*3)^(((phase>>3)&1)*13);
    int x=codes[i]^s;
    sum=video((origin+2.*vec2(x,i))/u_extent);
  }else if(u_kind==1){
    int phase=(cell.x&3)+4*(cell.y&1);
    int x=(3*min(i,15-i)+phase)&7;
    sum=(video((origin+2.*vec2(x,i))/u_extent)
         +video((origin+2.*vec2(15-x,i))/u_extent))*.5;
  }else{
    sum=video((origin+vec2(t&3)*8.+3.)/u_extent);
  }
  frag_color=sum;
}
"""
    )
    (dest / "fast.vert").write_text(
        VERSION
        + FLOAT
        + """
uniform vec2 u_extent;
uniform mat4 u_matrix;
out vec2 coord;
void main(){
  vec2 uv=vec2(gl_VertexID==1?2.:0.,gl_VertexID==2?2.:0.);
  vec2 size=vec2(1920.,1080.);
  vec2 p=uv*u_extent+floor((size-u_extent)*.5);
  coord=(u_matrix*vec4(p/size,0.,1.)).xy;
  gl_Position=vec4(uv*2.-1.,0.,1.);
}
"""
    )
    (dest / "fast").write_text(
        EXT
        + """
in vec2 coord;
out vec4 frag_color;
void main(){frag_color=texture(u_frame,coord);}
"""
    )
    rgb = """uniform sampler2D u_frame;
uniform vec2 u_extent;
vec4 video(vec2 uv){return texture(u_frame,uv);}
"""
    (dest / "scatterRGB").write_text(
        (dest / "scatter").read_text().replace(EXT, VERSION + FLOAT + rgb)
    )
    (dest / "half").write_text(
        EXT
        + """
out vec4 frag_color;
void main(){frag_color=video((gl_FragCoord.xy*2.-64.)/u_extent);}
"""
    )
    (dest / "decimate").write_text(
        VERSION
        + FLOAT
        + """
uniform sampler2D u_src;
uniform vec2 u_dst;
out vec4 frag_color;
void main(){frag_color=texture(u_src,gl_FragCoord.xy/u_dst);}
"""
    )
