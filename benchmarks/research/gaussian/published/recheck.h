// Inserted only into the auxiliary build. Bind to the original point evaluator.
using Byte = byte;
struct {
    vector<double> kernel, tail;
} q;
int s, srcStride, checks;
const Byte *image;
#include "exact.inc"
void initCheck() {
    s = sigma / 4;
    srcStride = w * 4;
    int cut = 5 * sigma;
    q.kernel.resize(2 * cut + 1);
    q.tail.assign(cut + 1, 0.);
    double total = 0;
    for (int j = -cut; j <= cut; ++j)
        total += q.kernel[j + cut] = std::exp(-.5 * j * j / (sigma * sigma));
    for (auto &v : q.kernel)
        v /= total;
    for (int j = cut; j > 0; --j)
        q.tail[j - 1] = q.tail[j] + q.kernel[cut + j];
    checks = 0;
}
uint32_t recheck(const Byte *src, int x, int y, Pixel a) {
    image = src;
    for (int c = 0; c < 3; ++c) {
        if (std::abs(a.v[c] - std::floor(a.v[c]) - .5) < 1.e-5 && checks < w * h / 2048 + 120) {
            checks++;
            a.v[c] = sourcePoint(x, y, c) - 128.;
        }
    }
    return pack(a);
}
