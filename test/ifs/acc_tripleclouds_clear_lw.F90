! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_clear_lw
  use parkind1, only : jprb
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_next_after
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use radiation_tc_lw_kernels, only : tripleclouds_clear_lw_acc, tripleclouds_cloud_absorption_lw_acc, &
       & tripleclouds_scattering_lw_acc, tripleclouds_scattering_column_lw_acc
  use radiation_two_stream, only : calc_no_scattering_transmittance_lw, calc_ref_trans_lw, calc_ref_trans_lw_cell_acc
  use radiation_adding_ica_lw, only : calc_fluxes_no_scattering_lw
  implicit none
  integer, parameter :: ng=5,nlev=4,first=2,last=4
  real(jprb) :: od(ng,nlev,first:last),pl(ng,nlev+1,first:last)
  real(jprb) :: emission(ng,first:last),albedo(ng,first:last)
  real(jprb) :: t(ng,nlev,first:last),su(ng,nlev,first:last),sd(ng,nlev,first:last)
  real(jprb) :: up(ng,nlev+1,first:last),dn(ng,nlev+1,first:last)
  real(jprb) :: th(ng,nlev,first:last),suh(ng,nlev,first:last),sdh(ng,nlev,first:last)
  real(jprb) :: uph(ng,nlev+1,first:last),dnh(ng,nlev+1,first:last),tol
  integer :: i,k,g,r,on_host,mode
  integer :: band(ng) = [1,2,1,2,1]
  real(jprb) :: cloud_od(2,nlev,first:last),scale(2:3,nlev,first:last),frac(3,nlev,first:last)
  real(jprb) :: ct(ng,2:3,nlev,first:last),cu(ng,2:3,nlev,first:last),cd(ng,2:3,nlev,first:last)
  real(jprb) :: cth(ng,2:3,nlev,first:last),cuh(ng,2:3,nlev,first:last),cdh(ng,2:3,nlev,first:last)
  real(jprb) :: total(ng)
  real(jprb) :: scatter(ng),asym(ng),rr(ng),rt(ng),rsu(ng),rsd(ng),hr(ng),ht(ng),hsu(ng),hsd(ng)
  logical :: clear(nlev)
  real(jprb) :: batch_od(ng,2,nlev),batch_ssa(ng,2,nlev),batch_g(ng,2,nlev)
  real(jprb) :: batch_r(ng,2,nlev),batch_t(ng,2,nlev),batch_su(ng,2,nlev),batch_sd(ng,2,nlev)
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
  call tripleclouds_clear_lw_acc(ng,nlev,first,last,od,pl,emission,albedo,t,su,sd,up,dn)
  !$acc update host(t,su,sd,up,dn) async(1)
  !$acc wait(1)
  tol=100.0_jprb*epsilon(1.0_jprb)
  if (maxval(abs(t-th)) > tol) error stop 'transmittance mismatch'
  if (maxval(abs(su-suh)) > tol) error stop 'upward source mismatch'
  if (maxval(abs(sd-sdh)) > tol) error stop 'downward source mismatch'
  if (maxval(abs(up-uph)) > tol) error stop 'upward flux mismatch'
  if (maxval(abs(dn-dnh)) > tol) error stop 'downward flux mismatch'
  cloud_od=0.4_jprb
  cloud_od(:,1,first)=0.0_jprb
  scale(2,:,:)=0.2_jprb
  scale(3,:,:)=1.8_jprb
  frac(1,:,:)=0.5_jprb
  frac(2,:,:)=0.3_jprb
  frac(3,:,:)=0.2_jprb
  do i=first,last
    do k=1,nlev
      do r=2,3
        total=od(:,k,i)+cloud_od(band,k,i)*scale(r,k,i)
        call calc_no_scattering_transmittance_lw(ng,total,pl(:,k,i),pl(:,k+1,i), &
             & cth(:,r,k,i),cuh(:,r,k,i),cdh(:,r,k,i))
        cuh(:,r,k,i)=frac(r,k,i)*cuh(:,r,k,i)
        cdh(:,r,k,i)=frac(r,k,i)*cdh(:,r,k,i)
      end do
    end do
  end do
  !$acc enter data copyin(band,cloud_od,scale,frac) create(ct,cu,cd)
  call tripleclouds_cloud_absorption_lw_acc(ng,2,nlev,first,last,band,od,cloud_od,scale,frac,pl,ct,cu,cd)
  !$acc update host(ct,cu,cd) async(1)
  !$acc wait(1)
  if (maxval(abs(ct-cth)) > tol) error stop 'cloud transmittance mismatch'
  if (maxval(abs(cu-cuh)) > tol) error stop 'cloud upward source mismatch'
  if (maxval(abs(cd-cdh)) > tol) error stop 'cloud downward source mismatch'
  !$acc exit data delete(band,cloud_od,scale,frac,ct,cu,cd)
  !$acc exit data delete(od,pl,emission,albedo,t,su,sd,up,dn)
  total=[0.0_jprb,0.5e-8_jprb,1.0e-8_jprb,1.0e-3_jprb,0.4_jprb]
  scatter=[0.0_jprb,0.2_jprb,0.5_jprb,0.8_jprb,0.9_jprb]
  asym=0.4_jprb
  call calc_ref_trans_lw(ng,total,scatter,asym,pl(:,1,first),pl(:,2,first),hr,ht,hsu,hsd)
  call tripleclouds_scattering_lw_acc(ng,total,scatter,asym,pl(:,1,first),pl(:,2,first),rr,rt,rsu,rsd)
  if (maxval(abs(rr-hr)) > tol) error stop 'scattering reflectance mismatch'
  if (maxval(abs(rt-ht)) > tol) error stop 'scattering transmittance mismatch'
  if (maxval(abs(rsu-hsu)) > tol) error stop 'scattering upward source mismatch'
  if (maxval(abs(rsd-hsd)) > tol) error stop 'scattering downward source mismatch'
  ! Compare the new lane-level routine with the original GPU array routine,
  ! including adjacent representable values at its actual 1e-3 branch.
  do mode=1,3
    if (mode == 2) then
      total=[ieee_next_after(1.0e-3_jprb,0.0_jprb),1.0e-3_jprb, &
           & ieee_next_after(1.0e-3_jprb,1.0_jprb),5.0_jprb,100.0_jprb]
    else if (mode == 3) then
      total=[1.0e-12_jprb,1.0e-6_jprb,0.01_jprb,1.0_jprb,1000.0_jprb]
      scatter=1.0_jprb
      asym=[0.0_jprb,0.2_jprb,0.7_jprb,0.9_jprb,0.999_jprb]
    end if
    call tripleclouds_scattering_lw_acc(ng,total,scatter,asym,pl(:,1,first),pl(:,2,first),hr,ht,hsu,hsd)
    !$acc parallel loop gang vector copyin(total,scatter,asym,pl) copyout(rr,rt,rsu,rsd)
    do g=1,ng
      call calc_ref_trans_lw_cell_acc(total(g),scatter(g),asym(g),pl(g,1,first),pl(g,2,first), &
           & rr(g),rt(g),rsu(g),rsd(g))
    end do
    !$acc end parallel loop
    if (.not. all(ieee_is_finite(rr)) .or. .not. all(ieee_is_finite(rt)) .or. &
         & .not. all(ieee_is_finite(rsu)) .or. .not. all(ieee_is_finite(rsd))) error stop 'nonfinite cell optics'
    if (maxval(abs(rr-hr)) > tol) error stop 'cell scattering reflectance mismatch'
    if (maxval(abs(rt-ht)) > tol) error stop 'cell scattering transmittance mismatch'
    if (maxval(abs(rsu-hsu)) > tol) error stop 'cell scattering upward source mismatch'
    if (maxval(abs(rsd-hsd)) > tol) error stop 'cell scattering downward source mismatch'
  end do
  total=[0.0_jprb,0.5e-8_jprb,1.0e-8_jprb,1.0e-3_jprb,0.4_jprb]
  scatter=[0.0_jprb,0.2_jprb,0.5_jprb,0.8_jprb,0.9_jprb]
  asym=0.4_jprb
  ! Mixed clear/cloudy layers, both cloudy regions and both sides of the
  ! thin-layer branch boundaries. The same arrays are reused across columns.
  do i=first,last
    clear=.false.
    clear(2)=.true.
    if (i == last) clear=.true.
    do k=1,nlev
      do r=1,2
        batch_od(:,r,k)=total*real(r,jprb)
        batch_ssa(:,r,k)=scatter
        batch_g(:,r,k)=asym
      end do
    end do
    call tripleclouds_scattering_column_lw_acc(ng,nlev,clear,batch_od,batch_ssa,batch_g,pl(:,:,i), &
         & batch_r,batch_t,batch_su,batch_sd)
    if (.not. all(ieee_is_finite(batch_r)) .or. .not. all(ieee_is_finite(batch_t)) .or. &
         & .not. all(ieee_is_finite(batch_su)) .or. .not. all(ieee_is_finite(batch_sd))) &
         & error stop 'non-finite column scattering'
    do k=1,nlev
      do r=1,2
        if (clear(k)) then
          hr=0.0_jprb
          ht=1.0_jprb
          hsu=0.0_jprb
          hsd=0.0_jprb
        else
          call calc_ref_trans_lw(ng,batch_od(:,r,k),batch_ssa(:,r,k),batch_g(:,r,k), &
               & pl(:,k,i),pl(:,k+1,i),hr,ht,hsu,hsd)
        end if
        if (maxval(abs(batch_r(:,r,k)-hr)) > tol) error stop 'column scattering reflectance mismatch'
        if (maxval(abs(batch_t(:,r,k)-ht)) > tol) error stop 'column scattering transmittance mismatch'
        if (maxval(abs(batch_su(:,r,k)-hsu)) > tol) error stop 'column scattering upward source mismatch'
        if (maxval(abs(batch_sd(:,r,k)-hsd)) > tol) error stop 'column scattering downward source mismatch'
      end do
    end do
  end do
end program acc_tripleclouds_clear_lw
