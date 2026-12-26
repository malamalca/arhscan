#pragma once
#include <stdint.h>

typedef struct { float x, y; } LSPoint;
typedef struct {
    int32_t markerID;
    LSPoint corners[4];
} LSMarker;

// Sample the camera's Y plane at the same pixel centers as the depth recorder.
// Results are in depth pixel coordinates, clockwise from any marker corner.
int32_t LSDetectMarkers(const uint8_t *luma, int32_t imageWidth, int32_t imageHeight,
                        int32_t stride, int32_t width, int32_t height,
                        LSMarker *out, int32_t capacity);
