! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_clear_lw
  use parkind1, only : jprb
  use openacc, only : acc_on_device, acc_device_host
  use radiation_tripleclouds_lw, only : tripleclouds_clear_lw_acc
  use radiation_two_stream, only : calc_no_scattering_transmittance_lw
  use radiation_adding_ica_lw, only : calc_fluxes_no_scattering_lw
  implicit none
  integer, parameter :: ng=5,nlev=4,first=2,last=4
  real(jprb) :: od(ng,nlev,first:last),pl(ng,nlev+1,first:last)
  real(jprb) :: emission(ng,first:last),albedo(ng,first:last)
  real(jprb) :: t(ng,nlev,first:last),su(ng,nlev,first:last),sd(ng,nlev,first:last)
  real(jprb) :: up(ng,nlev+1,first:last),dn(ng,nlev+1,first:last)
  real(jprb) :: th(ng,nlev,first:last),suh(ng,nlev,first:last),sdh(ng,nlev,first:last)
  real(jprb) :: uph(ng,nlev+1,first:last),dnh(ng,nlev+1,first:last),tol
  integer :: i,k,g,on_host
  do i=first,last
    do k=1,nlev+1
      do g=1,ng
        pl(g,k,i)=0.2_jprb*real(g+k+i,jprb)
        if (k <= nlev) od(g,k,i)=0.03_jprb*real(g*k+i,jprb)
      end do
    end do
    emission(:,i)=2.0_jprb
    albedo(:,i)=0.2_jprb
  end do
  od(1,1,first)=0.0_jprb
  od(2,2,first)=0.0005_jprb
  od(3,3,last)=5.0_jprb
  do i=first,last
    call calc_no_scattering_transmittance_lw(ng*nlev,od(:,:,i),pl(:,1:nlev,i),pl(:,2:nlev+1,i), &
         & th(:,:,i),suh(:,:,i),sdh(:,:,i))
    call calc_fluxes_no_scattering_lw(ng,nlev,th(:,:,i),suh(:,:,i),sdh(:,:,i), &
         & emission(:,i),albedo(:,i),uph(:,:,i),dnh(:,:,i))
  end do
  !$acc enter data copyin(od,pl,emission,albedo) create(t,su,sd,up,dn)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'
  call tripleclouds_clear_lw_acc(ng,nlev,first,last,od,pl,emission,albedo,t,su,sd,up,dn)
  !$acc update host(t,su,sd,up,dn) async(1)
  !$acc wait(1)
  tol=100.0_jprb*epsilon(1.0_jprb)
  if (maxval(abs(t-th)) > tol) error stop 'transmittance mismatch'
  if (maxval(abs(su-suh)) > tol) error stop 'upward source mismatch'
  if (maxval(abs(sd-sdh)) > tol) error stop 'downward source mismatch'
  if (maxval(abs(up-uph)) > tol) error stop 'upward flux mismatch'
  if (maxval(abs(dn-dnh)) > tol) error stop 'downward flux mismatch'
  !$acc exit data delete(od,pl,emission,albedo,t,su,sd,up,dn)
end program acc_tripleclouds_clear_lw
