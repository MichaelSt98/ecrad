! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Exercise both gas-preparation symbols in one process.  The CPU and GPU
! paths are compared only for this deterministic component, not for McICA.
program rrtmg_coexistence
  use parkind1, only : jprb
  use parrrtm, only : jpinpx, jpxsec
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none

  integer, parameter :: ncol=7, first=3, last=5, nactive=last-first+1, nlev=4
  real(jprb) :: ph(ncol,nlev+1), p(ncol,nlev), th(ncol,nlev+1), t(ncol,nlev)
  real(jprb) :: q(ncol,nlev), gas(ncol,nlev)
  real(jprb) :: dry(nactive,nlev,2), broad(nactive,nlev,2)
  real(jprb) :: wkl(nactive,jpinpx,nlev,2), wx(nactive,jpxsec,nlev,2)
  real(jprb) :: avel(nactive,nlev,2), tavel(nactive,nlev,2)
  real(jprb) :: z(nactive,0:nlev,2), tz(nactive,0:nlev,2)
  integer :: reflect(nactive,2), i, k, iteration

#include "rrtm_prepare_gases.intfb.h"
#define RRTM_PREPARE_GASES RRTM_PREPARE_GASES_CPU
#include "rrtm_prepare_gases.intfb.h"
#undef RRTM_PREPARE_GASES

  do k=1,nlev+1
    do i=1,ncol
      ph(i,k) = 1000.0_jprb + 20000.0_jprb*real(k-1,jprb) + real(i,jprb)
      th(i,k) = 210.0_jprb + 10.0_jprb*real(k,jprb)
    end do
  end do
  p = 0.5_jprb*(ph(:,1:nlev)+ph(:,2:nlev+1))
  t = 0.5_jprb*(th(:,1:nlev)+th(:,2:nlev+1))
  q = 0.002_jprb
  gas = 1.0e-6_jprb

  do iteration=1,2
    call rrtm_prepare_gases_cpu(first,last,ncol,nlev,ph,p,th,t,q,gas,gas,gas,gas,gas,gas,gas,gas,gas, &
         & dry(:,:,1),broad(:,:,1),wkl(:,:,:,1),wx(:,:,:,1),avel(:,:,1),tavel(:,:,1),z(:,:,1),tz(:,:,1),reflect(:,1))

    !$acc data copyin(ph,p,th,t,q,gas) copyout(dry(:,:,2),broad(:,:,2),wkl(:,:,:,2),wx(:,:,:,2), &
    !$acc& avel(:,:,2),tavel(:,:,2),z(:,:,2),tz(:,:,2),reflect(:,2))
    !$omp target data map(to: ph,p,th,t,q,gas) map(from: dry(:,:,2),broad(:,:,2),wkl(:,:,:,2),wx(:,:,:,2), &
    !$omp& avel(:,:,2),tavel(:,:,2),z(:,:,2),tz(:,:,2),reflect(:,2))
    call rrtm_prepare_gases(first,last,ncol,nlev,ph,p,th,t,q,gas,gas,gas,gas,gas,gas,gas,gas,gas, &
         & dry(:,:,2),broad(:,:,2),wkl(:,:,:,2),wx(:,:,:,2),avel(:,:,2),tavel(:,:,2),z(:,:,2),tz(:,:,2),reflect(:,2))
    !$acc wait(1)
    !$omp end target data
    !$acc end data

    call check(reshape(dry(:,:,1),[size(dry(:,:,1))]),reshape(dry(:,:,2),[size(dry(:,:,2))]))
    call check(reshape(broad(:,:,1),[size(broad(:,:,1))]),reshape(broad(:,:,2),[size(broad(:,:,2))]))
    call check(reshape(wkl(:,:,:,1),[size(wkl(:,:,:,1))]),reshape(wkl(:,:,:,2),[size(wkl(:,:,:,2))]))
    call check(reshape(wx(:,:,:,1),[size(wx(:,:,:,1))]),reshape(wx(:,:,:,2),[size(wx(:,:,:,2))]))
    call check(reshape(avel(:,:,1),[size(avel(:,:,1))]),reshape(avel(:,:,2),[size(avel(:,:,2))]))
    call check(reshape(tavel(:,:,1),[size(tavel(:,:,1))]),reshape(tavel(:,:,2),[size(tavel(:,:,2))]))
    call check(reshape(z(:,:,1),[size(z(:,:,1))]),reshape(z(:,:,2),[size(z(:,:,2))]))
    call check(reshape(tz(:,:,1),[size(tz(:,:,1))]),reshape(tz(:,:,2),[size(tz(:,:,2))]))
    if (any(reflect(:,1) /= reflect(:,2))) error stop 'RRTMG reflect differs'
    q = q*1.1_jprb
  end do
contains
  subroutine check(host, device)
    real(jprb), intent(in) :: host(:), device(:)
    if (.not. all(ieee_is_finite(host)) .or. .not. all(ieee_is_finite(device))) &
         & error stop 'Non-finite RRTMG result'
    if (any(abs(host-device) > 50.0_jprb*epsilon(1.0_jprb)*max(abs(host),abs(device),1.0e-30_jprb))) &
         & error stop 'RRTMG gas preparation differs'
  end subroutine check
end program rrtmg_coexistence
