! radiation_ifs_rrtm_host.F90 - Host-side IFS RRTM-G setup shared between
! the CPU and GPU implementations
!
! (C) Copyright 2015- ECMWF.
!
! This software is licensed under the terms of the Apache Licence Version 2.0
! which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
!
! In applying this licence, ECMWF does not waive the privileges and immunities
! granted to it by virtue of its status as an intergovernmental organisation
! nor does it submit to any jurisdiction.
!
! Author:  Robin Hogan
! Email:   r.j.hogan@ecmwf.int
!
! This module holds the parts of the IFS RRTM-G interface that are
! identical in the CPU implementation (radiation_ifs_rrtm.F90) and the
! GPU implementation (radiation_ifs_rrtm_gpu.F90). Since the build
! selects one of these two files wholesale (ecrad_select_gpu_sources),
! keeping the shared host code here avoids maintaining two diverging
! copies of the gas-optics setup. The kernel routines (gas_optics,
! planck_function_atmos, planck_function_surf, planck_function) remain
! specialised per implementation, as their work layouts differ.
!
! Modifications
!   2026-12-03  Extracted from radiation_ifs_rrtm.F90 and
!               radiation_ifs_rrtm_gpu.F90, whose copies were identical.

module radiation_ifs_rrtm_host

  implicit none

  public  :: setup_gas_optics, set_gas_units

contains

  !---------------------------------------------------------------------
  ! Setup the IFS implementation of RRTM-G gas absorption model
  subroutine setup_gas_optics(config, directory)

    use yoerrtm,   only : jpglw
    use yoesrtm,   only : jpgsw
    use yoerrtftr, only : ngb_lw => ngb
    use yoesrtm,   only : ngb_sw => ngbsw
    use yomhook,   only : lhook, dr_hook, jphook

    use radiation_config
    use radiation_spectral_definition, only &
         &  : SolarReferenceTemperature, TerrestrialReferenceTemperature

    type(config_type), intent(inout), target :: config
    character(len=*), intent(in)     :: directory

    integer :: irep ! For implied do

    integer, parameter :: RRTM_GPOINT_REORDERING_LW(140) = (/ &
          &   89, 90, 139, 77, 137, 69, 131, 97, 91, 70, 78, 71, 53, 72, 123, 54, 79, 98,  &
          &   92, 55, 80, 132, 124, 81, 73, 56, 99, 82, 57, 23, 125, 100, 24, 74, 93, 58, 25,  &
          &   83, 126, 75, 26, 11, 101, 133, 59, 27, 76, 140, 12, 84, 102, 94, 28, 127, 85,  &
          &   13, 39, 60, 86, 103, 87, 109, 14, 29, 115, 40, 95, 15, 61, 88, 41, 110, 104, 1,  &
          &   116, 42, 30, 134, 128, 138, 96, 62, 16, 43, 117, 63, 111, 44, 2, 64, 31, 65,  &
          &   105, 17, 45, 66, 118, 32, 3, 33, 67, 18, 129, 135, 46, 112, 34, 106, 68, 35, 4,  &
          &   119, 36, 47, 107, 19, 37, 38, 113, 48, 130, 5, 120, 49, 108, 20, 50, 51, 114,  &
          &   21, 121, 52, 136, 122, 6, 22, 7, 8, 9, 10 &
          & /)
    integer, parameter :: RRTM_GPOINT_REORDERING_SW(112) = (/ &
          &   35, 45, 19, 27, 36, 57, 20, 46, 58, 21, 28, 67, 55, 68, 37, 1, 69, 22, 29, 59,  &
          &   78, 101, 79, 77, 70, 76, 47, 75, 30, 81, 60, 102, 80, 82, 23, 2, 83, 84, 85,  &
          &   86, 103, 61, 31, 87, 56, 38, 71, 48, 88, 3, 62, 89, 24, 7, 49, 32, 104, 72, 90,  &
          &   63, 39, 4, 8, 50, 91, 64, 40, 33, 25, 51, 95, 96, 73, 65, 9, 41, 97, 92, 105,  &
          &   52, 5, 98, 10, 42, 99, 100, 66, 11, 74, 34, 53, 26, 6, 106, 12, 43, 13, 54, 93,  &
          &   44, 107, 94, 14, 108, 15, 16, 109, 17, 18, 110, 111, 112 &
          & /)

    logical :: do_sw, do_lw

    real(jphook) :: hook_handle

!#include "surdi.intfb.h"
#include "surrtab.intfb.h"
#include "surrtpk.intfb.h"
#include "surrtrf.intfb.h"
#include "rrtm_init_140gp.intfb.h"
#include "srtm_init.intfb.h"

    if (lhook) call dr_hook('radiation_ifs_rrtm:setup_gas_optics',0,hook_handle)

    do_sw = (config%do_sw .and. config%i_gas_model_sw == IGasModelIFSRRTMG)
    do_lw = (config%do_lw .and. config%i_gas_model_lw == IGasModelIFSRRTMG)

    ! The IFS implementation of RRTMG uses many global variables.  In
    ! the IFS these will have been set up already; otherwise set them
    ! up now.
    if (config%do_setup_ifsrrtm) then
      !call SURDI
      call SURRTAB
      call SURRTPK
      call SURRTRF
      if (do_lw) then
        call RRTM_INIT_140GP(directory)
      end if
      if (do_sw) then
        call SRTM_INIT(directory)
      end if
    end if

    if (do_sw) then

      ! Cloud and aerosol properties can only be defined per band
      config%do_cloud_aerosol_per_sw_g_point = .false.
      config%n_g_sw = jpgsw
      config%n_bands_sw = 14
      ! Wavenumber ranges of each band may be needed so that the user
      ! can compute UV and photosynthetically active radiation for a
      ! particular wavelength range
      call config%gas_optics_sw%spectral_def%allocate_bands_only(SolarReferenceTemperature, &
           &  [2600.0_jprb, 3250.0_jprb, 4000.0_jprb, 4650.0_jprb, 5150.0_jprb, 6150.0_jprb, 7700.0_jprb, &
           &   8050.0_jprb, 12850.0_jprb, 16000.0_jprb, 22650.0_jprb, 29000.0_jprb, 38000.0_jprb, 820.0_jprb], &
           &  [3250.0_jprb, 4000.0_jprb, 4650.0_jprb, 5150.0_jprb, 6150.0_jprb, 7700.0_jprb, 8050.0_jprb, &
           &   12850.0_jprb, 16000.0_jprb, 22650.0_jprb, 29000.0_jprb, 38000.0_jprb, 50000.0_jprb, 2600.0_jprb])
      allocate(config%i_band_from_g_sw          (config%n_g_sw))
      allocate(config%i_band_from_reordered_g_sw(config%n_g_sw))
      allocate(config%i_g_from_reordered_g_sw   (config%n_g_sw))
      ! Shortwave starts at 16: need to start at 1
      config%i_band_from_g_sw = ngb_sw - ngb_sw(1)+1

      if (config%i_solver_sw == ISolverSpartacus) then
        ! SPARTACUS requires g points ordered in approximately
        ! increasing order of optical depth
        config%i_g_from_reordered_g_sw = RRTM_GPOINT_REORDERING_SW
      else
        ! Implied-do for no reordering
        !      config%i_g_from_reordered_g_sw = RRTM_GPOINT_REORDERING_SW
        config%i_g_from_reordered_g_sw = (/ (irep, irep=1,config%n_g_sw) /)
      end if

      config%i_band_from_reordered_g_sw &
           = config%i_band_from_g_sw(config%i_g_from_reordered_g_sw)

      ! The i_spec_* variables are used solely for storing spectral
      ! data, and this can either be by band or by g-point
      if (config%do_save_spectral_flux .or. config%do_toa_spectral_flux) then
        if (config%do_save_gpoint_flux) then
          config%n_spec_sw = config%n_g_sw
          config%i_spec_from_reordered_g_sw => config%i_g_from_reordered_g_sw
        else
          config%n_spec_sw = config%n_bands_sw
          config%i_spec_from_reordered_g_sw => config%i_band_from_reordered_g_sw
        end if
      else
        config%n_spec_sw = 0
        nullify(config%i_spec_from_reordered_g_sw)
      end if

    end if

    if (do_lw) then
      ! Cloud and aerosol properties can only be defined per band
      config%do_cloud_aerosol_per_lw_g_point = .false.
      config%n_g_lw = jpglw
      config%n_bands_lw = 16
      call config%gas_optics_lw%spectral_def%allocate_bands_only(TerrestrialReferenceTemperature, &
           &  [10.0_jprb, 350.0_jprb, 500.0_jprb, 630.0_jprb, 700.0_jprb, 820.0_jprb, 980.0_jprb, 1080.0_jprb, &
           &   1180.0_jprb, 1390.0_jprb, 1480.0_jprb, 1800.0_jprb, 2080.0_jprb, 2250.0_jprb, 2380.0_jprb, 2600.0_jprb], &
           &  [350.0_jprb, 500.0_jprb, 630.0_jprb, 700.0_jprb, 820.0_jprb, 980.0_jprb, 1080.0_jprb, 1180.0_jprb, &
           &   1390.0_jprb, 1480.0_jprb, 1800.0_jprb, 2080.0_jprb, 2250.0_jprb, 2380.0_jprb, 2600.0_jprb, 3250.0_jprb])
      allocate(config%i_band_from_g_lw          (config%n_g_lw))
      allocate(config%i_band_from_reordered_g_lw(config%n_g_lw))
      allocate(config%i_g_from_reordered_g_lw   (config%n_g_lw))
      config%i_band_from_g_lw = ngb_lw

      if (config%i_solver_lw == ISolverSpartacus) then
        ! SPARTACUS requires g points ordered in approximately
        ! increasing order of optical depth
        config%i_g_from_reordered_g_lw = RRTM_GPOINT_REORDERING_LW
      else
        ! Implied-do for no reordering
        config%i_g_from_reordered_g_lw = (/ (irep, irep=1,config%n_g_lw) /)
      end if

      config%i_band_from_reordered_g_lw &
           = config%i_band_from_g_lw(config%i_g_from_reordered_g_lw)

      ! The i_spec_* variables are used solely for storing spectral
      ! data, and this can either be by band or by g-point
      if (config%do_save_spectral_flux .or. config%do_toa_spectral_flux) then
        if (config%do_save_gpoint_flux) then
          config%n_spec_lw = config%n_g_lw
          config%i_spec_from_reordered_g_lw => config%i_g_from_reordered_g_lw
        else
          config%n_spec_lw = config%n_bands_lw
          config%i_spec_from_reordered_g_lw => config%i_band_from_reordered_g_lw
        end if
      else
        config%n_spec_lw = 0
        nullify(config%i_spec_from_reordered_g_lw)
      end if

    end if

    if (lhook) call dr_hook('radiation_ifs_rrtm:setup_gas_optics',1,hook_handle)

  end subroutine setup_gas_optics


  !---------------------------------------------------------------------
  ! Scale gas mixing ratios according to required units
  subroutine set_gas_units(gas, lacc)

    use radiation_gas,           only : gas_type, IMassMixingRatio
    type(gas_type),    intent(inout) :: gas
    logical, optional, intent(in) :: lacc

    call gas%set_units(IMassMixingRatio, lacc=lacc)

  end subroutine set_gas_units

end module radiation_ifs_rrtm_host
