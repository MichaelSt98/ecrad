! (C) Copyright 2026 ECMWF. Licensed under Apache 2.0.
program omp_tripleclouds_sw
  use parkind1, only : jprb
  use omp_lib, only : omp_is_initial_device, omp_get_default_device, omp_get_initial_device, omp_set_default_device
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use radiation_tripleclouds_sw, only : tripleclouds_clear_optics_sw_acc, tripleclouds_cloudy_column_sw_acc, &
       & tripleclouds_clear_adding_sw_acc, tripleclouds_adding_sw_acc, tripleclouds_down_column_sw_acc
  implicit none
  integer, parameter :: ng=4, nb=2, nl=3
  real(jprb), parameter :: tol=100.0_jprb*epsilon(1.0_jprb), mu=0.6_jprb
  integer :: band(ng), dev, mode, pass
  logical :: clear(0:nl+1), on_host, delta
  real(jprb) :: od(ng,nl), ssa(ng,nl), asym(ng,nl), cloud(nb,nl), cs(nb,nl), cg(nb,nl), scaling(2,nl)
  real(jprb) :: r(ng,nl), t(ng,nl), rd(ng,nl), td(ng,nl), tt(ng,nl)
  real(jprb) :: hr(ng,nl), ht(ng,nl), hrd(ng,nl), htd(ng,nl), htt(ng,nl)
  real(jprb) :: cr(ng,2,nl), ct(ng,2,nl), crd(ng,2,nl), ctd(ng,2,nl), ctt(ng,2,nl)
  real(jprb) :: hcr(ng,2,nl), hct(ng,2,nl), hcrd(ng,2,nl), hctd(ng,2,nl), hctt(ng,2,nl)
  !$omp target map(from:on_host)
  on_host=omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'device execution required'
  dev=omp_get_default_device()
  band=[1,2,1,2]
  clear=.false.
  clear(2)=.true.
  od=0.3_jprb
  ssa=0.4_jprb
  asym=0.2_jprb
  cloud=1.2_jprb
  cs=0.8_jprb
  cg=0.7_jprb
  scaling(1,:)=0.5_jprb
  scaling(2,:)=1.5_jprb
  do pass=1,2
    if (pass == 2) od=od*2.0_jprb
    do mode=1,2
      delta=mode == 2
      call omp_set_default_device(omp_get_initial_device())
      call tripleclouds_clear_optics_sw_acc(ng,nl,mu,od,ssa,asym,hr,ht,hrd,htd,htt)
      call tripleclouds_cloudy_column_sw_acc(ng,nb,nl,mu,band,clear,od,ssa,asym,cloud,cs,cg, &
           & scaling,delta,hcr,hct,hcrd,hctd,hctt)
      call omp_set_default_device(dev)
      !$omp target data map(to:od,ssa,asym,band,clear,cloud,cs,cg,scaling) &
      !$omp& map(alloc:r,t,rd,td,tt,cr,ct,crd,ctd,ctt)
      call tripleclouds_clear_optics_sw_acc(ng,nl,mu,od,ssa,asym,r,t,rd,td,tt)
      call tripleclouds_cloudy_column_sw_acc(ng,nb,nl,mu,band,clear,od,ssa,asym,cloud,cs,cg, &
           & scaling,delta,cr,ct,crd,ctd,ctt)
      !$omp target update from(r,t,rd,td,tt,cr,ct,crd,ctd,ctt)
      !$omp end target data
      if (.not. all(ieee_is_finite(r)) .or. .not. all(ieee_is_finite(t)) .or. &
           & .not. all(ieee_is_finite(rd)) .or. .not. all(ieee_is_finite(td)) .or. &
           & .not. all(ieee_is_finite(tt)) .or. .not. all(ieee_is_finite(cr)) .or. &
           & .not. all(ieee_is_finite(ct)) .or. .not. all(ieee_is_finite(crd)) .or. &
           & .not. all(ieee_is_finite(ctd)) .or. .not. all(ieee_is_finite(ctt))) error stop 'nonfinite SW'
      if (maxval(abs(r-hr))>tol .or. maxval(abs(t-ht))>tol .or. maxval(abs(rd-hrd))>tol .or. &
           & maxval(abs(td-htd))>tol .or. maxval(abs(tt-htt))>tol .or. maxval(abs(cr-hcr))>tol .or. &
           & maxval(abs(ct-hct))>tol .or. maxval(abs(crd-hcrd))>tol .or. &
           & maxval(abs(ctd-hctd))>tol .or. maxval(abs(ctt-hctt))>tol) error stop 'shortwave optics mismatch'
    enddo
  enddo
  call check_sweeps()
contains
  subroutine check_sweeps()
    real(jprb) :: v(3,3,nl+1), a(ng,3,nl+1), ad(ng,3,nl+1), ac(ng,nl+1), adc(ng,nl+1)
    real(jprb) :: ha(ng,3,nl+1), had(ng,3,nl+1), hac(ng,nl+1), hadc(ng,nl+1)
    real(jprb) :: dn0(ng,3), beam0(ng,3), dnc0(ng), beamc0(ng)
    real(jprb) :: dn(ng,3,nl), up(ng,3,nl), beam(ng,3,nl), dnc(ng,nl), upc(ng,nl), beamc(ng,nl)
    real(jprb) :: hdn(ng,3,nl), hup(ng,3,nl), hbeam(ng,3,nl), hdnc(ng,nl), hupc(ng,nl), hbeamc(ng,nl)
    logical :: do_clear
    integer :: k, i, j
    ! A non-diagonal overlap matrix exercises the region-mixing paths.
    do k=1,nl+1
      do j=1,3
        do i=1,3
          v(i,j,k)=0.1_jprb
          if (i==j) v(i,j,k)=0.8_jprb
        enddo
      enddo
    enddo
    dn0=0.15_jprb
    beam0=0.3_jprb
    dnc0=0.2_jprb
    beamc0=0.6_jprb
    do mode=1,2
      do_clear=mode==1
      a=0.2_jprb
      ad=0.15_jprb
      ac=0.2_jprb
      adc=0.15_jprb
      ha=a
      had=ad
      hac=ac
      hadc=adc
      call omp_set_default_device(omp_get_initial_device())
      call tripleclouds_clear_adding_sw_acc(ng,nl,r,t,rd,td,tt,hac,hadc)
      call tripleclouds_adding_sw_acc(ng,nl,clear,v,r,t,rd,td,tt,cr,ct,crd,ctd,ctt,ha,had)
      call tripleclouds_down_column_sw_acc(ng,nl,clear,do_clear,v,r,t,td,tt,cr,ct,ctd,ctt, &
           & ha,had,hac,hadc,dn0,beam0,dnc0,beamc0,hdn,hup,hbeam,hdnc,hupc,hbeamc)
      call omp_set_default_device(dev)
      !$omp target data map(to:clear,v,r,t,rd,td,tt,cr,ct,crd,ctd,ctt,dn0,beam0,dnc0,beamc0) &
      !$omp& map(tofrom:a,ad,ac,adc) map(alloc:dn,up,beam,dnc,upc,beamc)
      call tripleclouds_clear_adding_sw_acc(ng,nl,r,t,rd,td,tt,ac,adc)
      call tripleclouds_adding_sw_acc(ng,nl,clear,v,r,t,rd,td,tt,cr,ct,crd,ctd,ctt,a,ad)
      call tripleclouds_down_column_sw_acc(ng,nl,clear,do_clear,v,r,t,td,tt,cr,ct,ctd,ctt, &
           & a,ad,ac,adc,dn0,beam0,dnc0,beamc0,dn,up,beam,dnc,upc,beamc)
      !$omp target update from(dn,up,beam,dnc,upc,beamc)
      !$omp end target data
      if (.not. all(ieee_is_finite(a)) .or. .not. all(ieee_is_finite(dn)) .or. &
           & .not. all(ieee_is_finite(up))) error stop 'nonfinite SW sweep'
      if (maxval(abs(a-ha))>tol .or. maxval(abs(ad-had))>tol .or. maxval(abs(ac-hac))>tol .or. &
           & maxval(abs(adc-hadc))>tol .or. maxval(abs(dn-hdn))>tol .or. maxval(abs(up-hup))>tol .or. &
           & maxval(abs(beam-hbeam))>tol .or. maxval(abs(dnc-hdnc))>tol .or. &
           & maxval(abs(upc-hupc))>tol .or. maxval(abs(beamc-hbeamc))>tol) error stop 'SW sweep mismatch'
    enddo
  end subroutine check_sweeps
end program omp_tripleclouds_sw
