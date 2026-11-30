! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Check explicit host/device control for the cloud scratch helpers.
program cloud_helper_runtime
  use parkind1, only : jprb
  use radiation_cloud, only : cloud_type, set_overlap_param_var_impl, fill_2d_impl, crop_cloud_fraction_host
  implicit none
  integer, parameter :: ncol=7, nlev=4, first=3, last=5
  real(jprb) :: pressure(ncol,nlev+1), temp(ncol,nlev+1), decor(first:last)
  real(jprb) :: host(ncol,nlev-1), device(ncol,nlev-1)
  real(jprb) :: host_fill(ncol,nlev), device_fill(ncol,nlev)
  real(jprb) :: mixing_ratio(ncol,nlev,2), host_crop(ncol,nlev), device_crop(ncol,nlev)
  type(cloud_type) :: cloud
  integer :: k, iteration
  logical :: increasing

  decor = 1500.0_jprb
  mixing_ratio = 0.1_jprb
  mixing_ratio(4,:,:) = 0.0_jprb
  allocate(cloud%fraction(ncol,nlev),cloud%mixing_ratio(ncol,nlev,2))
  cloud%ntype = 2
  do iteration=1,2
    increasing = iteration == 1
    do k=1,nlev+1
      if (increasing) then
        pressure(:,k) = 1000.0_jprb + 20000.0_jprb*real(k-1,jprb)
      else
        pressure(:,k) = 1000.0_jprb + 20000.0_jprb*real(nlev+1-k,jprb)
      end if
      temp(:,k) = 210.0_jprb + 10.0_jprb*real(k,jprb)
    end do
    host = -1.0_jprb
    device = -1.0_jprb
    host_fill = -1.0_jprb
    device_fill = -1.0_jprb
    host_crop = 0.5_jprb
    host_crop(3,2) = 0.01_jprb
    device_crop = host_crop
    cloud%fraction = host_crop
    cloud%mixing_ratio = mixing_ratio
    call crop_cloud_fraction_host(cloud,first,last,0.1_jprb,0.05_jprb)
    host_crop = cloud%fraction
    cloud%fraction = device_crop
    !$acc enter data copyin(cloud,cloud%fraction,cloud%mixing_ratio)
    !$omp target enter data map(to: cloud)
    !$omp target enter data map(to: cloud%fraction,cloud%mixing_ratio)
    call cloud%crop_cloud_fraction(first,last,0.1_jprb,0.05_jprb)
    !$acc update host(cloud%fraction) wait(1)
    !$omp target update from(cloud%fraction)
    device_crop = cloud%fraction
    !$acc exit data delete(cloud%fraction,cloud%mixing_ratio,cloud)
    !$omp target exit data map(delete: cloud%fraction,cloud%mixing_ratio)
    !$omp target exit data map(delete: cloud)
    call set_overlap_param_var_impl(ncol,nlev,host,pressure,temp,decor,first,last,increasing,.false.)
    call fill_2d_impl(ncol,nlev,host_fill,0.75_jprb,.false.)

    !$acc data copyin(pressure,temp,decor) copy(device,device_fill)
    !$omp target data map(to: pressure,temp,decor) map(tofrom: device,device_fill)
    call set_overlap_param_var_impl(ncol,nlev,device,pressure,temp,decor,first,last,increasing,.true.)
    call fill_2d_impl(ncol,nlev,device_fill,0.75_jprb,.true.)
    !$acc wait(1)
    !$omp end target data
    !$acc end data

    if (any(host(1:first-1,:) /= -1.0_jprb) .or. any(host(last+1:ncol,:) /= -1.0_jprb)) &
         & error stop 'Host overlap changed inactive columns'
    if (any(device(1:first-1,:) /= -1.0_jprb) .or. any(device(last+1:ncol,:) /= -1.0_jprb)) &
         & error stop 'Device overlap changed inactive columns'
    if (any(abs(host(first:last,:)-device(first:last,:)) > 50.0_jprb*epsilon(1.0_jprb))) &
         & error stop 'Host/device overlap differs'
    if (any(host_fill /= 0.75_jprb) .or. any(device_fill /= 0.75_jprb)) error stop 'Fill differs'
    if (any(host_crop /= device_crop)) error stop 'Cloud crop differs'
    if (host_crop(3,2) /= 0.0_jprb .or. any(host_crop(4,:) /= 0.0_jprb) .or. &
         & any(host_crop(1,:) /= 0.5_jprb) .or. any(host_crop(ncol,:) /= 0.5_jprb)) &
         & error stop 'Cloud crop changed the wrong columns'
  end do
  deallocate(cloud%mixing_ratio)
  cloud%ntype = 0
  cloud%fraction = 0.5_jprb
  call crop_cloud_fraction_host(cloud,first,last,0.1_jprb,0.05_jprb)
  if (any(cloud%fraction(first:last,:) /= 0.0_jprb)) error stop 'Empty cloud crop differs'
end program cloud_helper_runtime
