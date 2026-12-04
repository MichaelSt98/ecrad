! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_clear_sw
  use parkind1, only : jprb
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use radiation_tc_sw_kernels, only : tripleclouds_clear_optics_sw_acc, tripleclouds_cloudy_optics_sw_acc, &
       & tripleclouds_cloudy_column_sw_acc, tripleclouds_clear_adding_sw_acc, &
       & tripleclouds_adding_sw_acc, tripleclouds_down_layer_sw_acc, tripleclouds_down_column_sw_acc
  use radiation_two_stream, only : calc_ref_trans_sw
  implicit none
  integer, parameter :: ng=7,nlev=4
  real(jprb) :: od(ng,nlev),ssa(ng,nlev),g(ng,nlev),mu,tol
  real(jprb) :: r(ng,nlev),t(ng,nlev),rd(ng,nlev),td(ng,nlev),tt(ng,nlev)
  real(jprb) :: rh(ng,nlev),th(ng,nlev),rdh(ng,nlev),tdh(ng,nlev),tth(ng,nlev)
  real(jprb) :: rc(ng,2),tc(ng,2),rdc(ng,2),tdc(ng,2),ttc(ng,2)
  real(jprb) :: oc(3),sc(3),gc(3),scale(2),ot(ng,2),st(ng,2),gt(ng,2),s1,s2,f
  real(jprb) :: oc_column(3,nlev),sc_column(3,nlev),gc_column(3,nlev),scale_column(2,nlev)
  real(jprb) :: alb(ng,nlev+1),albd(ng,nlev+1),albh(ng,nlev+1),albdh(ng,nlev+1),inv
  real(jprb) :: a3(ng,3,nlev+1),ad3(ng,3,nlev+1),h3(ng,3,nlev+1),hd3(ng,3,nlev+1)
  real(jprb) :: cr(ng,2,nlev),ct(ng,2,nlev),crd(ng,2,nlev),ctd(ng,2,nlev),ctt(ng,2,nlev)
  real(jprb) :: overlap(3,3,nlev+1),below(3),belowd(3)
  real(jprb) :: dn(ng,3),up(ng,3),dd(ng,3),dnh(ng,3),uph(ng,3),ddh(ng,3)
  real(jprb) :: dnc(ng),upc(ng),ddc(ng),dnch(ng),upch(ng),ddch(ng)
  real(jprb) :: profile_dn(ng,3,nlev),profile_up(ng,3,nlev),profile_dd(ng,3,nlev)
  real(jprb) :: profile_dnc(ng,nlev),profile_upc(ng,nlev),profile_ddc(ng,nlev)
  real(jprb) :: mapped_dn(ng,3),mapped_dd(ng,3)
  logical :: clear(0:nlev+1)
  integer :: band(ng),i,k,j,on_host,reg,b,reg2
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
  do k=1,nlev
    oc_column(:,k)=oc*real(k,jprb)
    sc_column(:,k)=sc
    gc_column(:,k)=gc
    scale_column(:,k)=scale
  end do
  clear=.false.
  clear(2)=.true.
  do i=1,2
    call tripleclouds_cloudy_column_sw_acc(ng,3,nlev,mu,band,clear,od,ssa,g, &
         & oc_column,sc_column,gc_column,scale_column,i == 2,cr,ct,crd,ctd,ctt)
    do k=1,nlev
      if (clear(k)) then
        if (any(cr(:,:,k) /= 0.0_jprb) .or. any(ct(:,:,k) /= 0.0_jprb) .or. &
             & any(crd(:,:,k) /= 0.0_jprb) .or. any(ctd(:,:,k) /= 0.0_jprb) .or. &
             & any(ctt(:,:,k) /= 0.0_jprb)) error stop 'clear layer should be zero'
      else
        call tripleclouds_cloudy_optics_sw_acc(ng,3,mu,band,od(:,k),ssa(:,k),g(:,k), &
             & oc_column(:,k),sc_column(:,k),gc_column(:,k),scale_column(:,k),i == 2,rc,tc,rdc,tdc,ttc)
        if (maxval(abs(cr(:,:,k)-rc)) > tol .or. maxval(abs(ct(:,:,k)-tc)) > tol .or. &
             & maxval(abs(crd(:,:,k)-rdc)) > tol .or. maxval(abs(ctd(:,:,k)-tdc)) > tol .or. &
             & maxval(abs(ctt(:,:,k)-ttc)) > tol) error stop 'column cloudy optics mismatch'
      end if
    end do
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
  do k=1,nlev
    do reg=1,2
      cr(:,reg,k)=0.08_jprb*reg
      ct(:,reg,k)=0.7_jprb
      crd(:,reg,k)=0.03_jprb*reg
      ctd(:,reg,k)=0.05_jprb
      ctt(:,reg,k)=0.6_jprb
    end do
  end do
  overlap=0.0_jprb
  do k=1,nlev+1
    do reg=1,3
      overlap(reg,reg,k)=0.7_jprb
      overlap(mod(reg,3)+1,reg,k)=0.3_jprb
    end do
  end do
  clear=.false.
  clear(0)=.true.
  clear(1)=.true.
  clear(2)=.true.
  clear(nlev+1)=.true.
  a3=0.0_jprb
  ad3=0.0_jprb
  a3(:,:,nlev+1)=0.2_jprb
  ad3(:,:,nlev+1)=0.1_jprb
  h3=a3
  hd3=ad3
  do k=nlev,1,-1
    do j=1,ng
      below=0.0_jprb
      belowd=0.0_jprb
      inv=1.0_jprb/(1.0_jprb-h3(j,1,k+1)*rh(j,k))
      below(1)=rh(j,k)+th(j,k)*th(j,k)*h3(j,1,k+1)*inv
      belowd(1)=rdh(j,k)+(tth(j,k)*hd3(j,1,k+1)+tdh(j,k)*h3(j,1,k+1))*th(j,k)*inv
      if (.not. clear(k)) then
        do reg=2,3
          inv=1.0_jprb/(1.0_jprb-h3(j,reg,k+1)*cr(j,reg-1,k))
          below(reg)=cr(j,reg-1,k)+ct(j,reg-1,k)**2*h3(j,reg,k+1)*inv
          belowd(reg)=crd(j,reg-1,k)+(ctt(j,reg-1,k)*hd3(j,reg,k+1) &
               & +ctd(j,reg-1,k)*h3(j,reg,k+1))*ct(j,reg-1,k)*inv
        end do
      end if
      do reg=1,3
        if (clear(k) .and. clear(k-1)) then
          h3(j,reg,k)=below(reg)
          hd3(j,reg,k)=belowd(reg)
        else
          do reg2=1,3
            h3(j,reg,k)=h3(j,reg,k)+below(reg2)*overlap(reg2,reg,k)
            hd3(j,reg,k)=hd3(j,reg,k)+belowd(reg2)*overlap(reg2,reg,k)
          end do
        end if
      end do
    end do
  end do
  call tripleclouds_adding_sw_acc(ng,nlev,clear,overlap,rh,th,rdh,tdh,tth,cr,ct,crd,ctd,ctt,a3,ad3)
  if (maxval(abs(a3-h3)) > tol) error stop 'all-sky adding albedo mismatch'
  if (maxval(abs(ad3-hd3)) > tol) error stop 'all-sky adding direct mismatch'
  do i=1,2
    dn=0.15_jprb
    dd=0.45_jprb
    dnc=0.2_jprb
    ddc=0.5_jprb
    dnh=dn
    ddh=dd
    dnch=dnc
    ddch=ddc
    do j=1,ng
      dnch(j)=(th(j,1)*dnch(j)+ddch(j)*(tth(j,1)*albdh(j,2)*rh(j,1)+tdh(j,1))) &
           & /(1.0_jprb-rh(j,1)*albh(j,2))
      ddch(j)=tth(j,1)*ddch(j)
      upch(j)=ddch(j)*albdh(j,2)+dnch(j)*albh(j,2)
      dnh(j,1)=(th(j,1)*dnh(j,1)+ddh(j,1)*(tth(j,1)*hd3(j,1,2)*rh(j,1)+tdh(j,1))) &
           & /(1.0_jprb-rh(j,1)*h3(j,1,2))
      ddh(j,1)=tth(j,1)*ddh(j,1)
      uph(j,1)=ddh(j,1)*hd3(j,1,2)+dnh(j,1)*h3(j,1,2)
      do reg=2,3
        if (i == 1) then
          dnh(j,reg)=0.0_jprb
          ddh(j,reg)=0.0_jprb
          uph(j,reg)=0.0_jprb
        else
          dnh(j,reg)=(ct(j,reg-1,1)*dnh(j,reg)+ddh(j,reg) &
               & *(ctt(j,reg-1,1)*hd3(j,reg,2)*cr(j,reg-1,1)+ctd(j,reg-1,1))) &
               & /(1.0_jprb-cr(j,reg-1,1)*h3(j,reg,2))
          ddh(j,reg)=ctt(j,reg-1,1)*ddh(j,reg)
          uph(j,reg)=ddh(j,reg)*hd3(j,reg,2)+dnh(j,reg)*h3(j,reg,2)
        end if
      end do
    end do
    call tripleclouds_down_layer_sw_acc(ng,i==1,.true.,rh(:,1),th(:,1),tdh(:,1),tth(:,1), &
         & cr(:,:,1),ct(:,:,1),ctd(:,:,1),ctt(:,:,1),h3(:,:,2),hd3(:,:,2),albh(:,2),albdh(:,2), &
         & dn,up,dd,dnc,upc,ddc)
    if (maxval(abs(dn-dnh)) > tol .or. maxval(abs(up-uph)) > tol .or. &
         & maxval(abs(dd-ddh)) > tol) error stop 'all-sky downward mismatch'
    if (maxval(abs(dnc-dnch)) > tol .or. maxval(abs(upc-upch)) > tol .or. &
         & maxval(abs(ddc-ddch)) > tol) error stop 'clear downward mismatch'
  end do
  ! Compare the complete sweep against the independently tested layer kernel
  ! and host overlap, with clear/cloudy transitions and clear diagnostics on/off.
  do i=1,2
    dn=0.15_jprb
    dd=0.45_jprb
    dnc=0.2_jprb
    ddc=0.5_jprb
    call tripleclouds_down_column_sw_acc(ng,nlev,clear,i==1,overlap,rh,th,tdh,tth, &
         & cr,ct,ctd,ctt,h3,hd3,albh,albdh,dn,dd,dnc,ddc, &
         & profile_dn,profile_up,profile_dd,profile_dnc,profile_upc,profile_ddc)
    if (.not. all(ieee_is_finite(profile_dn)) .or. .not. all(ieee_is_finite(profile_up)) .or. &
         & .not. all(ieee_is_finite(profile_dd)) .or. .not. all(ieee_is_finite(profile_dnc)) .or. &
         & .not. all(ieee_is_finite(profile_upc)) .or. .not. all(ieee_is_finite(profile_ddc))) &
         & error stop 'non-finite column shortwave sweep'
    do k=1,nlev
      call tripleclouds_down_layer_sw_acc(ng,clear(k),i==1,rh(:,k),th(:,k),tdh(:,k),tth(:,k), &
           & cr(:,:,k),ct(:,:,k),ctd(:,:,k),ctt(:,:,k),h3(:,:,k+1),hd3(:,:,k+1),albh(:,k+1),albdh(:,k+1), &
           & dn,up,dd,dnc,upc,ddc)
      if (.not. (clear(k) .and. clear(k+1))) then
        mapped_dn=0.0_jprb
        mapped_dd=0.0_jprb
        do reg=1,3
          do reg2=1,3
            mapped_dn(:,reg)=mapped_dn(:,reg)+overlap(reg,reg2,k+1)*dn(:,reg2)
            mapped_dd(:,reg)=mapped_dd(:,reg)+overlap(reg,reg2,k+1)*dd(:,reg2)
          end do
        end do
        dn=mapped_dn
        dd=mapped_dd
      end if
      if (maxval(abs(profile_dn(:,:,k)-dn)) > tol) error stop 'column diffuse downward mismatch'
      if (maxval(abs(profile_dd(:,:,k)-dd)) > tol) error stop 'column direct downward mismatch'
      if (maxval(abs(profile_up(:,:,k)-up)) > tol) error stop 'column upward mismatch'
      if (i == 1) then
        if (maxval(abs(profile_dnc(:,k)-dnc)) > tol) error stop 'column clear diffuse mismatch'
        if (maxval(abs(profile_ddc(:,k)-ddc)) > tol) error stop 'column clear direct mismatch'
        if (maxval(abs(profile_upc(:,k)-upc)) > tol) error stop 'column clear upward mismatch'
      end if
    end do
  end do
end program acc_tripleclouds_clear_sw
