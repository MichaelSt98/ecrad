! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_tripleclouds_overlap
  use parkind1, only : jprb
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use radiation_overlap, only : calc_overlap_matrices, calc_tripleclouds_overlap_acc
  implicit none
  integer, parameter :: ncol=5,nlev=4,first=2,last=4
  real(jprb) :: fracs(3,nlev,first:last), op(ncol,nlev-1)
  real(jprb) :: uh(3,3,nlev+1,first:last),vh(3,3,nlev+1,first:last)
  real(jprb) :: ud(3,3,nlev+1,first:last),vd(3,3,nlev+1,first:last)
  real(jprb) :: ch(ncol),cd(ncol),cf,tol
  integer :: i,k,mode,on_host
  logical :: beta
  do i=first,last
    do k=1,nlev
      cf=0.1_jprb*real(mod(i+k,9),jprb)
      fracs(:,k,i)=[1.0_jprb-cf,0.4_jprb*cf,0.6_jprb*cf]
    end do
  end do
  fracs(:,1,first)=[1.0_jprb,0.0_jprb,0.0_jprb]
  fracs(:,2,last)=[0.0_jprb,0.5_jprb,0.5_jprb]
  op=0.3_jprb
  op(first,2)=0.0_jprb
  op(last,3)=1.0_jprb
  tol=100.0_jprb*epsilon(1.0_jprb)
  ch=-1.0_jprb
  cd=-1.0_jprb
  !$acc enter data copyin(fracs,op,cd) create(ud,vd)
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
  do mode=1,2
    beta=mode==2
    call calc_overlap_matrices(nlev,3,first,last,fracs,op,uh,vh,0.5_jprb,0.001_jprb,ch,beta)
    call calc_tripleclouds_overlap_acc(nlev,first,last,fracs,op,ud,vd,0.5_jprb,0.001_jprb,beta,cd)
    !$acc update host(ud,vd,cd) async(1)
    !$acc wait(1)
    if (maxval(abs(ud-uh)) > tol) error stop 'upward overlap mismatch'
    if (maxval(abs(vd-vh)) > tol) error stop 'downward overlap mismatch'
    if (maxval(abs(cd(first:last)-ch(first:last))) > tol) error stop 'cloud cover mismatch'
    if (cd(1) /= -1.0_jprb .or. cd(ncol) /= -1.0_jprb) error stop 'outside columns changed'
  end do
  ! Exercise both denominator branches of beta overlap: identical fractions
  ! with maximum overlap (zero denominator), followed by random overlap.
  fracs(1,:,:)=0.2_jprb
  fracs(2,:,:)=0.3_jprb
  fracs(3,:,:)=0.5_jprb
  do mode=3,4
    if (mode == 3) then
      op=1.0_jprb
    else
      op=0.0_jprb
    end if
    !$acc update device(fracs,op) async(1)
    call calc_overlap_matrices(nlev,3,first,last,fracs,op,uh,vh,0.5_jprb,0.001_jprb,ch,.true.)
    call calc_tripleclouds_overlap_acc(nlev,first,last,fracs,op,ud,vd,0.5_jprb,0.001_jprb,.true.,cd)
    !$acc update host(ud,vd,cd) async(1)
    !$acc wait(1)
    if (.not. (maxval(abs(ud-uh)) <= tol)) error stop 'limiting beta upward overlap mismatch'
    if (.not. (maxval(abs(vd-vh)) <= tol)) error stop 'limiting beta downward overlap mismatch'
    if (.not. (maxval(abs(cd(first:last)-ch(first:last))) <= tol)) error stop 'limiting beta cover mismatch'
    if (cd(1) /= -1.0_jprb .or. cd(ncol) /= -1.0_jprb) error stop 'outside columns changed'
  end do
  !$acc exit data delete(fracs,op,ud,vd,cd)
end program acc_tripleclouds_overlap
