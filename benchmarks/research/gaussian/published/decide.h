int gate = 5, trueCount = 0;
double margin = 12.e-6, inner = 5.e-6;
int strategy = 0;
std::vector<std::array<double, 7>> trace;

public:
void select(int i) {
    strategy = i;
    if (i == 6 || i >= 12)
        dual->prepare4();
    if (i != 4 && i != 5 && i != 6 && i != 10 && i != 12)
        dual->smoothFit(q.kernel);
    if (i == 15) {
        gate = 3;
        margin = 6.e-6;
        inner = 1.5e-6;
    }
    if (i == 0 || i == 2) {
        gate = 7;
        margin = 20.e-6;
        inner = 9.e-6;
    }
    if (i == 3) {
        gate = 3;
        margin = 6.e-6;
        inner = 1.5e-6;
    }
    if (i == 4) {
        gate = 3;
        margin = 6.e-6;
        inner = 0;
    }
    if (i == 8) {
        margin = inner = 10.e-6;
    }
    if (i == 9) {
        gate = 3;
        margin = inner = 3.e-6;
    }
    if (i == 10) {
        gate = 3;
        margin = inner = 0;
    }
    if (i == 11) {
        gate = 5;
        margin = 8.e-6;
        inner = 3.e-6;
    }
    if (s < 16 && i != 4) {
        inner = margin;
    }
}
int dump(double *dst) {
    if (!trace.empty())
        std::memcpy(dst, trace.data(), trace.size() * sizeof(trace[0]));
    return trace.size();
}

private:
__attribute__((noinline)) void fix(Byte *row, int col, int y, float v = 0) {
    if (budget <= 0)
        return;
    budget--;
    int x = col / 4, c = col % 4;
    auto near = [](double z, double r) { return std::abs(z - std::floor(z) - .5) < r; };
    double e;
    bool skipCoarse = (strategy == 7 && s >= 16);
    double out = skipCoarse ? 0 : dual->eval(x, y, c, e, true);
    double z0 = out, z1 = out, z2 = out;
    if (!strategy ||
        ((skipCoarse || near(out, margin)) && (skipCoarse || directCount < w * h / 2048 + 120))) {
        directCount++;
        if (s >= 16 && strategy != 8 && strategy != 9)
            out = dual->eval(x, y, c, e, true, true);
        z1 = out;
        if (!strategy || (near(out, inner) && edgeQueries < w * h / 8192 + 30)) {
            edgeQueries++;
            if (strategy == 5) {
                trueCount++;
                out = sourcePoint(x, y, c);
            } else if (strategy == 6) {
                out = dual->query4(x, y, c, false);
            } else {
                if (strategy >= 12) {
                    out = dual->query4(x, y, c, false);
                    if (!near(out, strategy >= 14 ? .5e-6 : 1.5e-6)) {
                        row[col] = Byte(std::clamp(out + .5, 0., 255.));
                        return;
                    }
                    if (strategy == 12) {
                        trueCount++;
                        row[col] = Byte(std::clamp(sourcePoint(x, y, c) + .5, 0., 255.));
                        return;
                    }
                }
                double q4 = dual->query4(x, y, c, true);
                out = q4 + dual->stripes(image, srcStride, x, y, c, q.kernel);
                z2 = out;
                if (near(out, s >= 16 ? 1.e-8 : (s == 12 ? 6.e-8 : 6.e-7))) {
                    trueCount++;
                    out = sourcePoint(x, y, c);
                }
            }
        }
    }
    if (!strategy)
        trace.push_back({double(x), double(y), double(c), 128. + v, z0, z1, z2});
    row[col] = Byte(std::clamp(out + .5, 0., 255.));
}
