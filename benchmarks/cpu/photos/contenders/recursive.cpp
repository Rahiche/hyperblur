// External dependencies are built only in the optional benchmark directory.
#define cimg_display 0
#include "CImg.h"
#include <chrono>
#include <cstdio>
#include <cstring>
extern "C" {
#include <libavfilter/avfilter.h>
#include <libavfilter/buffersink.h>
#include <libavfilter/buffersrc.h>
#include <libavutil/cpu.h>
}

using Clock = std::chrono::steady_clock;
static double ms(Clock::time_point start) {
  return std::chrono::duration<double, std::milli>(Clock::now() - start)
      .count();
}

// Give the in-place recursions their preferred layouts. Planarization,
// copying the source and extracting the result are outside both timers.
extern "C" double vyv(float *planes, int w, int h, float sigma) {
  cimg_library::CImg<float> image(planes, w, h, 1, 3, true);
  auto start = Clock::now();
  image.blur(sigma, 1, true);
  return ms(start);
}

struct Graph {
  AVFilterGraph *graph = avfilter_graph_alloc();
  AVFilterContext *src = nullptr, *filter = nullptr, *sink = nullptr;
  int w, h;
  int64_t pts = 0;
  AVFrame *in = av_frame_alloc(), *out = av_frame_alloc();
  ~Graph() {
    av_frame_free(&in);
    av_frame_free(&out);
    avfilter_graph_free(&graph);
  }
  bool init(int width, int height, float sigma, int steps) {
    w = width;
    h = height;
    if (!graph || !in || !out)
      return false;
    graph->nb_threads = 1;
    graph->thread_type = 0;
    char spec[160], params[80];
    snprintf(spec, sizeof(spec),
             "video_size=%dx%d:pix_fmt=gbrp:time_base=1/30:pixel_aspect=1/1", w,
             h);
    snprintf(params, sizeof(params), "sigma=%.8g:steps=%d", sigma, steps);
    auto add = [&](AVFilterContext **ctx, const char *name, const char *args) {
      return avfilter_graph_create_filter(ctx, avfilter_get_by_name(name), name,
                                          args, nullptr, graph);
    };
    return add(&src, "buffer", spec) >= 0 &&
           add(&filter, "gblur", params) >= 0 &&
           add(&sink, "buffersink", nullptr) >= 0 &&
           avfilter_link(src, 0, filter, 0) >= 0 &&
           avfilter_link(filter, 0, sink, 0) >= 0 &&
           avfilter_graph_config(graph, nullptr) >= 0;
  }
  double apply(const uint8_t *data, uint8_t *result) {
    in->width = w;
    in->height = h;
    in->format = AV_PIX_FMT_GBRP;
    in->pts = pts++;
    if (av_frame_get_buffer(in, 64) < 0)
      return -1;
    for (int c = 0; c < 3; ++c)
      for (int y = 0; y < h; ++y)
        memcpy(in->data[c] + in->linesize[c] * y, data + (c * h + y) * w, w);
    auto start = Clock::now();
    if (av_buffersrc_add_frame(src, in) < 0 ||
        av_buffersink_get_frame(sink, out) < 0)
      return -1;
    double elapsed = ms(start);
    if (out->width != w || out->height != h || out->format != AV_PIX_FMT_GBRP)
      return -1;
    for (int c = 0; c < 3; ++c)
      for (int y = 0; y < h; ++y)
        memcpy(result + (c * h + y) * w, out->data[c] + out->linesize[c] * y,
               w);
    av_frame_unref(out);
    return elapsed;
  }
};

extern "C" Graph *ff_create(int w, int h, float sigma, int steps) {
  auto *p = new Graph;
  if (p->init(w, h, sigma, steps))
    return p;
  delete p;
  return nullptr;
}
extern "C" double ff_apply(Graph *p, const uint8_t *src, uint8_t *dst) {
  return p->apply(src, dst);
}
extern "C" void ff_free(Graph *p) { delete p; }
extern "C" int ff_avx2() { return !!(av_get_cpu_flags() & AV_CPU_FLAG_AVX2); }
