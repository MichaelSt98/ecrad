! Optional nested host ranges; GPU costs come from NVTX projection.
! No synchronization or calls are added when HAVE_NVTX is disabled.
#ifndef ECRAD_COMPONENT_RANGES_H
#define ECRAD_COMPONENT_RANGES_H
#ifdef HAVE_NVTX
#define ECRAD_PROFILE_START(name) call nvtxStartRange(name)
#define ECRAD_PROFILE_END call nvtxEndRange
#else
#define ECRAD_PROFILE_START(name)
#define ECRAD_PROFILE_END
#endif
#endif
