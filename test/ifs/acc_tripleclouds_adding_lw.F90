! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_adding_lw
  use parkind1, only : jprb
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use radiation_tc_lw_kernels, only : tripleclouds_adding_up_lw_acc, tripleclouds_sweep_down_lw_acc, &
       & tripleclouds_block_sweep_lw_acc
  use radiation_matrix, only : singlemat_x_vec
  implicit none
  integer, parameter :: ng=5,nlev=4,first=2,last=4
  integer :: top(first:last),i,k,r,s,g,on_host
  logical :: clear(0:nlev+1,first:last)
  real(jprb) :: frac(3,nlev,first:last),u(3,3,nlev+1,first:last),v(3,3,nlev+1,first:last)
  real(jprb) :: refl(ng,3,nlev,first:last),trans(ng,3,nlev,first:last)
  real(jprb) :: su(ng,3,nlev,first:last),sd(ng,3,nlev,first:last)
  real(jprb) :: emission(ng,first:last),albedo(ng,first:last)
  real(jprb) :: ta(ng,3,nlev+1,first:last),ts(ng,3,nlev+1,first:last)
  real(jprb) :: tah(ng,3,nlev+1,first:last),tsh(ng,3,nlev+1,first:last)
  real(jprb) :: ba(ng,3),bs(ng,3),inv(ng,3),tol
  real(jprb) :: ftop(ng),fu(ng,3,nlev+1),fd(ng,3,nlev+1)
  real(jprb) :: fuh(ng,3,nlev+1),fdh(ng,3,nlev+1),down(ng,3),up(ng,3)
  real(jprb) :: tc(ng,nlev,first:last),suc(ng,nlev,first:last),dc(ng,nlev+1,first:last)
  real(jprb) :: bu(ng,3,nlev+1,first:last),bd(ng,3,nlev+1,first:last)

  clear=.false.
  clear(0,:)=.true.
  clear(nlev+1,:)=.true.
  clear(2,first)=.true.
  clear(3,first)=.true.
  top=[1,2,nlev+1]
  clear(:,last)=.true.
  frac=1.0_jprb/3.0_jprb
  u=0.1_jprb
  v=0.1_jprb
  do r=1,3
    u(r,r,:,:)=0.8_jprb
    v(r,r,:,:)=0.8_jprb
  end do
  do i=first,last
    do k=1,nlev
      do r=1,3
        do g=1,ng
          refl(g,r,k,i)=0.01_jprb*real(r,jprb)
          trans(g,r,k,i)=0.65_jprb+0.01_jprb*real(g,jprb)
          su(g,r,k,i)=0.04_jprb*real(k+r,jprb)
          sd(g,r,k,i)=0.03_jprb*real(k+g,jprb)
        end do
      end do
    end do
  end do
  emission=2.0_jprb
  albedo=0.2_jprb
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
  !$acc enter data copyin(top,clear,frac,u,v,refl,trans,su,sd,emission,albedo) create(ta,ts)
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
  call tripleclouds_adding_up_lw_acc(ng,nlev,first,last,top,clear,frac,u,v,refl,trans,su,sd, &
       & emission,albedo,ta,ts)
  !$acc update host(ta,ts) async(1)
  !$acc wait(1)
  tol=100.0_jprb*epsilon(1.0_jprb)
  do i=first,last
    if (maxval(abs(ta(:,:,top(i):nlev+1,i)-tah(:,:,top(i):nlev+1,i))) > tol) &
         & error stop 'total albedo mismatch'
    if (maxval(abs(ts(:,:,top(i):nlev+1,i)-tsh(:,:,top(i):nlev+1,i))) > tol) &
         & error stop 'total source mismatch'
  end do
  i=first
  ftop=0.25_jprb
  do r=1,3
    down(:,r)=v(r,1,top(i),i)*ftop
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
  !$acc enter data copyin(ftop) create(fu,fd)
  call tripleclouds_sweep_down_lw_acc(ng,nlev,top(i),clear(:,i),v(:,:,:,i),refl(:,:,:,i), &
       & trans(:,:,:,i),sd(:,:,:,i),ta(:,:,:,i),ts(:,:,:,i),ftop,fu,fd)
  !$acc update host(fu,fd) async(1)
  !$acc wait(1)
  if (maxval(abs(fu(:,:,top(i)+1:nlev+1)-fuh(:,:,top(i)+1:nlev+1))) > tol) &
       & error stop 'sweep up mismatch'
  if (maxval(abs(fd(:,:,top(i)+1:nlev+1)-fdh(:,:,top(i)+1:nlev+1))) > tol) &
       & error stop 'sweep down mismatch'
  !$acc exit data delete(ftop,fu,fd)
  tc=0.7_jprb
  suc=0.1_jprb
  dc=0.25_jprb
  !$acc enter data copyin(tc,suc,dc) create(bu,bd)
  call tripleclouds_block_sweep_lw_acc(ng,nlev,first,last,top,clear,v,refl,trans,sd,ta,ts,tc,suc,dc,bu,bd)
  !$acc update host(bu,bd) async(1)
  !$acc wait(1)
  if (.not. all(ieee_is_finite(bu)) .or. .not. all(ieee_is_finite(bd))) error stop 'non-finite block sweep'
  do i=first,last
    fuh=0.0_jprb
    fdh=0.0_jprb
    fdh(:,1,1:top(i))=dc(:,1:top(i),i)
    fuh(:,1,top(i))=tsh(:,1,top(i),i)+tah(:,1,top(i),i)*dc(:,top(i),i)
    do k=top(i)-1,1,-1
      fuh(:,1,k)=tc(:,k,i)*fuh(:,1,k+1)+suc(:,k,i)
    end do
    do r=1,3
      down(:,r)=v(r,1,top(i),i)*dc(:,top(i),i)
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
    if (maxval(abs(bu(:,:,:,i)-fuh)) > tol) error stop 'block sweep up mismatch'
    if (maxval(abs(bd(:,:,:,i)-fdh)) > tol) error stop 'block sweep down mismatch'
  end do
  !$acc exit data delete(tc,suc,dc,bu,bd)
  !$acc exit data delete(top,clear,frac,u,v,refl,trans,su,sd,emission,albedo,ta,ts)
end program acc_tripleclouds_adding_lw
