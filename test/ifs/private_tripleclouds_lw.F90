! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
! Adapted from the donor comparison fixture in poc/ecckd-tc-lw.
program private_tripleclouds_lw
  use parkind1, only : jprb
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use openacc, only : acc_on_device, acc_device_host
  use radiation_tripleclouds_lw_acc, only : tripleclouds_adding_up_lw_acc, tripleclouds_sweep_down_lw_acc
  use radiation_matrix, only : singlemat_x_vec
  implicit none
  integer, parameter :: ng=7,nlev=9,ncol=67,first=5,last=60
  real(jprb), parameter :: sentinel=-1234.5_jprb
  integer :: top(ncol),i,k,r,s,g,on_host,ipass
  logical :: clear(0:nlev+1,ncol)
  real(jprb) :: frac(3,nlev,ncol),u(3,3,nlev+1,ncol),v(3,3,nlev+1,ncol)
  real(jprb) :: refl(ng,3,nlev,ncol),trans(ng,3,nlev,ncol),su(ng,3,nlev,ncol),sd(ng,3,nlev,ncol)
  real(jprb) :: refl_a(ng,3,nlev,ncol),su_a(ng,3,nlev,ncol)
  real(jprb) :: emission(ng,ncol),albedo(ng,ncol),ftop(ng,ncol),ftop_a(ng,ncol)
  real(jprb) :: ta(ng,3,nlev+1,ncol),ts(ng,3,nlev+1,ncol)
  real(jprb) :: tah(ng,3,nlev+1,ncol),tsh(ng,3,nlev+1,ncol)
  real(jprb) :: fu(ng,3,nlev+1,ncol),fd(ng,3,nlev+1,ncol)
  real(jprb) :: fua(ng,3,nlev+1,ncol),fda(ng,3,nlev+1,ncol)
  real(jprb) :: taa(ng,3,nlev+1,ncol),tsa(ng,3,nlev+1,ncol)
  real(jprb) :: tab(ng,3,nlev+1,ncol),tsb(ng,3,nlev+1,ncol)
  real(jprb) :: fub(ng,3,nlev+1,ncol),fdb(ng,3,nlev+1,ncol)
  real(jprb) :: ba(ng,3),bs(ng,3),inv(ng,3),tol
  real(jprb) :: fuh(ng,3,nlev+1),fdh(ng,3,nlev+1),down(ng,3),up(ng,3)
  real(jprb) :: maxerr(4)
  character(len=32) :: mode

  call get_command_argument(1,mode)
  if (trim(mode)=='controls') then
    call controls()
    stop
  else if (len_trim(mode)/=0 .and. trim(mode)/='host-fixture') then
    error stop 'unknown test mode'
  end if

  clear=.false.
  clear(0,:)=.true.
  clear(nlev+1,:)=.true.
  do i=1,ncol
    top(i)=1+mod(i,nlev)
    do k=1,nlev
      clear(k,i)=mod(i+2*k,5)==0 .or. mod(i,7)==0
    end do
    if (mod(i,11)==0) then
      clear(:,i)=.true.
      top(i)=nlev+1
    end if
  end do
  if (.not. any(top(first:last)==nlev+1) .or. .not. any(top(first:last)>1 .and. top(first:last)<=nlev)) &
       & error stop 'fixture must contain empty and non-one-based sweeps'
  frac(1,:,:)=0.5_jprb
  frac(2,:,:)=0.3_jprb
  frac(3,:,:)=0.2_jprb
  u=0.1_jprb
  v=0.1_jprb
  do r=1,3
    u(r,r,:,:)=0.8_jprb
    v(r,r,:,:)=0.8_jprb
  end do
  do i=1,ncol
    do k=1,nlev
      do r=1,3
        do g=1,ng
          refl(g,r,k,i)=0.006_jprb*real(r,jprb)+0.0001_jprb*real(mod(i+k,7),jprb)
          trans(g,r,k,i)=0.65_jprb+0.01_jprb*real(g,jprb)
          su(g,r,k,i)=0.004_jprb*real(k+r+i,jprb)
          sd(g,r,k,i)=0.003_jprb*real(k+g+i,jprb)
        end do
      end do
    end do
    emission(:,i)=2.0_jprb+0.001_jprb*real(i,jprb)
    albedo(:,i)=0.2_jprb
    ftop(:,i)=0.25_jprb+0.001_jprb*real(i,jprb)
  end do
  refl_a=refl
  su_a=su
  ftop_a=ftop
  ta=sentinel
  ts=sentinel
  fu=sentinel
  fd=sentinel
  tol=100.0_jprb*epsilon(1.0_jprb)
  !$acc enter data copyin(top,clear,frac,u,v,refl,trans,su,sd,emission,albedo,ftop,ta,ts,fu,fd)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (trim(mode)=='host-fixture') then
    if (on_host /= 1) error stop 'host-fixture requires host execution'
  else
    if (on_host /= 0) error stop 'device execution required'
  end if
  open(77,file='device-snapshot.bin',access='stream',form='unformatted',status='replace')
  do ipass=1,6
    refl=refl_a
    su=su_a
    ftop=ftop_a
    if (ipass == 2 .or. ipass == 4) then
      refl(:,:, :,first:last)=refl(:,:, :,first:last)+0.003_jprb
    end if
    if (ipass == 2 .or. ipass == 5) then
      su(:,:, :,first:last)=su(:,:, :,first:last)*1.1_jprb
    end if
    if (ipass == 2 .or. ipass == 6) then
      ftop(:,first:last)=ftop(:,first:last)+0.07_jprb
    end if
    maxerr=0.0_jprb
    ta=sentinel
    ts=sentinel
    fu=sentinel
    fd=sentinel
    !$acc update device(refl,su,ftop,ta,ts,fu,fd) async(1)
    tah=0.0_jprb
    tsh=0.0_jprb
    do i=first,last
      do r=1,3
        tah(:,r,nlev+1,i)=albedo(:,i)
        tsh(:,r,nlev+1,i)=frac(r,nlev,i)*emission(:,i)
      end do
      do k=nlev,top(i),-1
        ba=0.0_jprb
        bs=0.0_jprb
        if (clear(k,i)) then
          inv(:,1)=1.0_jprb/(1.0_jprb-tah(:,1,k+1,i)*refl(:,1,k,i))
          ba(:,1)=refl(:,1,k,i)+trans(:,1,k,i)*trans(:,1,k,i)*tah(:,1,k+1,i)*inv(:,1)
          bs(:,1)=su(:,1,k,i)+trans(:,1,k,i)*(tsh(:,1,k+1,i)+tah(:,1,k+1,i)*sd(:,1,k,i))*inv(:,1)
        else
          inv=1.0_jprb/(1.0_jprb-tah(:,:,k+1,i)*refl(:,:,k,i))
          ba=refl(:,:,k,i)+trans(:,:,k,i)*trans(:,:,k,i)*tah(:,:,k+1,i)*inv
          bs=su(:,:,k,i)+trans(:,:,k,i)*(tsh(:,:,k+1,i)+tah(:,:,k+1,i)*sd(:,:,k,i))*inv
        end if
        if (clear(k,i).and.clear(k-1,i)) then
          tah(:,:,k,i)=ba
          tsh(:,:,k,i)=bs
        else
          tsh(:,:,k,i)=singlemat_x_vec(ng,ng,3,u(:,:,k,i),bs)
          do r=1,3
            do s=1,3
              tah(:,r,k,i)=tah(:,r,k,i)+ba(:,s)*v(s,r,k,i)
            end do
          end do
        end if
      end do
    end do
    if (.not. all(ieee_is_finite(tah)) .or. .not. all(ieee_is_finite(tsh))) &
         & error stop 'nonfinite adding reference'
    call tripleclouds_adding_up_lw_acc(ng,nlev,first,last,top(first:last),clear(:,first:last), &
         & frac(:,:,first:last),u(:,:,:,first:last),v(:,:,:,first:last),refl(:,:,:,first:last), &
         & trans(:,:,:,first:last),su(:,:,:,first:last),sd(:,:,:,first:last), &
         & emission(:,first:last),albedo(:,first:last),ta(:,:,:,first:last),ts(:,:,:,first:last))
    !$acc update host(ta,ts) async(1)
    !$acc wait(1)
    if (.not. all(ieee_is_finite(ta)) .or. .not. all(ieee_is_finite(ts))) error stop 'nonfinite adding'
    if (any(ta(:,:,:,1:first-1)/=sentinel) .or. any(ta(:,:,:,last+1:ncol)/=sentinel) .or. &
         & any(ts(:,:,:,1:first-1)/=sentinel) .or. any(ts(:,:,:,last+1:ncol)/=sentinel)) &
         & error stop 'adding modified inactive storage'
    do i=first,last
      if (any(ta(:,:,1:top(i)-1,i)/=0.0_jprb) .or. &
           & any(ts(:,:,1:top(i)-1,i)/=0.0_jprb)) error stop 'adding upper padding'
      maxerr(1)=max(maxerr(1),maxval(abs(ta(:,:,top(i):nlev+1,i)-tah(:,:,top(i):nlev+1,i))))
      maxerr(2)=max(maxerr(2),maxval(abs(ts(:,:,top(i):nlev+1,i)-tsh(:,:,top(i):nlev+1,i))))
      if (.not. matches(ta(:,:,top(i):nlev+1,i:i),tah(:,:,top(i):nlev+1,i:i),tol)) &
           & error stop 'total albedo mismatch'
      if (.not. matches(ts(:,:,top(i):nlev+1,i:i),tsh(:,:,top(i):nlev+1,i:i),tol)) &
           & error stop 'total source mismatch'
      call tripleclouds_sweep_down_lw_acc(ng,nlev,top(i),clear(:,i),v(:,:,:,i),refl(:,:,:,i), &
           & trans(:,:,:,i),sd(:,:,:,i),ta(:,:,:,i),ts(:,:,:,i),ftop(:,i),fu(:,:,:,i),fd(:,:,:,i))
    end do
    !$acc update host(fu,fd) async(1)
    !$acc wait(1)
    if (.not. all(ieee_is_finite(fu)) .or. .not. all(ieee_is_finite(fd))) error stop 'nonfinite sweep'
    if (any(fu(:,:,:,1:first-1)/=sentinel) .or. any(fu(:,:,:,last+1:ncol)/=sentinel) .or. &
         & any(fd(:,:,:,1:first-1)/=sentinel) .or. any(fd(:,:,:,last+1:ncol)/=sentinel)) &
         & error stop 'sweep modified inactive storage'
    do i=first,last
      if (any(fu(:,:,1:top(i),i)/=sentinel) .or. any(fd(:,:,1:top(i),i)/=sentinel)) &
           & error stop 'sweep modified upper padding'
      do r=1,3
        down(:,r)=v(r,1,top(i),i)*ftop(:,i)
      end do
      do k=top(i),nlev
        if (clear(k,i)) then
          down(:,1)=(trans(:,1,k,i)*down(:,1)+refl(:,1,k,i)*tsh(:,1,k+1,i)+sd(:,1,k,i)) &
               & /(1.0_jprb-refl(:,1,k,i)*tah(:,1,k+1,i))
          up(:,1)=tsh(:,1,k+1,i)+down(:,1)*tah(:,1,k+1,i)
          down(:,2:3)=0.0_jprb
          up(:,2:3)=0.0_jprb
        else
          down=(trans(:,:,k,i)*down+refl(:,:,k,i)*tsh(:,:,k+1,i)+sd(:,:,k,i)) &
               & /(1.0_jprb-refl(:,:,k,i)*tah(:,:,k+1,i))
          up=tsh(:,:,k+1,i)+down*tah(:,:,k+1,i)
        end if
        if (.not.(clear(k,i).and.clear(k+1,i))) down=singlemat_x_vec(ng,ng,3,v(:,:,k+1,i),down)
        fuh(:,:,k+1)=up
        fdh(:,:,k+1)=down
      end do
      if (top(i)<=nlev) then
        if (.not. all(ieee_is_finite(fuh(:,:,top(i)+1:nlev+1))) .or. &
             & .not. all(ieee_is_finite(fdh(:,:,top(i)+1:nlev+1)))) error stop 'nonfinite sweep reference'
        maxerr(3)=max(maxerr(3),maxval(abs(fu(:,:,top(i)+1:nlev+1,i)-fuh(:,:,top(i)+1:nlev+1))))
        maxerr(4)=max(maxerr(4),maxval(abs(fd(:,:,top(i)+1:nlev+1,i)-fdh(:,:,top(i)+1:nlev+1))))
        if (.not. matches(fu(:,:,top(i)+1:nlev+1,i:i), &
             & spread(fuh(:,:,top(i)+1:nlev+1),4,1),tol)) &
             & error stop 'sweep up mismatch'
        if (.not. matches(fd(:,:,top(i)+1:nlev+1,i:i), &
             & spread(fdh(:,:,top(i)+1:nlev+1),4,1),tol)) &
             & error stop 'sweep down mismatch'
      end if
    end do
    write(*,'(a,i0,a,4(es24.16,1x),a,es24.16)') 'LW_METRIC pass=',ipass, &
         & ' max_abs_albedo_source_up_down=',maxerr,' tolerance=',tol
    if (ipass==1) then
      taa=ta
      tsa=ts
      fua=fu
      fda=fd
    else if (ipass==2) then
      if (all(ta==taa) .or. all(ts==tsa) .or. all(fu==fua) .or. all(fd==fda)) &
           & error stop 'B failed to change outputs'
      tab=ta
      tsb=ts
      fub=fu
      fdb=fd
    else if (ipass==3) then
      if (any(ta/=taa) .or. any(ts/=tsa) .or. any(fu/=fua) .or. any(fd/=fda)) &
           & error stop 'A not restored exactly'
    else if (ipass==4) then
      if (matches(ta,taa,tol) .or. matches(ts,tsa,tol) .or. &
           & matches(fu,fua,tol) .or. matches(fd,fda,tol)) error stop 'reflectance-only B not detected'
    else if (ipass==5) then
      if (any(ta/=taa) .or. matches(ts,tsa,tol) .or. &
           & matches(fu,fua,tol) .or. matches(fd,fda,tol)) error stop 'source-only B not isolated'
    else
      if (any(ta/=taa) .or. any(ts/=tsa) .or. matches(fu,fua,tol) .or. matches(fd,fda,tol)) &
           & error stop 'incoming-only B not isolated'
    end if
    if (ipass<=3) write(77) ta,ts,fu,fd
  end do
  close(77)

  ! Host fallback has shared memory, so omitted updates cannot model stale
  ! device mappings. It is only a numerical/fixture preflight.
  if (trim(mode)/='host-fixture') then
  ! Restore A after the separate perturbation cases.
  refl=refl_a
  su=su_a
  ftop=ftop_a
  !$acc update device(refl,su,ftop) async(1)
  call run_device()
  if (any(ta/=taa) .or. any(ts/=tsa) .or. any(fu/=fua) .or. any(fd/=fda)) &
       & error stop 'A restore before stale controls failed'

  ! Omit the A->B input update intentionally. Outputs must remain A and
  ! the same comparison used below must reject each stale B result.
  refl(:,:,:,first:last)=refl_a(:,:,:,first:last)+0.003_jprb
  su(:,:,:,first:last)=su_a(:,:,:,first:last)*1.1_jprb
  ftop(:,first:last)=ftop_a(:,first:last)+0.07_jprb
  call run_device()
  if (any(ta/=taa) .or. any(ts/=tsa) .or. any(fu/=fua) .or. any(fd/=fda)) &
       & error stop 'omitted-refresh control did not retain A'
  if (matches(ta,tab,tol) .or. matches(ts,tsb,tol) .or. &
       & matches(fu,fub,tol) .or. matches(fd,fdb,tol)) error stop 'stale B not detected'
  ! Upload B, verify the live result, then omit the B->A update.
  !$acc update device(refl,su,ftop) async(1)
  call run_device()
  if (any(ta/=tab) .or. any(ts/=tsb) .or. any(fu/=fub) .or. any(fd/=fdb)) &
       & error stop 'B restore before reverse stale control failed'
  refl=refl_a
  su=su_a
  ftop=ftop_a
  call run_device()
  if (any(ta/=tab) .or. any(ts/=tsb) .or. any(fu/=fub) .or. any(fd/=fdb)) &
       & error stop 'omitted reverse refresh did not retain B'
  if (matches(ta,taa,tol) .or. matches(ts,tsa,tol) .or. &
       & matches(fu,fua,tol) .or. matches(fd,fda,tol)) error stop 'live stale A not detected'
  end if
  !$acc exit data delete(top,clear,frac,u,v,refl,trans,su,sd,emission,albedo,ftop,ta,ts,fu,fd)
  if (trim(mode)=='host-fixture') then
    print *, 'PASS host LW fixture without device stale controls'
  else
    print *, 'PASS private LW recurrence and stale controls'
  end if
contains
  subroutine run_device()
    integer :: jcol
    call tripleclouds_adding_up_lw_acc(ng,nlev,first,last,top(first:last),clear(:,first:last), &
         & frac(:,:,first:last),u(:,:,:,first:last),v(:,:,:,first:last),refl(:,:,:,first:last), &
         & trans(:,:,:,first:last),su(:,:,:,first:last),sd(:,:,:,first:last), &
         & emission(:,first:last),albedo(:,first:last),ta(:,:,:,first:last),ts(:,:,:,first:last))
    do jcol=first,last
      call tripleclouds_sweep_down_lw_acc(ng,nlev,top(jcol),clear(:,jcol),v(:,:,:,jcol),refl(:,:,:,jcol), &
           & trans(:,:,:,jcol),sd(:,:,:,jcol),ta(:,:,:,jcol),ts(:,:,:,jcol),ftop(:,jcol), &
           & fu(:,:,:,jcol),fd(:,:,:,jcol))
    end do
    !$acc update host(ta,ts,fu,fd) async(1)
    !$acc wait(1)
  end subroutine run_device

  logical function matches(actual,reference,threshold)
    real(jprb), intent(in) :: actual(:,:,:,:),reference(:,:,:,:),threshold
    matches=.false.
    if (.not. all(ieee_is_finite(actual)) .or. .not. all(ieee_is_finite(reference))) return
    matches=maxval(abs(actual-reference))<=threshold
  end function matches

  subroutine controls()
    real(jprb) :: actual(1,1,1,2),reference(1,1,1,2)
    reference=sentinel
    actual=reference
    if (.not. matches(actual,reference,0.0_jprb)) error stop 'valid control rejected'
    actual(1,1,1,1)=sentinel+1.0_jprb
    if (matches(actual,reference,0.0_jprb)) error stop 'corruption not detected'
    actual=reference
    actual(1,1,1,1)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (matches(actual,reference,0.0_jprb)) error stop 'NaN not detected'
    print *, 'LW_CONTROLS_PASSED'
  end subroutine controls
end program private_tripleclouds_lw
