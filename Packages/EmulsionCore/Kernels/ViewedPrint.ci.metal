// The film and black-and-white printing kernels with the viewing stage, named <kernel>Viewed (docs/ENGINE.md, "Viewing").
#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
#define VIEWED_PRINT
// The namespace keeps this copy's helper functions apart from the other kernels'.
namespace viewedPrint {
#include "Emulsion.ci.metal"
}
