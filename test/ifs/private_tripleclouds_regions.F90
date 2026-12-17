! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_regions
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_regions, only : calc_region_properties
#ifdef TEST_DONOR
  use radiation_regions, only : calc_tripleclouds_regions_acc, calc_tripleclouds_cloud_flags_acc
#else
  use radiation_tripleclouds_regions_acc, only : calc_tripleclouds_regions_acc, calc_tripleclouds_cloud_flags_acc
#endif
  use radiation_cloud, only : cloud_type
  implicit none
  integer, parameter :: ncol=5,nlev=4,first=2,last=4
  real(jprb) :: fraction(ncol,nlev), fsd(ncol,nlev)
  real(jprb) :: host_frac(3,nlev,first:last), dev_frac(3,nlev,first:last)
  real(jprb) :: host_scale(2:3,nlev,first:last), dev_scale(2:3,nlev,first:last)
  real(jprb) :: tol
  integer :: i,j,mode,on_host, snapshot_unit
  logical :: gamma
  logical :: clear(0:nlev+1,first:last),expected_clear(0:nlev+1,first:last)
  integer :: top(first:last),expected_top(first:last)
  type(cloud_type) :: cloud
  open(newunit=snapshot_unit,file='device-snapshot.bin',status='replace',access='stream',form='unformatted')
  do j=1,nlev
    do i=1,ncol
      fraction(i,j)=0.1_jprb*real(mod(i+j,9),jprb)
      fsd(i,j)=0.3_jprb*real(i+j,jprb)
    end do
  end do
  fraction(2,1)=0.0_jprb
  fraction(3,1)=0.0005_jprb
  fsd(4,4)=5.0_jprb
  tol=100.0_jprb*epsilon(1.0_jprb)
  !$acc enter data copyin(fraction,fsd) create(dev_frac,dev_scale)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'
  do mode=1,2
    gamma=mode == 2
    call calc_region_properties(nlev,3,first,last,gamma,fraction,fsd,host_frac,host_scale,0.001_jprb)
    call calc_tripleclouds_regions_acc(nlev,first,last,gamma,fraction,fsd,dev_frac,dev_scale,0.001_jprb)
    !$acc update host(dev_frac,dev_scale) async(1)
    !$acc wait(1)
    if (.not. all(ieee_is_finite(host_frac)) .or. .not. all(ieee_is_finite(dev_frac)) .or. &
         & .not. all(ieee_is_finite(host_scale)) .or. .not. all(ieee_is_finite(dev_scale))) &
         & error stop 'nonfinite region values'
    if (maxval(abs(dev_frac-host_frac)) > tol) error stop 'region fraction mismatch'
    if (maxval(abs(dev_scale-host_scale)) > tol*maxval(abs(host_scale))) error stop 'region scaling mismatch'
    write(snapshot_unit) dev_frac,dev_scale
  end do
  !$acc exit data delete(fraction,fsd,dev_frac,dev_scale)

  ! Match the solver's data region when cloud arrays are not already mapped.
  allocate(cloud%fraction(ncol,nlev), cloud%fractional_std(ncol,nlev))
  cloud%fraction = fraction
  cloud%fractional_std = fsd
  call calc_region_properties(nlev,3,first,last,.true.,fraction,fsd,host_frac,host_scale,0.001_jprb)
  !$acc data copyin(cloud%fraction, cloud%fractional_std) create(dev_frac,dev_scale)
  call calc_tripleclouds_regions_acc(nlev,first,last,.true.,cloud%fraction,cloud%fractional_std, &
       & dev_frac,dev_scale,0.001_jprb)
  !$acc update host(dev_frac,dev_scale) async(1)
  !$acc wait(1)
  !$acc end data
  if (.not. all(ieee_is_finite(host_frac)) .or. .not. all(ieee_is_finite(dev_frac)) .or. &
       & .not. all(ieee_is_finite(host_scale)) .or. .not. all(ieee_is_finite(dev_scale))) &
       & error stop 'nonfinite unmapped region values'
  if (maxval(abs(dev_frac-host_frac)) > tol) error stop 'unmapped region fraction mismatch'
  if (maxval(abs(dev_scale-host_scale)) > tol*maxval(abs(host_scale))) error stop 'unmapped region scaling mismatch'
  write(snapshot_unit) dev_frac,dev_scale
  deallocate(cloud%fraction, cloud%fractional_std)

  ! All-clear, mixed and tiny-positive fractions; the mask uses zero, not the
  ! PDF threshold. Non-unit bounds, sentinels and stale host values are checked.
  do mode=1,3
    fraction=0.0_jprb
    if (mode == 2) then
      fraction(first,2)=0.4_jprb
      fraction(first+1,1)=0.1_jprb
      fraction(last,nlev)=0.8_jprb
    else if (mode == 3) then
      fraction=0.5_jprb*epsilon(1.0_jprb)
    end if
    expected_clear=.true.
    expected_top=nlev+1
    do i=first,last
      do j=nlev,1,-1
        expected_clear(j,i)=fraction(i,j) <= 0.0_jprb
        if (.not. expected_clear(j,i)) expected_top(i)=j
      end do
    end do
    !$acc enter data copyin(fraction) create(clear,top)
    fraction=-777.0_jprb
    call calc_tripleclouds_cloud_flags_acc(nlev,first,last,fraction,clear,top)
    !$acc update host(clear,top) async(1)
    !$acc wait(1)
    if (any(clear .neqv. expected_clear)) error stop 'device cloud-mask mismatch'
    if (any(top /= expected_top)) error stop 'device cloud-top mismatch'
    write(snapshot_unit) clear,top
    ! Exercise the SW interface with no cloud-top output, reusing mappings.
    !$acc serial present(clear) async(1)
    clear=.false.
    !$acc end serial
    call calc_tripleclouds_cloud_flags_acc(nlev,first,last,fraction,clear)
    !$acc update host(clear) async(1)
    !$acc wait(1)
    if (any(clear .neqv. expected_clear)) error stop 'optional-top cloud-mask mismatch'
    write(snapshot_unit) clear
    ! Update model values on device while keeping the same mapping and stale
    ! host copy: the next call must not retain the previous classification.
    !$acc parallel loop collapse(2) present(fraction) async(1)
    do j=1,nlev
      do i=1,ncol
        fraction(i,j)=0.0_jprb
      end do
    end do
    !$acc end parallel loop
    !$acc serial present(fraction) async(1)
    fraction(last,nlev)=0.25_jprb
    !$acc end serial
    expected_clear=.true.
    expected_clear(nlev,last)=.false.
    expected_top=nlev+1
    expected_top(last)=nlev
    call calc_tripleclouds_cloud_flags_acc(nlev,first,last,fraction,clear,top)
    !$acc update host(clear,top) async(1)
    !$acc wait(1)
    if (any(clear .neqv. expected_clear)) error stop 'updated-device cloud-mask mismatch'
    if (any(top /= expected_top)) error stop 'updated-device cloud-top mismatch'
    write(snapshot_unit) clear,top
    if (any(fraction /= -777.0_jprb)) error stop 'cloud-fraction host copy changed'
    !$acc exit data delete(fraction,clear,top)
  end do
  close(snapshot_unit)
end program acc_tripleclouds_regions
