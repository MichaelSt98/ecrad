! The CPU coexistence entry has the native RADIATION_SCHEME signature, using
! the same TRADIATION type re-exported by RADIATION_SETUP_CPU.  Reuse the
! maintained interface rather than copying its long argument list.
#define RADIATION_SCHEME RADIATION_SCHEME_CPU
#define radiation_setup radiation_setup_cpu
#include "radiation_scheme.intfb.h"
#undef radiation_setup
#undef RADIATION_SCHEME
