// imgdiff a.png b.png [x0,y0,x1,y1] [diff.png]
//
// Compares two images of the same size inside an optional rectangle and prints the mean, median,
// 99th percentile and largest absolute difference per pixel (largest of the three channels, in
// 0–255 steps), the mean signed difference per channel (b − a, so a color shift shows up), and the
// share of pixels off by more than 2. With diff.png, writes |b − a| × 16 as an image.
// Used to check renders: two identical runs, before/after a change, Metal against Vulkan.

#define STB_IMAGE_IMPLEMENTATION
#include "stb_image.h"
#define STB_IMAGE_WRITE_IMPLEMENTATION
#include "stb_image_write.h"

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <vector>

int main(int argc, char** argv) {
    if (argc < 3) {
        std::fprintf(stderr, "usage: imgdiff a.png b.png [x0,y0,x1,y1] [diff.png]\n");
        return 2;
    }
    int w = 0, h = 0, n = 0, w2 = 0, h2 = 0;
    unsigned char* a = stbi_load(argv[1], &w, &h, &n, 4);
    unsigned char* b = stbi_load(argv[2], &w2, &h2, &n, 4);
    if (!a || !b) {
        std::fprintf(stderr, "cannot read %s\n", !a ? argv[1] : argv[2]);
        return 2;
    }
    if (w != w2 || h != h2) {
        std::fprintf(stderr, "sizes differ: %dx%d and %dx%d\n", w, h, w2, h2);
        return 2;
    }
    int x0 = 0, y0 = 0, x1 = w, y1 = h;
    if (argc > 3) std::sscanf(argv[3], "%d,%d,%d,%d", &x0, &y0, &x1, &y1);
    x0 = std::clamp(x0, 0, w); x1 = std::clamp(x1, x0, w);
    y0 = std::clamp(y0, 0, h); y1 = std::clamp(y1, y0, h);

    std::vector<int> diffs;
    std::vector<unsigned char> out(size_t(w) * h * 4, 0);
    double signedSum[3] = {0, 0, 0};
    long over2 = 0;
    for (int y = y0; y < y1; y++) {
        for (int x = x0; x < x1; x++) {
            size_t i = (size_t(y) * w + x) * 4;
            int m = 0;
            for (int c = 0; c < 3; c++) {
                int d = int(b[i + c]) - int(a[i + c]);
                signedSum[c] += d;
                m = std::max(m, std::abs(d));
                out[i + c] = (unsigned char)std::min(std::abs(d) * 16, 255);
            }
            out[i + 3] = 255;
            diffs.push_back(m);
            if (m > 2) over2++;
        }
    }
    if (diffs.empty()) {
        std::fprintf(stderr, "empty rectangle\n");
        return 2;
    }
    double count = double(diffs.size()), sum = 0;
    for (int d : diffs) sum += d;
    std::sort(diffs.begin(), diffs.end());
    std::printf("rect %d,%d-%d,%d  mean %.2f  p50 %d  p99 %d  max %d  signed(b-a) r %.2f g %.2f b %.2f  >2: %.2f%%\n",
                x0, y0, x1, y1, sum / count, diffs[diffs.size() / 2], diffs[size_t(count * 0.99)], diffs.back(),
                signedSum[0] / count, signedSum[1] / count, signedSum[2] / count, 100.0 * double(over2) / count);
    if (argc > 4) stbi_write_png(argv[4], w, h, 4, out.data(), w * 4);
    stbi_image_free(a);
    stbi_image_free(b);
    return 0;
}
