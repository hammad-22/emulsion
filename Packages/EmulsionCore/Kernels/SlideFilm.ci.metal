// The film process's printing kernels for slide film, named <kernel>Slide (docs/ENGINE.md, "Slide film").
#include <CoreImage/CoreImage.h>
#include "SeededHash.h"
#define SLIDE_FILM
// The namespace keeps this copy's helper functions apart from the film kernels'.
namespace slideFilm {
#include "Emulsion.ci.metal"
}
