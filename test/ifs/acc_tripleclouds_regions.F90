! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_regions
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_regions, only : calc_region_properties, calc_tripleclouds_regions_acc
  use radiation_cloud, only : cloud_type
  implicit none
  integer, parameter :: ncol=5,nlev=4,first=2,last=4
  real(jprb) :: fraction(ncol,nlev), fsd(ncol,nlev)
  real(jprb) :: host_frac(3,nlev,first:last), dev_frac(3,nlev,first:last)
  real(jprb) :: host_scale(2:3,nlev,first:last), dev_scale(2:3,nlev,first:last)
  real(jprb) :: tol
  integer :: i,j,mode,on_host
  logical :: gamma
  type(cloud_type) :: cloud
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
    if (maxval(abs(dev_frac-host_frac)) > tol) error stop 'region fraction mismatch'
    if (maxval(abs(dev_scale-host_scale)) > tol*maxval(abs(host_scale))) error stop 'region scaling mismatch'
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
  if (maxval(abs(dev_frac-host_frac)) > tol) error stop 'unmapped region fraction mismatch'
  if (maxval(abs(dev_scale-host_scale)) > tol*maxval(abs(host_scale))) error stop 'unmapped region scaling mismatch'
  deallocate(cloud%fraction, cloud%fractional_std)
end program acc_tripleclouds_regions
