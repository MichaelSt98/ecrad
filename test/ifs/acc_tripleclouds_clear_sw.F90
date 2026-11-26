! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_clear_sw
  use parkind1, only : jprb
  use openacc, only : acc_on_device, acc_device_host
  use radiation_tripleclouds_sw, only : tripleclouds_clear_optics_sw_acc, tripleclouds_cloudy_optics_sw_acc, &
       & tripleclouds_clear_adding_sw_acc
  use radiation_two_stream, only : calc_ref_trans_sw
  implicit none
  integer, parameter :: ng=7,nlev=4
  real(jprb) :: od(ng,nlev),ssa(ng,nlev),g(ng,nlev),mu,tol
  real(jprb) :: r(ng,nlev),t(ng,nlev),rd(ng,nlev),td(ng,nlev),tt(ng,nlev)
  real(jprb) :: rh(ng,nlev),th(ng,nlev),rdh(ng,nlev),tdh(ng,nlev),tth(ng,nlev)
  real(jprb) :: rc(ng,2),tc(ng,2),rdc(ng,2),tdc(ng,2),ttc(ng,2)
  real(jprb) :: oc(3),sc(3),gc(3),scale(2),ot(ng,2),st(ng,2),gt(ng,2),s1,s2,f
  real(jprb) :: alb(ng,nlev+1),albd(ng,nlev+1),albh(ng,nlev+1),albdh(ng,nlev+1),inv
  integer :: band(ng),i,k,j,on_host,reg,b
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
  band = [1,2,3,1,2,3,1]
  oc = [0.1_jprb,0.3_jprb,0.8_jprb]
  sc = [0.7_jprb,0.8_jprb,0.9_jprb]
  gc = [0.4_jprb,0.5_jprb,0.6_jprb]
  scale = [0.5_jprb,1.5_jprb]
  mu = 0.7_jprb
  do i=1,2
    do reg=1,2
      do j=1,ng
        b=band(j)
        s1=od(j,2)*ssa(j,2)
        s2=oc(b)*sc(b)*scale(reg)
        ot(j,reg)=od(j,2)+oc(b)*scale(reg)
        st(j,reg)=(s1+s2)/ot(j,reg)
        gt(j,reg)=(s1*g(j,2)+s2*gc(b))/(s1+s2)
        if (i == 2) then
          f=gt(j,reg)*gt(j,reg)
          ot(j,reg)=ot(j,reg)*(1.0_jprb-st(j,reg)*f)
          st(j,reg)=st(j,reg)*(1.0_jprb-f)/(1.0_jprb-st(j,reg)*f)
          gt(j,reg)=gt(j,reg)/(1.0_jprb+gt(j,reg))
        end if
      end do
    end do
    call calc_ref_trans_sw(2*ng,mu,ot,st,gt,rh(:,1:2),th(:,1:2),rdh(:,1:2),tdh(:,1:2),tth(:,1:2))
    call tripleclouds_cloudy_optics_sw_acc(ng,3,mu,band,od(:,2),ssa(:,2),g(:,2),oc,sc,gc,scale, &
         & i == 2,rc,tc,rdc,tdc,ttc)
    if (maxval(abs(rc-rh(:,1:2))) > tol) error stop 'cloudy diffuse reflectance mismatch'
    if (maxval(abs(tc-th(:,1:2))) > tol) error stop 'cloudy diffuse transmittance mismatch'
    if (maxval(abs(rdc-rdh(:,1:2))) > tol) error stop 'cloudy direct reflectance mismatch'
    if (maxval(abs(tdc-tdh(:,1:2))) > tol) error stop 'cloudy direct diffuse mismatch'
    if (maxval(abs(ttc-tth(:,1:2))) > tol) error stop 'cloudy direct transmission mismatch'
  end do
  alb=0.0_jprb
  albd=0.0_jprb
  alb(:,nlev+1)=0.2_jprb
  albd(:,nlev+1)=0.1_jprb
  albh=alb
  albdh=albd
  do k=nlev,1,-1
    do j=1,ng
      inv=1.0_jprb/(1.0_jprb-albh(j,k+1)*rh(j,k))
      albh(j,k)=rh(j,k)+th(j,k)*th(j,k)*albh(j,k+1)*inv
      albdh(j,k)=rdh(j,k)+(tth(j,k)*albdh(j,k+1)+tdh(j,k)*albh(j,k+1))*th(j,k)*inv
    end do
  end do
  call tripleclouds_clear_adding_sw_acc(ng,nlev,rh,th,rdh,tdh,tth,alb,albd)
  if (maxval(abs(alb-albh)) > tol) error stop 'clear adding albedo mismatch'
  if (maxval(abs(albd-albdh)) > tol) error stop 'clear adding direct albedo mismatch'
end program acc_tripleclouds_clear_sw
