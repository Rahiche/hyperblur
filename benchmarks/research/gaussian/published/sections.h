// Same fifth-order VYV poles as Recursive, factored into two biquads and
// one first-order stage. Simulate the boundary map on the cascade states.
struct Sections : Lines<double> {
    double g[3], b[5], boundary[5][5];
    Sections(int w, int h, int s) : Lines<double>(w, h, s) {
        C poles[3] = {C(.8643, 1.45389), C(1.61433, .83134), C(1.87504)};
        double lo = .1, hi = 10. * s;
        for (int i = 0; i < 64; i++) {
            double q = (lo + hi) / 2, v = 0;
            for (int j = 0; j < 3; j++) {
                C a = std::pow(poles[j], 1. / q);
                v += (j == 2 ? 2 : 4) * (a / ((a - 1.) * (a - 1.))).real();
            }
            if (v < s * s)
                lo = q;
            else
                hi = q;
        }
        for (int j = 0; j < 3; j++) {
            C a = std::pow(poles[j], -1. / hi);
            b[2 * j] = (j == 2 ? 1 : 2) * a.real();
            if (j < 2)
                b[2 * j + 1] = -std::norm(a);
            g[j] = 1. - b[2 * j] - (j == 2 ? 0. : b[2 * j + 1]);
        }
        for (int k = 0; k < 5; k++) {
            D f[5] = {}, a[5] = {};
            f[k] = vdupq_n_f64(1);
            vector<D> tail(32 * s);
            for (auto &v : tail)
                v = step({}, f);
            for (auto p = tail.rbegin(); p != tail.rend(); p++)
                step(*p, a);
            for (int j = 0; j < 5; j++)
                boundary[j][k] = a[j][0];
        }
    }
    D step(D x, D *a) {
        for (int i = 0; i < 2; i++) {
            x = mac(mac(x * g[i], a[2 * i + 1], b[2 * i + 1]), a[2 * i], b[2 * i]);
            a[2 * i + 1] = a[2 * i];
            a[2 * i] = x;
        }
        return a[4] = mac(x * g[2], a[4], b[4]);
    }
    void line(Pixel *p, int n) {
        for (int c = 0; c < 4; c += 2) {
            D f[5], a[5];
            D last = load(p[n - 1].v + c);
            for (auto &v : f)
                v = load(p[0].v + c);
            for (int j = 0; j < n; j++)
                store(p[j].v + c, step(load(p[j].v + c), f));
            for (int i = 0; i < 5; i++) {
                a[i] = last;
                for (int j = 0; j < 5; j++)
                    a[i] = mac(a[i], f[j] - last, boundary[i][j]);
            }
            for (int j = n - 1; j >= 0; j--)
                store(p[j].v + c, step(load(p[j].v + c), a));
        }
    }
    void apply(const byte *x, byte *y) override {
        passes(x, y, [&](Pixel *p, int n) { line(p, n); });
    }
};
