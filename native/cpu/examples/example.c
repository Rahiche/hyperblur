#include <hyperblur.h>
#include <stdio.h>

int main(void) {
    enum { width = 257, height = 129, stride = 4 * width + 4 };
    static uint8_t image[height][stride];
    for (int y = 0; y < height; ++y) {
        for (int x = 0; x < width; ++x) {
            image[y][4 * x] = x < width / 2 ? 0 : 255;
            image[y][4 * x + 3] = 255;
        }
    }
    hyperblur_plan *plan = NULL;
    int status = hyperblur_plan_create(width, height, 64.0, &plan);
    if (status == HYPERBLUR_OK)
        status = hyperblur_apply(plan, image[0], stride, image[0], stride);
    hyperblur_plan_destroy(plan);
    if (status != HYPERBLUR_OK) {
        fprintf(stderr, "%s\n", hyperblur_status_string(status));
        return 1;
    }
    int center = image[height / 2][4 * (width / 2)];
    printf("Red at the blurred edge = %d\n", center);
    return center < 124 || center > 132;
}
