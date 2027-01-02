// Consume each band as a sliding window of ten filtered rows. Duplicate
// the row addresses (not the data) to keep the inner loop contiguous.
template <bool tent>
void ring_project(const uint8_t *x, int w, int h, float *dest, int pitch,
                  int n) {
  int nx = w / 16, ny = (h + 15) / 16;
  bands(n, ny + 4, [&](int start, int end) {
    std::unique_ptr<F[]> mem(new F[10 * pitch + w / 4 + 24]);
    F *row = mem.get() + 10 * pitch + 12;
    F *slots[20];
    for (int i = 0; i < 10; i++)
      slots[i] = slots[i + 10] = mem.get() + pitch * i;
    int j = 4 * (start - 2) - 3, index = 0;
    for (int i = start; i < end; i++) {
      int next = 4 * (i - 2) + 7;
      for (; j < next; j++) {
        F *dst = slots[index];
        if constexpr (tent)
          tent4(x, w, h, std::clamp(j, -1, ny*4), row);
        else
          cells<4>(x, w, h, j, row);
        for (int k = 1; k < 12; k++) {
          row[-1 - k] = row[-1];
          row[w / 4 + k] = row[w / 4];
        }
        for (int k = 0; k < nx + 4; k++)
          dst[k] = fold<4>(row + 4 * (k - 2) - 3, 1);
        if (++index == 10)
          index = 0;
      }
      auto p = slots + index;
      auto out = dest + 4 * pitch * i;
      for (int k = 0; k < nx + 4; k++) {
        F v = p[0][k] + p[9][k];
        v = vfmaq_n_f32(v, p[1][k] + p[8][k], 3.f);
        v = vfmaq_n_f32(v, p[2][k] + p[7][k], 6.f);
        v = vfmaq_n_f32(v, p[3][k] + p[6][k], 10.f);
        v = vfmaq_n_f32(v, p[4][k] + p[5][k], 12.f);
        vst1q_f32(out + 4 * k, v * (1.f / 64));
      }
      std::fill(out + 4 * (nx + 4), out + 4 * pitch, 0.f);
    }
  });
}
