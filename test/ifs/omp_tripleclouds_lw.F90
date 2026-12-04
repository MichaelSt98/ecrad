! (C) Copyright 2026 ECMWF. Licensed under Apache 2.0.
program omp_tripleclouds_lw
  use parkind1, only : jprb
  use omp_lib, only : omp_is_initial_device, omp_get_default_device, omp_set_default_device, omp_get_initial_device
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use radiation_two_stream, only : calc_no_scattering_transmittance_lw_single_cell_omp
  use radiation_tripleclouds_lw, only : tripleclouds_clear_lw_acc, tripleclouds_cloud_absorption_lw_acc, &
       & tripleclouds_adding_up_lw_acc, tripleclouds_sweep_down_lw_acc
  implicit none
  integer, parameter :: ng=3, nb=2, nl=4, first=2, last=5
  integer :: band(ng), col, lev, g, reg, pass
  logical :: on_host
  real(jprb) :: od(ng,nl,first:last), planck(ng,nl+1,first:last), emis(ng,first:last), alb(ng,first:last)
  real(jprb) :: cloud(nb,nl,first:last), scale(2:3,nl,first:last), frac(3,nl,first:last)
  real(jprb) :: t(ng,nl,first:last), su(ng,nl,first:last), sd(ng,nl,first:last)
  real(jprb) :: up(ng,nl+1,first:last), dn(ng,nl+1,first:last)
  real(jprb) :: rt(ng,nl,first:last), rsu(ng,nl,first:last), rsd(ng,nl,first:last)
  real(jprb) :: rup(ng,nl+1,first:last), rdn(ng,nl+1,first:last)
  real(jprb) :: ct(ng,2:3,nl,first:last), cu(ng,2:3,nl,first:last), cd(ng,2:3,nl,first:last)
  real(jprb) :: rct(ng,2:3,nl,first:last), rcu(ng,2:3,nl,first:last), rcd(ng,2:3,nl,first:last)
  real(jprb), parameter :: tol=100.0_jprb*epsilon(1.0_jprb)

  !$omp target map(from:on_host)
  on_host=omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'device execution required'
  band=[1,2,1]
  od=0.1_jprb
  cloud=0.3_jprb
  scale(2,:,:)=0.4_jprb
  scale(3,:,:)=1.6_jprb
  frac(1,:,:)=0.2_jprb
  frac(2,:,:)=0.4_jprb
  frac(3,:,:)=0.4_jprb
  alb=0.1_jprb
  emis=30.0_jprb
  do lev=1,nl+1
    planck(:,lev,:)=real(40+lev*5,jprb)
  enddo
  !$omp target data map(to:band,od,planck,emis,alb,cloud,scale,frac) &
  !$omp& map(alloc:t,su,sd,up,dn,ct,cu,cd)
  do pass=1,2
    if (pass == 2) then
      od=od*2.0_jprb
      planck=planck+5.0_jprb
      !$omp target update to(od,planck)
    endif
    do col=first,last
      do g=1,ng
        rdn(g,1,col)=0.0_jprb
        do lev=1,nl
          call calc_no_scattering_transmittance_lw_single_cell_omp(od(g,lev,col),planck(g,lev,col), &
               & planck(g,lev+1,col),rt(g,lev,col),rsu(g,lev,col),rsd(g,lev,col))
          rdn(g,lev+1,col)=rt(g,lev,col)*rdn(g,lev,col)+rsd(g,lev,col)
          do reg=2,3
            call calc_no_scattering_transmittance_lw_single_cell_omp(od(g,lev,col) &
                 & +cloud(band(g),lev,col)*scale(reg,lev,col),planck(g,lev,col),planck(g,lev+1,col), &
                 & rct(g,reg,lev,col),rcu(g,reg,lev,col),rcd(g,reg,lev,col))
            rcu(g,reg,lev,col)=frac(reg,lev,col)*rcu(g,reg,lev,col)
            rcd(g,reg,lev,col)=frac(reg,lev,col)*rcd(g,reg,lev,col)
          enddo
        enddo
        rup(g,nl+1,col)=emis(g,col)+alb(g,col)*rdn(g,nl+1,col)
        do lev=nl,1,-1
          rup(g,lev,col)=rt(g,lev,col)*rup(g,lev+1,col)+rsu(g,lev,col)
        enddo
      enddo
    enddo
    call tripleclouds_clear_lw_acc(ng,nl,first,last,od,planck,emis,alb,t,su,sd,up,dn)
    call tripleclouds_cloud_absorption_lw_acc(ng,nb,nl,first,last,band,od,cloud,scale,frac,planck,ct,cu,cd)
    !$omp target update from(t,su,sd,up,dn,ct,cu,cd)
    if (.not. all(ieee_is_finite(up)) .or. .not. all(ieee_is_finite(dn)) .or. &
         & .not. all(ieee_is_finite(ct)) .or. .not. all(ieee_is_finite(cu)) .or. &
         & .not. all(ieee_is_finite(cd))) error stop 'nonfinite longwave result'
    if (maxval(abs(t-rt))>tol .or. maxval(abs(su-rsu))>tol*100 .or. maxval(abs(sd-rsd))>tol*100 .or. &
         & maxval(abs(up-rup))>tol*100 .or. maxval(abs(dn-rdn))>tol*100 .or. &
         & maxval(abs(ct-rct))>tol .or. maxval(abs(cu-rcu))>tol*100 .or. &
         & maxval(abs(cd-rcd))>tol*100) error stop 'Tripleclouds longwave mismatch'
  enddo
  !$omp end target data
  call test_adding()
contains
  subroutine test_adding()
    integer :: tops(first:last), idx, c, level, r, default_device
    logical :: clear(0:nl+1,first:last)
    real(jprb) :: um(3,3,nl+1,first:last), vm(3,3,nl+1,first:last)
    real(jprb) :: reflect(ng,3,nl,first:last), trans(ng,3,nl,first:last)
    real(jprb) :: srcup(ng,3,nl,first:last), srcdn(ng,3,nl,first:last)
    real(jprb) :: ta(ng,3,nl+1,first:last), ts(ng,3,nl+1,first:last)
    real(jprb) :: ref_ta(ng,3,nl+1,first:last), ref_ts(ng,3,nl+1,first:last)
    real(jprb) :: top_flux(ng), fluxup(ng,3,nl+1), fluxdn(ng,3,nl+1)
    real(jprb) :: ref_up(ng,3,nl+1), ref_dn(ng,3,nl+1)
    default_device=omp_get_default_device()
    tops=1
    clear=.false.
    clear(0,:)=.true.
    clear(nl+1,:)=.true.
    clear(2,first)=.true.
    um=0.0_jprb
    vm=0.0_jprb
    do c=first,last
      do level=1,nl+1
        do r=1,3
          um(r,r,level,c)=1.0_jprb
          vm(r,r,level,c)=1.0_jprb
        enddo
      enddo
    enddo
    reflect=0.05_jprb
    trans=0.8_jprb
    srcup=2.0_jprb
    srcdn=1.5_jprb
    top_flux=3.0_jprb
    call omp_set_default_device(omp_get_initial_device())
    call tripleclouds_adding_up_lw_acc(ng,nl,first,last,tops,clear,frac,um,vm,reflect,trans, &
         & srcup,srcdn,emis,alb,ref_ta,ref_ts)
    ref_up=0.0_jprb
    ref_dn=0.0_jprb
    call tripleclouds_sweep_down_lw_acc(ng,nl,tops(first),clear(:,first),vm(:,:,:,first), &
         & reflect(:,:,:,first),trans(:,:,:,first),srcdn(:,:,:,first),ref_ta(:,:,:,first), &
         & ref_ts(:,:,:,first),top_flux,ref_up,ref_dn)
    call omp_set_default_device(default_device)
    !$omp target data map(to:tops,clear,frac,um,vm,reflect,trans,srcup,srcdn,emis,alb,top_flux) &
    !$omp& map(alloc:ta,ts,fluxup,fluxdn)
    call tripleclouds_adding_up_lw_acc(ng,nl,first,last,tops,clear,frac,um,vm,reflect,trans, &
         & srcup,srcdn,emis,alb,ta,ts)
    call tripleclouds_sweep_down_lw_acc(ng,nl,tops(first),clear(:,first),vm(:,:,:,first), &
         & reflect(:,:,:,first),trans(:,:,:,first),srcdn(:,:,:,first),ta(:,:,:,first), &
         & ts(:,:,:,first),top_flux,fluxup,fluxdn)
    !$omp target update from(ta,ts,fluxup,fluxdn)
    !$omp end target data
    if (.not. all(ieee_is_finite(ta)) .or. .not. all(ieee_is_finite(ts)) .or. &
         & .not. all(ieee_is_finite(fluxup(:,:,2:nl+1))) .or. &
         & .not. all(ieee_is_finite(fluxdn(:,:,2:nl+1)))) error stop 'nonfinite adding result'
    if (maxval(abs(ta-ref_ta))>tol*100 .or. maxval(abs(ts-ref_ts))>tol*100 .or. &
         & maxval(abs(fluxup(:,:,2:nl+1)-ref_up(:,:,2:nl+1)))>tol*100 .or. &
         & maxval(abs(fluxdn(:,:,2:nl+1)-ref_dn(:,:,2:nl+1)))>tol*100) &
         & error stop 'Tripleclouds adding mismatch'
  end subroutine test_adding
end program omp_tripleclouds_lw
