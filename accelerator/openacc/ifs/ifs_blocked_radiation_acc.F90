! Private adapter from an IFS field tile to the accelerator radiation entry.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
module ifs_blocked_radiation_acc
  use parkind1, only : jprb, jpim
  use radiation_setup, only : tradiation
  use radintg_zrgp_mod, only : radintg_zrgp_type
  use ifs_blocked_tiles, only : ifs_gather_blocked_tile, ifs_scatter_blocked_tile, ifs_gather_blocked_seeds
  use ifs_blocked_tiles_acc, only : ifs_gather_blocked_tile_acc, ifs_scatter_blocked_tile_acc, &
       & ifs_gather_blocked_seeds_acc
  implicit none
  private
  public :: ifs_run_blocked_tile_acc, ifs_run_blocked_staged_acc
contains
  ! Bounded host staging for a private proof of concept, not an installed
  ! IFS interface. Radiation setup and reusable coefficient ownership remain
  ! the caller's responsibility. The whole tile is copied initially; only
  ! output fields and active columns are published to the original blocks.
  subroutine ifs_run_blocked_staged_acc(config, radiation, nphysical, nlev, naerosol, &
       & i_first, i_last, ntile, solar_irradiance, blocked, seeds, do_resident)
    type(radintg_zrgp_type), intent(in) :: config
    type(tradiation), intent(in) :: radiation
    integer(jpim), intent(in) :: nphysical, nlev, naerosol, i_first, i_last, ntile
    real(jprb), intent(in) :: solar_irradiance
    real(jprb), intent(inout) :: blocked(:,:,:)
    integer(jpim), intent(in) :: seeds(:,:)
    logical, intent(in) :: do_resident
    real(jprb), allocatable :: fields(:,:)
    integer(jpim), allocatable :: tile_seeds(:)
    integer(jpim) :: jtile, nactive

    if (ntile < 1 .or. nphysical < 1 .or. i_first < 1 .or. i_last < i_first .or. i_last > nphysical) &
         & error stop 'Invalid private blocked staging range'
    if (size(blocked,1) < 1 .or. size(blocked,2) /= config%ifldstot .or. &
         & size(blocked,1)*size(blocked,3) < nphysical .or. &
         & size(seeds,1) /= size(blocked,1) .or. size(seeds,2) /= size(blocked,3)) &
         & error stop 'Invalid private blocked staging storage'
    if (config%ioutbeg < 1 .or. config%ioutend > config%ifldstot .or. config%ioutend < config%ioutbeg) &
         & error stop 'Invalid private blocked output range'
    allocate(fields(ntile,config%ifldstot), tile_seeds(ntile))
    ! Experimental per-call residency only. A persistent caller must own
    ! mapping lifetime and perform explicit input refresh on later calls.
    !$acc data copy(blocked) copyin(seeds) if(do_resident)
    do jtile=i_first,i_last,ntile
      nactive=min(ntile,i_last-jtile+1)
      fields=0._jprb
      tile_seeds=0
      call ifs_gather_blocked_tile(blocked,fields,jtile,i_first,i_last,1,config%ifldstot)
      call ifs_gather_blocked_seeds(seeds,tile_seeds,jtile,i_first,i_last)
      !$acc data copy(fields) copyin(tile_seeds)
      if (do_resident) then
        call ifs_gather_blocked_tile_acc(blocked,fields,jtile,i_first,i_last,1,config%ifldstot)
        call ifs_gather_blocked_seeds_acc(seeds,tile_seeds,jtile,i_first,i_last)
      end if
      call ifs_run_blocked_tile_acc(config,radiation,ntile,nlev,naerosol,1,nactive,solar_irradiance,fields,tile_seeds)
      !$acc wait(1)
      if (do_resident) then
        call ifs_scatter_blocked_tile_acc(fields,blocked,jtile,i_first,i_last,config%ioutbeg,config%ioutend)
      end if
      !$acc end data
      if (.not. do_resident) then
        call ifs_scatter_blocked_tile(fields,blocked,jtile,i_first,i_last,config%ioutbeg,config%ioutend)
      end if
    end do
    !$acc end data
    deallocate(fields,tile_seeds)
  end subroutine ifs_run_blocked_staged_acc

  ! The field layout and argument ordering follow the blocked IFS driver.
  ! All required fields, seeds and accelerator mappings are owned by the
  ! caller. The private configuration guard must run before this adapter.
  subroutine ifs_run_blocked_tile_acc(config, radiation, ncol, nlev, naerosol, &
       & i_first, i_last, solar_irradiance, fields, seed)
    type(radintg_zrgp_type), intent(in) :: config
    type(tradiation), intent(in) :: radiation
    integer(jpim), intent(in) :: ncol, nlev, naerosol, i_first, i_last
    real(jprb), intent(in) :: solar_irradiance
    real(jprb), intent(inout) :: fields(ncol,config%ifldstot)
    integer(jpim), intent(in) :: seed(ncol)
    integer(jpim) :: starts(45)
#include "radiation_scheme.intfb.h"

    ! RADINTG uses negative sentinels for absent fields. This adapter does
    ! not yet implement dummy storage for absent diagnostics, so reject
    ! them before forming any array element; the flat-path guard alone
    ! does not establish that the blocked field layout is valid.
    starts = [config%iamu0, config%its, config%iald, config%ialp, config%iemiss, &
         & config%iccnl, config%iccno, config%igelam, config%igemu, config%islm, config%ipr, config%iti, &
         & config%iaprs, config%ihti, config%iwv, config%iico2, config%iich4, config%iin2o, config%ino2, &
         & config%ic11, config%ic12, config%ic22, config%icl4, config%ioz, config%iclc, config%ilwa, &
         & config%iiwa, config%irwa, config%iswa, config%iaer, config%iaero, config%ifrso, config%ifrth, &
         & config%iswfc, config%ilwfc, config%ifrsod, config%ifrted, config%ifrsodc, config%ifrtedc, &
         & config%ifdir, config%icdir, config%isudu, config%iuvdf, config%iparf, config%iparcf]
    if (ncol < 1 .or. nlev < 1 .or. naerosol < 0 .or. i_first < 1 .or. i_last > ncol .or. i_last < i_first) &
         & error stop 'Invalid private blocked tile dimensions or active range'
    if (any(starts < 1) .or. any(starts > config%ifldstot) .or. &
         & min(config%itincf,config%iemit,config%ilwderivative,config%iswdiffuseband,config%iswdirectband) < 1 .or. &
         & max(config%itincf,config%iemit,config%ilwderivative,config%iswdiffuseband,config%iswdirectband) &
         & > config%ifldstot) error stop 'Unsupported private blocked field layout'
    if (maxval([config%ipr,config%iti,config%iwv,config%iico2,config%iich4,config%iin2o,config%ino2, &
         & config%ic11,config%ic12,config%ic22,config%icl4,config%ioz,config%iclc,config%ilwa, &
         & config%iiwa,config%irwa,config%iswa]) + nlev - 1 > config%ifldstot .or. &
         & maxval([config%iaprs,config%ihti,config%ifrso,config%ifrth,config%iswfc,config%ilwfc, &
         & config%ilwderivative]) + nlev > config%ifldstot .or. &
         & config%iaer + 6*nlev - 1 > config%ifldstot .or. &
         & config%iaero + nlev*naerosol - 1 > config%ifldstot .or. &
         & maxval([config%iald,config%ialp,config%iswdiffuseband,config%iswdirectband]) + &
         & radiation%yrerad%nsw - 1 > config%ifldstot .or. &
         & config%iemiss + radiation%yrerad%nlwemiss - 1 > config%ifldstot) &
         & error stop 'Private blocked field extends beyond storage'
#ifdef BITIDENTITY_TESTING
    if (min(config%ire_liq,config%ire_ice,config%ioverlap) < 1 .or. &
         & max(config%ire_liq,config%ire_ice) + nlev - 1 > config%ifldstot .or. &
         & config%ioverlap + max(0,nlev-1) - 1 > config%ifldstot) &
         & error stop 'Missing private blocked bit-identity inputs'
#endif

    call radiation_scheme(radiation, i_first, i_last, ncol, nlev, naerosol, solar_irradiance, &
         & fields(1,config%iamu0), fields(1,config%its), &
         & fields(1,config%iald), fields(1,config%ialp), fields(1,config%iemiss), &
         & fields(1,config%iccnl), fields(1,config%iccno), fields(1,config%igelam), &
         & fields(1,config%igemu), fields(1,config%islm), fields(1,config%ipr), fields(1,config%iti), &
         & fields(1,config%iaprs), fields(1,config%ihti), fields(1,config%iwv), fields(1,config%iico2), &
         & fields(1,config%iich4), fields(1,config%iin2o), fields(1,config%ino2), fields(1,config%ic11), &
         & fields(1,config%ic12), fields(1,config%ic22), fields(1,config%icl4), fields(1,config%ioz), &
         & fields(1,config%iclc), fields(1,config%ilwa), fields(1,config%iiwa), fields(1,config%irwa), &
         & fields(1,config%iswa), fields(1,config%iaer), fields(1,config%iaero), &
         & fields(1,config%ifrso), fields(1,config%ifrth), fields(1,config%iswfc), fields(1,config%ilwfc), &
         & fields(1,config%ifrsod), fields(1,config%ifrted), fields(1,config%ifrsodc), &
         & fields(1,config%ifrtedc), fields(1,config%ifdir), fields(1,config%icdir), &
         & fields(1,config%isudu), fields(1,config%iuvdf), fields(1,config%iparf), &
         & fields(1,config%iparcf), fields(1,config%itincf), fields(1,config%iemit), &
         & fields(1,config%ilwderivative), fields(1,config%iswdiffuseband), fields(1,config%iswdirectband) &
#ifdef BITIDENTITY_TESTING
         & ,pre_liq=fields(1,config%ire_liq), pre_ice=fields(1,config%ire_ice), &
         & pcloud_overlap=fields(1,config%ioverlap) &
#endif
         & ,iseed=seed)
  end subroutine ifs_run_blocked_tile_acc
end module ifs_blocked_radiation_acc
