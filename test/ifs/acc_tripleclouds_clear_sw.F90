! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_clear_sw
  use parkind1, only : jprb
  use openacc, only : acc_on_device, acc_device_host
  use radiation_tripleclouds_sw, only : tripleclouds_clear_optics_sw_acc
  use radiation_two_stream, only : calc_ref_trans_sw
  implicit none
  integer, parameter :: ng=7,nlev=4
  real(jprb) :: od(ng,nlev),ssa(ng,nlev),g(ng,nlev),mu,tol
  real(jprb) :: r(ng,nlev),t(ng,nlev),rd(ng,nlev),td(ng,nlev),tt(ng,nlev)
  real(jprb) :: rh(ng,nlev),th(ng,nlev),rdh(ng,nlev),tdh(ng,nlev),tth(ng,nlev)
  integer :: i,k,j,on_host
  do k=1,nlev
    do j=1,ng
      od(j,k)=0.03_jprb*real(j*k,jprb)
      ssa(j,k)=0.2_jprb+0.08_jprb*real(j,jprb)
      g(j,k)=0.1_jprb+0.1_jprb*real(k,jprb)
    end do
  end do
  od(1,1)=0.0_jprb
  od(2,2)=0.00001_jprb
  od(3,3)=10.0_jprb
  !$acc enter data copyin(od,ssa,g) create(r,t,rd,td,tt)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'
  tol=1000.0_jprb*epsilon(1.0_jprb)
  do i=1,2
    mu=0.7_jprb
    if (i == 2) mu=0.05_jprb
    call calc_ref_trans_sw(ng*nlev,mu,od,ssa,g,rh,th,rdh,tdh,tth)
    call tripleclouds_clear_optics_sw_acc(ng,nlev,mu,od,ssa,g,r,t,rd,td,tt)
    !$acc update host(r,t,rd,td,tt) async(1)
    !$acc wait(1)
    if (maxval(abs(r-rh)) > tol) error stop 'diffuse reflectance mismatch'
    if (maxval(abs(t-th)) > tol) error stop 'diffuse transmittance mismatch'
    if (maxval(abs(rd-rdh)) > tol) error stop 'direct reflectance mismatch'
    if (maxval(abs(td-tdh)) > tol) error stop 'direct diffuse transmittance mismatch'
    if (maxval(abs(tt-tth)) > tol) error stop 'direct transmittance mismatch'
  end do
  !$acc exit data delete(od,ssa,g,r,t,rd,td,tt)
end program acc_tripleclouds_clear_sw
