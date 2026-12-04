! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_ecckd_real
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_gas_constants, only : NMaxGases
  implicit none
  integer, parameter :: ncol=5, nlev=4, first=2, last=4
  character(len=100) :: filename
  type(ckd_model_type) :: model
  real(jprb) :: pressure(ncol,nlev+1), temperature(first:last,nlev)
  real(jprb) :: mixing(ncol,nlev,NMaxGases), scaling(NMaxGases)
  real(jprb), allocatable :: host_od(:,:,:), device_od(:,:,:), host_ray(:,:,:), device_ray(:,:,:)
  real(jprb) :: err, relerr
  integer :: which, jlev, jcol, on_host

  do which=1,2
    if (which == 1) then
      filename='data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc'
    else
      filename='data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc'
    end if
    call model%read(trim(filename), 0)
    allocate(host_od(model%ng,nlev,first:last), device_od(model%ng,nlev,first:last))
    allocate(host_ray(model%ng,nlev,first:last), device_ray(model%ng,nlev,first:last))
    do jlev=1,nlev+1
      do jcol=1,ncol
        pressure(jcol,jlev) = real(5000 + 18000*jlev + 100*jcol,jprb)
      end do
    end do
    do jlev=1,nlev
      temperature(:,jlev) = real(200+15*jlev,jprb)
    end do
    mixing = 1.0e-5_jprb
    scaling = 1.0_jprb
    !$acc enter data copyin(model,pressure,temperature,mixing,scaling) create(device_od,device_ray)
    call model%create_device()
#if defined(_OPENACC)
    !$acc serial copyout(on_host)
    on_host = 0
    if (acc_on_device(acc_device_host)) on_host = 1
    !$acc end serial
#elif defined(OMPGPU)
    on_host = 0
    !$omp target map(tofrom: on_host)
    if (omp_is_initial_device()) on_host = 1
    !$omp end target
#endif
#if defined(_OPENACC)
    if (on_host /= 0) error stop 'device execution required'
#endif
    if (model%is_sw) then
      call model%calc_optical_depth(ncol,nlev,first,last,NMaxGases,pressure,temperature,mixing,host_od, &
           & rayleigh_od_fl=host_ray, concentration_scaling=scaling)
      call model%calc_optical_depth_acc(ncol,nlev,first,last,NMaxGases,pressure,temperature,mixing,device_od, &
           & rayleigh_od_fl=device_ray, concentration_scaling=scaling)
      !$acc update host(device_ray) async(1)
    else
      call model%calc_optical_depth(ncol,nlev,first,last,NMaxGases,pressure,temperature,mixing,host_od, &
           & concentration_scaling=scaling)
      call model%calc_optical_depth_acc(ncol,nlev,first,last,NMaxGases,pressure,temperature,mixing,device_od, &
           & concentration_scaling=scaling)
    end if
    !$acc update host(device_od) async(1)
    !$acc wait(1)
    err = maxval(abs(device_od-host_od))
    relerr = err/maxval(abs(host_od))
    print *, 'model ',which,' max absolute/relative error: ',err,relerr
    if (relerr > 100.0_jprb*epsilon(1.0_jprb)) error stop 'real ecCKD absorption mismatch'
    if (model%is_sw) then
      relerr = maxval(abs(device_ray-host_ray))/maxval(abs(host_ray))
      if (relerr > 100.0_jprb*epsilon(1.0_jprb)) error stop 'real ecCKD Rayleigh mismatch'
    end if
    call model%delete_device()
    !$acc wait(1)
    !$acc exit data delete(model,pressure,temperature,mixing,scaling,device_od,device_ray)
    deallocate(host_od,device_od,host_ray,device_ray)
    ! Assignment finalizes and deallocates all allocatable components.
    block
      type(ckd_model_type) :: empty
      model = empty
    end block
  end do
end program acc_ecckd_real
