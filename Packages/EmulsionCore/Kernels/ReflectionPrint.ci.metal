// The film process's printing kernels on photo paper, named <kernel>Paper (docs/ENGINE.md, "Reflection print").
#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
#define REFLECTION_PRINT
// The namespace keeps this copy's helper functions apart from the film kernels'.
namespace reflectionPrint {
#include "Emulsion.ci.metal"
}
