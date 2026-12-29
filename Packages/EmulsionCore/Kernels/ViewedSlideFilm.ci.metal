// The slide kernels with the viewing stage, named <kernel>SlideViewed (docs/ENGINE.md, "Viewing").
#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
#define SLIDE_FILM
#define VIEWED_PRINT
// The namespace keeps this copy's helper functions apart from the other kernels'.
namespace viewedSlideFilm {
#include "Emulsion.ci.metal"
}
