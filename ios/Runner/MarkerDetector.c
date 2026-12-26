#include "MarkerDetector.h"
#include <math.h>
#include <stdlib.h>

// OpenCV DICT_4X4_50. The top left interior bit is the most significant.
static const uint16_t codes[50] = {
    0xb532,0x0f9a,0x332d,0x9946,0x549e,0x79cd,0x9e2e,0xc4f2,0xfeda,0xcf56,
    0xf991,0x11a7,0x0eb7,0x2a0f,0x24b1,0x263e,0x4665,0x6600,0x6c5e,0x76af,
    0x868b,0xb02b,0xccd5,0xdd82,0xfe47,0x9471,0xace4,0xa554,0x2123,0x346f,
    0x4415,0x57b2,0x9ecf,0xf0cb,0x08ae,0x0929,0x1875,0x04ff,0x0df6,0x1c5a,
    0x1718,0x2a28,0x328c,0x38b2,0x24e8,0x2eeb,0x2d3f,0x4b64,0x502e,0x5013
};

static float distance2(LSPoint a, LSPoint b) {
    float dx = a.x-b.x, dy = a.y-b.y;
    return dx*dx + dy*dy;
}

static int decode(const uint8_t *gray, int w, int h, const LSPoint *q) {
    // Project the unit square onto the detected quadrilateral.
    float ax = q[1].x-q[2].x, ay = q[1].y-q[2].y;
    float bx = q[3].x-q[2].x, by = q[3].y-q[2].y;
    float ex = q[0].x-q[1].x+q[2].x-q[3].x, ey = q[0].y-q[1].y+q[2].y-q[3].y;
    float det = ax*by-bx*ay;
    if (fabsf(det) < 120) return -1;
    float g = (ex*by-bx*ey)/det, k = (ax*ey-ex*ay)/det;
    int bits[6][6], white = 0, black = 0;
    for (int j = -1; j <= 6; j++) for (int i = -1; i <= 6; i++) {
        int outside = i < 0 || j < 0 || i == 6 || j == 6;
        if ((i < 0 || i == 6) && (j < 0 || j == 6)) continue;
        float u = (i+.5f)/6, v = (j+.5f)/6;
        float z = 1+g*u+k*v;
        if (z < .2f) return -1;
        float a = u*(1+g)/z, b = v*(1+k)/z;
        int x = (int)roundf(q[0].x*(1-a-b) + q[1].x*a + q[3].x*b);
        int y = (int)roundf(q[0].y*(1-a-b) + q[1].y*a + q[3].y*b);
        if (x < 0 || y < 0 || x >= w || y >= h) return -1;
        int value = gray[y*w+x];
        if (outside) white += value;
        else {
            bits[j][i] = value;
            if (!i || !j || i == 5 || j == 5) black += value;
        }
    }
    white /= 24;
    black /= 20;
    if (white-black < 45) return -1;
    int threshold = (white+black)/2;
    for (int j = 0; j < 6; j++) for (int i = 0; i < 6; i++) {
        if ((!i || !j || i == 5 || j == 5) && bits[j][i] > threshold) return -1;
    }
    // Require an exact code. Small, blurred or damaged sheets should be retried.
    for (int r = 0; r < 4; r++) {
        int code = 0;
        for (int j = 1; j <= 4; j++) for (int i = 1; i <= 4; i++) {
            int x = i, y = j;
            for (int n = 0; n < r; n++) { int t = x; x = 5-y; y = t; }
            code = 2*code + (bits[y][x] > threshold);
        }
        for (int id = 0; id < 50; id++) if (code == codes[id]) return id;
    }
    return -1;
}

static int quadrilateral(const int *pixels, int count, int w, LSPoint *q) {
    // Find a long diagonal and the most distant point on either side.
    LSPoint start = {(float)(pixels[0]%w), (float)(pixels[0]/w)};
    for (int step = 0; step < 2; step++) {
        float best = -1;
        for (int i = 0; i < count; i++) {
            LSPoint p = {(float)(pixels[i]%w), (float)(pixels[i]/w)};
            float d = distance2(start,p);
            if (d > best) { best = d; q[step*2] = p; }
        }
        start = q[step*2];
    }
    float left = 0, right = 0;
    for (int i = 0; i < count; i++) {
        LSPoint p = {(float)(pixels[i]%w), (float)(pixels[i]/w)};
        float cross = (q[2].x-q[0].x)*(p.y-q[0].y) - (q[2].y-q[0].y)*(p.x-q[0].x);
        if (cross < left) { left = cross; q[1] = p; }
        if (cross > right) { right = cross; q[3] = p; }
    }
    if (left >= 0 || right <= 0 || right-left < 648) return 0;
    float minSide = 1e9f, maxSide = 0;
    for (int i = 0; i < 4; i++) {
        float d = distance2(q[i], q[(i+1)%4]);
        minSide = fminf(minSide,d);
        maxSide = fmaxf(maxSide,d);
    }
    return minSide >= 144 && maxSide <= 3*minSide;
}

int32_t LSDetectMarkers(const uint8_t *luma, int32_t iw, int32_t ih, int32_t stride,
                        int32_t w, int32_t h, LSMarker *out, int32_t capacity) {
    if (!luma || !out || capacity < 1 || w < 20 || h < 20 || w > 1024 || h > 1024 ||
        iw < w || ih < h || iw > 16384 || ih > 16384 || stride < iw) return 0;
    int n = w*h, found = 0;
    uint8_t *gray = malloc((size_t)n*2);
    int *queue = malloc((size_t)n*sizeof(int));
    if (!gray || !queue) { free(gray); free(queue); return 0; }
    uint8_t *dark = gray+n;
    for (int y = 0; y < h; y++) {
        const uint8_t *row = luma + (size_t)((2*y+1)*ih/(2*h))*stride;
        for (int x = 0; x < w; x++) gray[y*w+x] = row[(2*x+1)*iw/(2*w)];
    }
    const int neighbors[4] = {1,-1,w,-w};
    for (int threshold = 70; threshold <= 190 && found < capacity; threshold += 60) {
        for (int i = 0; i < n; i++) dark[i] = gray[i] < threshold;
        for (int seed = 0; seed < n && found < capacity; seed++) {
            if (!dark[seed]) continue;
            int count = 1, clipped = 0;
            queue[0] = seed;
            dark[seed] = 0;
            for (int i = 0; i < count; i++) {
                int p = queue[i];
                if (p < w || p >= n-w || p%w == 0 || p%w == w-1) { clipped = 1; continue; }
                for (int k = 0; k < 4; k++) {
                    int next = p+neighbors[k];
                    if (dark[next]) { dark[next] = 0; queue[count++] = next; }
                }
            }
            LSMarker hit = {0};
            if (clipped || count < 160 || !quadrilateral(queue,count,w,hit.corners)) continue;
            hit.markerID = decode(gray,w,h,hit.corners);
            if (hit.markerID < 0) continue;
            int repeat = 0;
            for (int j = 0; j < found; j++) {
                // Merge threshold passes, keeping spatially separate copies for duplicate warnings.
                for (int k = 0; k < 4; k++) {
                    if (distance2(hit.corners[0],out[j].corners[k]) < 25) repeat = 1;
                }
            }
            if (!repeat) out[found++] = hit;
        }
    }
    free(queue);
    free(gray);
    return found;
}
