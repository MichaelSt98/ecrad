! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Check the namespaced CPU cloud overlap helper with a partial column range.
program cpu_overlap
  use parkind1, only : jpim, jprb
  use yoecld, only : rdecorr_cf, rdecorr_cw
  implicit none
  integer, parameter :: ncol=7, first=2, last=6
  real(jprb) :: latitude(ncol), edge(ncol), water(ncol), ratio
  integer :: mode

#if defined(OMPGPU) || defined(ACCGPU)
#define CPU_OVERLAP CLOUD_OVERLAP_DECORR_LEN_CPU
#else
#define CPU_OVERLAP CLOUD_OVERLAP_DECORR_LEN
#endif
  interface
    subroutine CPU_OVERLAP(kidia,kfdia,klon,pgemu,kdecolat,edge,water,ratio)
      use parkind1, only : jpim, jprb
      integer(jpim), intent(in) :: kidia,kfdia,klon,kdecolat
      real(jprb), intent(in) :: pgemu(klon)
      real(jprb), intent(out) :: edge(klon), water(klon), ratio
    end subroutine CPU_OVERLAP
  end interface

  latitude = [-0.9_jprb,-0.75_jprb,-0.3_jprb,0.0_jprb,0.3_jprb,0.75_jprb,0.9_jprb]
  do mode=0,2
    edge = -1.0_jprb
    water = -1.0_jprb
    call CPU_OVERLAP(first,last,ncol,latitude,mode,edge,water,ratio)
    if (edge(1) /= -1.0_jprb .or. edge(ncol) /= -1.0_jprb .or. &
         & water(1) /= -1.0_jprb .or. water(ncol) /= -1.0_jprb) error stop 'Inactive columns changed'
    if (any(edge(first:last) <= 0.0_jprb)) error stop 'Invalid overlap length'
    if (mode == 0) then
      if (any(edge(first:last) /= rdecorr_cf) .or. any(water(first:last) /= rdecorr_cw)) &
           & error stop 'Constant overlap differs'
    else
      if (ratio /= 0.5_jprb .or. any(water(first:last) /= 0.5_jprb*edge(first:last))) &
           & error stop 'Latitude-dependent overlap differs'
    end if
  end do
end program cpu_overlap
