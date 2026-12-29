// The photo-paper kernels with the viewing stage, named <kernel>PaperViewed (docs/ENGINE.md, "Viewing").
#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
#define REFLECTION_PRINT
#define VIEWED_PRINT
// The namespace keeps this copy's helper functions apart from the other kernels'.
namespace viewedReflectionPrint {
#include "Emulsion.ci.metal"
}
