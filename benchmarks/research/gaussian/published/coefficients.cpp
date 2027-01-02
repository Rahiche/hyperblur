// Export the exact binary64 masks from the scratch build's fit for an offline
// integer error bound. Never link this program into the measured library.
#include "experiment.cpp"
int main() {
    std::puts("sigma,phase,kind,offset,hex");
    for (int s : {32, 48, 64, 80, 96}) {
        int cut = 5 * s;
        std::vector<double> g;
        double total = 0;
        for (int i = -cut; i <= cut; i++) {
            g.push_back(std::exp(-.5 * (i / double(s)) * (i / double(s))));
            total += g.back();
        }
        for (double &v : g)
            v /= total;
        hb::Spline<6> op(64, 64, s / 4, s, 16, 16, false, true, true);
        op.smoothFit(g);
        for (int i = -cut; i <= cut; i++)
            std::printf("%d,-1,target,%d,%a\n", s, i, g[cut + i]);
        for (int p = 0; p < 4; p++) {
            auto &m = op.smoothRules[p];
            for (int i = 0; i < int(m.tap.size()); i++)
                std::printf("%d,%d,mask,%d,%a\n", s, p, (i - m.center) * 4 - p, m.tap[i]);
            for (auto &side : op.halo[p])
                for (int i = 0; i < 19; i++)
                    std::printf("%d,%d,strip,%d,%a\n", s, p, side.offset + i, side.v[i]);
        }
    }
}
