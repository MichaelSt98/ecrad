! (C) Copyright 2026 ECMWF. Licensed under Apache 2.0.
program omp_tripleclouds_regions
  use parkind1, only : jprb
  use omp_lib, only : omp_is_initial_device
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use radiation_regions, only : calc_region_properties, calc_tripleclouds_regions_acc
  use radiation_overlap, only : calc_overlap_matrices, calc_tripleclouds_overlap_acc
  implicit none
  integer, parameter :: ncol=7, nlev=4, first=2, last=6
  real(jprb), parameter :: threshold=0.01_jprb
  real(jprb) :: fraction(ncol,nlev), fsd(ncol,nlev)
  real(jprb) :: reference(3,nlev,first:last), result(3,nlev,first:last)
  real(jprb) :: ref_scale(2:3,nlev,first:last), result_scale(2:3,nlev,first:last)
  real(jprb) :: overlap(ncol,nlev-1), cover(ncol), ref_cover(ncol)
  real(jprb) :: u(3,3,nlev+1,first:last), v(3,3,nlev+1,first:last)
  real(jprb) :: ref_u(3,3,nlev+1,first:last), ref_v(3,3,nlev+1,first:last)
  integer :: col, lev, mode, pass, beta_mode
  logical :: on_host, gamma, beta

  !$omp target map(from:on_host)
  on_host = omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'device execution required'
  do lev=1,nlev
    do col=1,ncol
      fraction(col,lev) = real(mod(col+lev,6),jprb)*0.15_jprb
      fsd(col,lev) = real(col+lev,jprb)*0.4_jprb
    enddo
  enddo
  fraction(first,1) = threshold*0.5_jprb
  overlap = 0.6_jprb
  overlap(3,2) = -0.5_jprb
  !$omp target data map(to:fraction,fsd,overlap) map(alloc:result,result_scale,u,v,cover)
  do pass=1,2
    if (pass == 2) then
      fraction = fraction*0.7_jprb
      fsd = fsd+0.2_jprb
      !$omp target update to(fraction,fsd)
    endif
    do mode=1,2
      gamma = mode == 2
      call calc_region_properties(nlev,3,first,last,gamma,fraction,fsd,reference,ref_scale,threshold)
      call calc_tripleclouds_regions_acc(nlev,first,last,gamma,fraction,fsd,result,result_scale,threshold)
      !$omp target update from(result,result_scale)
      if (.not. all(ieee_is_finite(result)) .or. .not. all(ieee_is_finite(result_scale))) &
           & error stop 'nonfinite Tripleclouds region output'
      if (maxval(abs(reference-result)) > 100.0_jprb*epsilon(1.0_jprb)) &
           & error stop 'Tripleclouds region fractions mismatch'
      if (maxval(abs(ref_scale-result_scale)) > 100.0_jprb*epsilon(1.0_jprb)) &
           & error stop 'Tripleclouds optical scaling mismatch'
      do beta_mode=1,2
        beta = beta_mode == 2
        call calc_overlap_matrices(nlev,3,first,last,reference,overlap,ref_u,ref_v, &
             & 0.5_jprb,threshold,ref_cover,beta)
        call calc_tripleclouds_overlap_acc(nlev,first,last,result,overlap,u,v, &
             & 0.5_jprb,threshold,beta,cover)
        !$omp target update from(u,v,cover)
        if (.not. all(ieee_is_finite(u)) .or. .not. all(ieee_is_finite(v)) .or. &
             & .not. all(ieee_is_finite(cover(first:last)))) error stop 'nonfinite Tripleclouds overlap output'
        if (maxval(abs(ref_u-u)) > 200.0_jprb*epsilon(1.0_jprb)) &
             & error stop 'Tripleclouds U overlap mismatch'
        if (maxval(abs(ref_v-v)) > 200.0_jprb*epsilon(1.0_jprb)) &
             & error stop 'Tripleclouds V overlap mismatch'
        if (maxval(abs(ref_cover(first:last)-cover(first:last))) > 200.0_jprb*epsilon(1.0_jprb)) &
             & error stop 'Tripleclouds cloud cover mismatch'
      enddo
    enddo
  enddo
  !$omp end target data
end program omp_tripleclouds_regions
