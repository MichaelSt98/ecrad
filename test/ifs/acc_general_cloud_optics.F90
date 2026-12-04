! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_general_cloud_optics
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use parkind1, only : jprb
  use radiation_general_cloud_optics_data, only : general_cloud_optics_type
  implicit none
  integer, parameter :: ng=3, nlev=2, ncol=4
  type(general_cloud_optics_type) :: optics
  real(jprb) :: fraction(ncol,nlev), water(ncol,nlev), radius(ncol,nlev)
  real(jprb) :: host_od(ng,nlev,ncol), host_scat(ng,nlev,ncol), host_g(ng,nlev,ncol)
  real(jprb) :: dev_od(ng,nlev,ncol), dev_scat(ng,nlev,ncol), dev_g(ng,nlev,ncol)
  real(jprb) :: tol
  integer :: j, k, mode, on_host

  optics%n_effective_radius=3
  optics%effective_radius_0=1.0e-6_jprb
  optics%d_effective_radius=2.0e-6_jprb
  allocate(optics%mass_ext(ng,3),optics%ssa(ng,3),optics%asymmetry(ng,3))
  do k=1,3
    do j=1,ng
      optics%mass_ext(j,k)=real(j+2*k,jprb)
      optics%ssa(j,k)=0.1_jprb*real(j+k,jprb)
      optics%asymmetry(j,k)=0.05_jprb*real(j+k,jprb)
    end do
  end do
  fraction=0.5_jprb
  fraction(1,1)=0.0_jprb
  water=0.1_jprb
  water(2,1)=0.0_jprb
  radius=2.5e-6_jprb
  radius(3,1)=0.5e-6_jprb
  radius(4,1)=20.0e-6_jprb
  tol=100.0_jprb*epsilon(1.0_jprb)
  !$acc enter data copyin(optics,fraction,water,radius) create(dev_od,dev_scat,dev_g)
  call optics%create_device()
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
  do mode=1,2
    host_od=0.25_jprb
    host_scat=0.5_jprb
    host_g=0.75_jprb
    dev_od=host_od
    dev_scat=host_scat
    dev_g=host_g
    !$acc update device(dev_od,dev_scat,dev_g) async(1)
    if (mode == 1) then
      call optics%add_optical_properties(ng,nlev,ncol,fraction,water,radius,host_od,host_scat,host_g)
      call optics%add_optical_properties_acc(ng,nlev,ncol,fraction,water,radius,dev_od,dev_scat,dev_g)
    else
      call optics%add_optical_properties(ng,nlev,ncol,fraction,water,radius,host_od)
      call optics%add_optical_properties_acc(ng,nlev,ncol,fraction,water,radius,dev_od)
    end if
    !$acc update host(dev_od,dev_scat,dev_g) async(1)
    !$acc wait(1)
    if (maxval(abs(dev_od-host_od)) > tol*maxval(abs(host_od))) error stop 'cloud absorption mismatch'
    if (maxval(abs(dev_scat-host_scat)) > tol*maxval(abs(host_scat))) error stop 'cloud scattering mismatch'
    if (maxval(abs(dev_g-host_g)) > tol*maxval(abs(host_g))) error stop 'cloud asymmetry mismatch'
  end do
  call optics%delete_device()
  !$acc wait(1)
  !$acc exit data delete(optics,fraction,water,radius,dev_od,dev_scat,dev_g)
end program acc_general_cloud_optics
