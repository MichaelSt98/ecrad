! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_adding_lw
  use parkind1, only : jprb
  use openacc, only : acc_on_device, acc_device_host
  use radiation_tripleclouds_lw, only : tripleclouds_adding_up_lw_acc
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
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'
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
  !$acc exit data delete(top,clear,frac,u,v,refl,trans,su,sd,emission,albedo,ta,ts)
end program acc_tripleclouds_adding_lw
