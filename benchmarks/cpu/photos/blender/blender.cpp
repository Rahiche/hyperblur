// SPDX-License-Identifier: GPL-2.0-or-later
// Standalone, serial, host-memory support for the upstream compositor CPU kernel.
#include <algorithm>
#include <cmath>
#include <span>
#include <vector>
#include <memory>
#include <cassert>
#include <cstring>
using namespace std;
using int2=int __attribute__((ext_vector_type(2)));
using int4=int __attribute__((ext_vector_type(4)));
using float2=float __attribute__((ext_vector_type(2)));
using float4=float __attribute__((ext_vector_type(4)));
using Color=float4;
#define ELEM(x,y,z) ((x)==(y)||(x)==(z))
#define int2(...) ((int2){__VA_ARGS__})
// Clang's vector equality returns a mask. Supply scalar equality at call sites.
template<typename T>using Array=vector<T>;
template<typename T>using Span=span<T>;
namespace math {
using std::min;using std::max;using std::clamp;
inline int2 min(int2 a,int2 b){return __builtin_elementwise_min(a,b);}
inline float2 min(float2 a,float2 b){return __builtin_elementwise_min(a,b);}
inline float2 max(float2 a,float2 b){return __builtin_elementwise_max(a,b);}
inline int4 clamp(int4 x,int4 lo,int4 hi){return __builtin_elementwise_min(hi,__builtin_elementwise_max(lo,x));}
}
template<class F>inline void parallel_for(int2 sz,F f){for(int y=0;y<sz.y;y++)for(int x=0;x<sz.x;x++)f(int2(x,y));}
struct Domain{int2 data_size,display_size;};
struct Result {
 Domain dom={};float4* ptr=nullptr;shared_ptr<float4[]> owned;
 const Domain& domain()const{return dom;}
 void share_data(const Result& a){*this=a;}
 void reset(){owned.reset();ptr=nullptr;}
 void allocate_texture(int2 sz){
   dom={sz,sz}; if(!ptr){owned.reset(new float4[sz.x*sz.y]);ptr=owned.get();}
 }
 void allocate_texture(const Domain& d){allocate_texture(d.data_size);}
 template<class T>inline T load_pixel(int2 q) const{return ptr[q.x+q.y*dom.data_size.x];}
 template<class T>inline T load_pixel_zero(int2 q) const{
   return (unsigned(q.x)>=unsigned(dom.data_size.x)||unsigned(q.y)>=unsigned(dom.data_size.y))?T(0):load_pixel<T>(q);
 }
 inline void store_pixel(int2 q,float4 v){ptr[q.x+q.y*dom.data_size.x]=v;}
};
enum class ResultType{Color};
struct Context{Result create_result(ResultType){return {};}};
inline int2 make2(int x){return (int2)x;}
inline int2 make2(int x,int y){return (int2){x,y};}
inline int2 make2(int2 q){return q;}
inline int4 make4(int x){return (int4)x;}
inline int4 make4(int a,int b,int c,int d){return (int4){a,b,c,d};}
inline float2 vec2(float x){return (float2)x;}
inline float2 vec2(int2 x){return __builtin_convertvector(x,float2);}
inline float2 vec2(float x,float y){return (float2){x,y};}
inline float4 vec4(float x){return (float4)x;}
inline float4 vec4(float4 x){return x;}
inline float4 vec4(float a,float b,float c,float d){return (float4){a,b,c,d};}
inline bool eq(int2 a,int2 b){return a.x==b.x&&a.y==b.y;}
#undef int2
#define int2(...) make2(__VA_ARGS__)
#define float2(...) vec2(__VA_ARGS__)
#define int4(...) make4(__VA_ARGS__)
#define float4(...) vec4(__VA_ARGS__)
#include "cpu.inc"
extern "C" void blender(float4* in,float4* out,int w,int h,float s){
 Context context;int2 sz=int2(w,h);
 Result x{{sz,sz},in,{}}, y{{sz,sz},out,{}};
 do_blur(context,x,y,float2(3*s));
 assert(y.ptr==out);
}
