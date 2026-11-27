! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_block_sw
  use parkind1, only : jprb
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use radiation_tripleclouds_sw, only : tripleclouds_block_sw_acc, tripleclouds_clear_optics_sw_acc, &
       & tripleclouds_cloudy_column_sw_acc, tripleclouds_clear_adding_sw_acc, tripleclouds_adding_sw_acc, &
       & tripleclouds_down_column_sw_acc
  implicit none
  integer, parameter :: ng=7,nb=3,nlev=4,first=2,last=5
  integer :: band(ng),j,k,l,reg,mode
  real(jprb) :: mu(first:last),od(ng,nlev,first:last),ssa(ng,nlev,first:last),g(ng,nlev,first:last)
  real(jprb) :: oc(nb,nlev,first:last),sc(nb,nlev,first:last),gc(nb,nlev,first:last)
  real(jprb) :: scale(2:3,nlev,first:last),frac(3,nlev,first:last),v(3,3,nlev+1,first:last)
  real(jprb) :: as(ng,first:last),ads(ng,first:last),incoming(ng,first:last)
  logical :: clear(0:nlev+1,first:last)
  real(jprb) :: r(ng,4,nlev,first:last),t(ng,4,nlev,first:last),rd(ng,4,nlev,first:last)
  real(jprb) :: td(ng,4,nlev,first:last),tt(ng,4,nlev,first:last)
  real(jprb) :: a(ng,4,nlev+1,first:last),ad(ng,4,nlev+1,first:last)
  real(jprb) :: up(ng,4,nlev+1,first:last),dn(ng,4,nlev+1,first:last),beam(ng,4,nlev+1,first:last)
  real(jprb) :: rc(ng,nlev),tc(ng,nlev),rdc(ng,nlev),tdc(ng,nlev),ttc(ng,nlev)
  real(jprb) :: rr(ng,2,nlev),tr(ng,2,nlev),rdr(ng,2,nlev),tdr(ng,2,nlev),ttr(ng,2,nlev)
  real(jprb) :: ac(ng,nlev+1),adc(ng,nlev+1),ar(ng,3,nlev+1),adr(ng,3,nlev+1)
  real(jprb) :: d0(ng,3),b0(ng,3),dc0(ng),bc0(ng)
  real(jprb) :: ur(ng,3,nlev),dr(ng,3,nlev),br(ng,3,nlev)
  real(jprb) :: uc(ng,nlev),dc(ng,nlev),bc(ng,nlev),tol
  tol=1000.0_jprb*epsilon(1.0_jprb)
  band=[1,2,3,1,2,3,1]
  mu=[0.7_jprb,0.05_jprb,0.0_jprb,-0.2_jprb]
  od=0.08_jprb
  od(1,1,:)=0.0_jprb
  ssa=0.4_jprb
  g=0.2_jprb
  oc=0.3_jprb
  sc=0.8_jprb
  gc=0.6_jprb
  scale(2,:,:)=0.5_jprb
  scale(3,:,:)=1.5_jprb
  frac(1,:,:)=0.5_jprb
  frac(2,:,:)=0.25_jprb
  frac(3,:,:)=0.25_jprb
  clear=.false.
  clear(0,:)=.true.
  clear(1,:)=.true.
  clear(nlev+1,:)=.true.
  clear(3,first)=.true.
  clear(nlev,first+1)=.true.
  do j=first,last
    do k=1,nlev
      if (clear(k,j)) frac(:,k,j)=[1.0_jprb,0.0_jprb,0.0_jprb]
    end do
  end do
  v=0.0_jprb
  do j=first,last
    do l=1,nlev+1
      do reg=1,3
        v(reg,reg,l,j)=0.7_jprb
        v(mod(reg,3)+1,reg,l,j)=0.3_jprb
      end do
    end do
  end do
  as=0.2_jprb
  ads=0.3_jprb
  incoming=1.5_jprb
  !$acc enter data copyin(band,mu,clear,od,ssa,g,oc,sc,gc,scale,frac,v,as,ads,incoming) &
  !$acc create(r,t,rd,td,tt,a,ad,up,dn,beam)
  do mode=1,2
    call tripleclouds_block_sw_acc(ng,nb,nlev,first,last,band,mu,clear,od,ssa,g,oc,sc,gc,scale,frac,v, &
         & ads,as,incoming,mode==2,r,t,rd,td,tt,a,ad,up,dn,beam)
    !$acc update host(up,dn,beam)
    if (.not. all(ieee_is_finite(up)) .or. .not. all(ieee_is_finite(dn)) .or. &
         & .not. all(ieee_is_finite(beam))) error stop 'non-finite block flux'
    do j=first,last
      if (mu(j) < 1.0e-10_jprb) then
        if (maxval(abs(up(:,:,:,j))) > tol .or. maxval(abs(dn(:,:,:,j))) > tol .or. &
             & maxval(abs(beam(:,:,:,j))) > tol) error stop 'nonzero nighttime flux'
        cycle
      end if
      !$acc data copyin(od(:,:,j),ssa(:,:,j),g(:,:,j)) create(rc,tc,rdc,tdc,ttc)
      call tripleclouds_clear_optics_sw_acc(ng,nlev,mu(j),od(:,:,j),ssa(:,:,j),g(:,:,j),rc,tc,rdc,tdc,ttc)
      !$acc update host(rc,tc,rdc,tdc,ttc) async(1)
      !$acc wait(1)
      !$acc end data
      call tripleclouds_cloudy_column_sw_acc(ng,nb,nlev,mu(j),band,clear(:,j),od(:,:,j),ssa(:,:,j),g(:,:,j), &
           & oc(:,:,j),sc(:,:,j),gc(:,:,j),scale(:,:,j),mode==2,rr,tr,rdr,tdr,ttr)
      ac=0.0_jprb
      adc=0.0_jprb
      ac(:,nlev+1)=as(:,j)
      adc(:,nlev+1)=mu(j)*ads(:,j)
      call tripleclouds_clear_adding_sw_acc(ng,nlev,rc,tc,rdc,tdc,ttc,ac,adc)
      ar=0.0_jprb
      adr=0.0_jprb
      ar(:,1,nlev+1)=as(:,j)
      adr(:,1,nlev+1)=mu(j)*ads(:,j)
      if (.not. clear(nlev,j)) then
        do reg=2,3
          ar(:,reg,nlev+1)=as(:,j)
          adr(:,reg,nlev+1)=mu(j)*ads(:,j)
        end do
      end if
      call tripleclouds_adding_sw_acc(ng,nlev,clear(:,j),v(:,:,:,j),rc,tc,rdc,tdc,ttc, &
           & rr,tr,rdr,tdr,ttr,ar,adr)
      d0=0.0_jprb
      do reg=1,3
        b0(:,reg)=incoming(:,j)*frac(reg,1,j)
      end do
      dc0=0.0_jprb
      bc0=incoming(:,j)
      call tripleclouds_down_column_sw_acc(ng,nlev,clear(:,j),.true.,v(:,:,:,j),rc,tc,tdc,ttc, &
           & rr,tr,tdr,ttr,ar,adr,ac,adc,d0,b0,dc0,bc0,dr,ur,br,dc,uc,bc)
      if (maxval(abs(up(:,1:3,2:,j)-ur)) > tol) error stop 'block upward mismatch'
      if (maxval(abs(dn(:,1:3,2:,j)-dr)) > tol) error stop 'block diffuse mismatch'
      if (maxval(abs(beam(:,1:3,2:,j)-br)) > tol) error stop 'block direct mismatch'
      if (maxval(abs(up(:,4,2:,j)-uc)) > tol) error stop 'block clear upward mismatch'
      if (maxval(abs(dn(:,4,2:,j)-dc)) > tol) error stop 'block clear diffuse mismatch'
      if (maxval(abs(beam(:,4,2:,j)-bc)) > tol) error stop 'block clear direct mismatch'
    end do
  end do
  !$acc exit data delete(band,mu,clear,od,ssa,g,oc,sc,gc,scale,frac,v,as,ads,incoming,r,t,rd,td,tt,a,ad,up,dn,beam)
end program acc_tripleclouds_block_sw
