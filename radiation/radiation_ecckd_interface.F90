! radiation_ecckd_interface.F90 - Interface to ecCKD gas optics model
!
! (C) Copyright 2020- ECMWF.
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
! License: see the COPYING file for details
!

#include "radiation_component_ranges.h"
module radiation_ecckd_interface
#ifdef HAVE_NVTX
  use nvtx, only : nvtxStartRange,nvtxEndRange
#endif

  implicit none

  public  :: setup_gas_optics, set_gas_units, gas_optics !, planck_function

contains

  !---------------------------------------------------------------------
  ! Setup the ecCKD generalized gas optics model
  subroutine setup_gas_optics(config)

    use parkind1, only : jprb
    use radiation_config
    use yomhook,  only : lhook, dr_hook, jphook

    type(config_type), intent(inout), target :: config

    integer :: jj
    
    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_ecckd_interface:setup_gas_optics',0,hook_handle)

    if (config%do_sw .and. config%i_gas_model_sw == IGasModelECCKD) then

      ! Read shortwave ecCKD gas optics NetCDF file
      call config%gas_optics_sw%read(trim(config%gas_optics_sw_file_name), &
           &                         config%iverbosesetup)

      ! Copy over relevant properties
      config%n_g_sw     = config%gas_optics_sw%ng

      if (config%do_cloud_aerosol_per_sw_g_point) then
        ! Bands and g points are the same
        config%n_bands_sw = config%n_g_sw
      else
        ! Bands are groups of g points and span a continuous region of
        ! wavenumber space
        config%n_bands_sw = config%gas_optics_sw%spectral_def%nband
      end if

      allocate(config%i_band_from_g_sw          (config%n_g_sw))
      allocate(config%i_band_from_reordered_g_sw(config%n_g_sw))
      allocate(config%i_g_from_reordered_g_sw   (config%n_g_sw))
        
      if (config%do_cloud_aerosol_per_sw_g_point) then
        config%i_band_from_g_sw           = [ (jj, jj = 1,config%n_g_sw) ]
        config%i_band_from_reordered_g_sw = [ (jj, jj = 1,config%n_g_sw) ]
      else
        config%i_band_from_g_sw &
             &  = config%gas_optics_sw%spectral_def%i_band_number
        config%i_band_from_reordered_g_sw &
             &  = config%gas_optics_sw%spectral_def%i_band_number
      end if
      config%i_g_from_reordered_g_sw      = [ (jj, jj = 1,config%n_g_sw) ]

      if (config%iverbosesetup >= 2) then
        call config%gas_optics_sw%print()
      end if

      ! Override solar spectral irradiance, if filename provided
      if (config%use_spectral_solar_cycle) then
        call config%gas_optics_sw%read_spectral_solar_cycle(config%ssi_file_name, &
             &           config%iverbosesetup, config%use_updated_solar_spectrum)
      end if

    end if

    if (config%do_lw .and. config%i_gas_model_lw == IGasModelECCKD) then

      ! Read longwave ecCKD gas optics NetCDF file
      call config%gas_optics_lw%read(trim(config%gas_optics_lw_file_name), &
           &                         config%iverbosesetup)

      ! Copy over relevant properties
      config%n_g_lw     = config%gas_optics_lw%ng

      if (config%do_cloud_aerosol_per_lw_g_point) then
        ! Bands and g points are the same
        config%n_bands_lw = config%n_g_lw
      else
        ! Bands are groups of g points and span a continuous region of
        ! wavenumber space
        config%n_bands_lw = config%gas_optics_lw%spectral_def%nband
      end if

      allocate(config%i_band_from_g_lw          (config%n_g_lw))
      allocate(config%i_band_from_reordered_g_lw(config%n_g_lw))
      allocate(config%i_g_from_reordered_g_lw   (config%n_g_lw))

      if (config%do_cloud_aerosol_per_lw_g_point) then
        config%i_band_from_g_lw           = [ (jj, jj = 1,config%n_g_lw) ]
        config%i_band_from_reordered_g_lw = [ (jj, jj = 1,config%n_g_lw) ]
      else
        config%i_band_from_g_lw &
             &  = config%gas_optics_lw%spectral_def%i_band_number
        config%i_band_from_reordered_g_lw &
             &  = config%gas_optics_lw%spectral_def%i_band_number
      end if
      config%i_g_from_reordered_g_lw      = [ (jj, jj = 1,config%n_g_lw) ]

      if (config%iverbosesetup >= 2) then
        call config%gas_optics_lw%print()
      end if

    end if

    ! The i_spec_* variables are used solely for storing spectral
    ! data, and this can either be by band or by g-point
    if (config%do_save_spectral_flux) then
      if (config%do_save_gpoint_flux) then
        config%n_spec_sw = config%n_g_sw
        config%n_spec_lw = config%n_g_lw
        config%i_spec_from_reordered_g_sw => config%i_g_from_reordered_g_sw
        config%i_spec_from_reordered_g_lw => config%i_g_from_reordered_g_lw
      else
        config%n_spec_sw = config%n_bands_sw
        config%n_spec_lw = config%n_bands_lw
        config%i_spec_from_reordered_g_sw => config%i_band_from_reordered_g_sw
        config%i_spec_from_reordered_g_lw => config%i_band_from_reordered_g_lw
      end if
    else
      config%n_spec_sw = 0
      config%n_spec_lw = 0
      nullify(config%i_spec_from_reordered_g_sw)
      nullify(config%i_spec_from_reordered_g_lw)
    end if

    if (lhook) call dr_hook('radiation_ecckd_interface:setup_gas_optics',1,hook_handle)
    
  end subroutine setup_gas_optics


  !---------------------------------------------------------------------
  ! Scale gas mixing ratios according to required units
  subroutine set_gas_units(gas, lacc)

    use radiation_gas, only : gas_type, IVolumeMixingRatio
    use yomhook,       only : lhook, dr_hook, jphook
    
    type(gas_type),    intent(inout) :: gas
    logical, intent(in), optional :: lacc

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_ecckd_interface:set_gas_units',0,hook_handle)

    call gas%set_units(IVolumeMixingRatio, lacc=lacc)

    if (lhook) call dr_hook('radiation_ecckd_interface:set_gas_units',1,hook_handle)

  end subroutine set_gas_units


  !---------------------------------------------------------------------
  ! Compute gas optical depths, shortwave scattering, Planck function
  ! and incoming shortwave radiation at top-of-atmosphere
  subroutine gas_optics(ncol,nlev,istartcol,iendcol, &
       &  config, single_level, thermodynamics, gas, & 
       &  od_lw, od_sw, ssa_sw, lw_albedo, planck_hl, lw_emission, &
       &  incoming_sw, do_resident_optics, do_resident_planck, do_omp_absorption)

    use parkind1, only : jprb
    use yomhook,  only : lhook, dr_hook, jphook

    use radiation_config,         only : config_type, IGasModelECCKD
    use radiation_thermodynamics, only : thermodynamics_type
    use radiation_single_level,   only : single_level_type
    use radiation_gas_constants,  only : NMaxGases
    use radiation_gas

    integer,                  intent(in) :: ncol               ! number of columns
    integer,                  intent(in) :: nlev               ! number of levels
    integer,                  intent(in) :: istartcol, iendcol ! range of cols to process
    type(config_type),        intent(in) :: config
    type(single_level_type),  intent(in) :: single_level
    type(thermodynamics_type),intent(in) :: thermodynamics
    type(gas_type),           intent(in) :: gas

    ! Longwave albedo of the surface
    real(jprb), dimension(config%n_g_lw,istartcol:iendcol), &
         &  intent(in), optional :: lw_albedo

    ! Gaseous layer optical depth in longwave and shortwave, and
    ! shortwave single scattering albedo (i.e. fraction of extinction
    ! due to Rayleigh scattering) at each g-point
    real(jprb), dimension(config%n_g_lw,nlev,istartcol:iendcol), intent(out) :: &
         &   od_lw
    real(jprb), dimension(config%n_g_sw,nlev,istartcol:iendcol), intent(out) :: &
         &   od_sw, ssa_sw

    ! The Planck function (emitted flux from a black body) at half
    ! levels at each longwave g-point
    real(jprb), dimension(config%n_g_lw,nlev+1,istartcol:iendcol), &
         &   intent(out), optional :: planck_hl
    ! Planck function for the surface (W m-2)
    real(jprb), dimension(config%n_g_lw,istartcol:iendcol), &
         &   intent(out), optional :: lw_emission

    ! The incoming shortwave flux into a plane perpendicular to the
    ! incoming radiation at top-of-atmosphere in each of the shortwave
    ! g-points
    real(jprb), dimension(config%n_g_sw,istartcol:iendcol), &
         &   intent(out), optional :: incoming_sw
    ! OpenACC opt-in: optical depth, SW albedo and incoming SW outputs are
    ! already mapped and remain current only on device. Thermodynamic inputs
    ! must also be mapped for device temperature preparation. Planck outputs
    ! retain their host convention unless independently opted in below.
    logical, optional, intent(in) :: do_resident_optics
    ! Independent OpenACC opt-in for mapped Planck outputs and inputs
    ! (thermodynamics, skin temperature and lw_albedo). Host copies stay stale.
    logical, optional, intent(in) :: do_resident_planck
    ! Experimental OpenMP absorption only. Inputs and coefficient tables must
    ! be current on the host. Existing device mappings are refreshed here.
    ! Results retain the host-staged convention, including SW combination.
    logical, optional, intent(in) :: do_omp_absorption

    ! Temperature at full levels (K)
    real(jprb) :: temperature_fl(istartcol:iendcol,nlev)
#ifdef _OPENACC
    ! Bound scratch independently of block size while batching device launches.
    integer, parameter :: planck_batch_size = 32
    real(jprb), allocatable :: planck_temperature(:), planck_batch(:,:), planck_emissivity(:,:)
    integer :: first_batch, batch_columns, batch_col, point_offset, batch_points, n_planck_batch
    logical :: use_resident_optics, use_resident_planck
#endif
#ifdef OMPGPU
    ! Bounded host-staged batches for the initial OpenMP Planck port.
    real(jprb), allocatable :: omp_planck_temperature(:), omp_planck_batch(:,:)
    integer :: omp_first, omp_columns, omp_col, omp_offset, omp_points
    logical :: use_omp_absorption
#endif

    real(jprb) :: concentration_scaling(NMaxGases)
#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
    real(jprb) :: unused_rayleigh(1,1,1)
#endif
    
    logical :: is_volume_mixing_ratio
    
    integer :: jcol, jlev, jg

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_ecckd_interface:gas_optics',0,hook_handle)
#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC) && !defined(_OPENACC)
    if (present(do_resident_optics)) then
      if (do_resident_optics) then
        call gas%get_scaling(IVolumeMixingRatio,concentration_scaling)
        associate(pressure=>thermodynamics%pressure_hl, temperature=>thermodynamics%temperature_hl)
          !$omp target data map(alloc:temperature_fl,unused_rayleigh)
          !$omp target teams distribute parallel do collapse(2) map(present, alloc:pressure,temperature,temperature_fl)
          do jlev=1,nlev
            do jcol=istartcol,iendcol
              temperature_fl(jcol,jlev) = &
                   & (temperature(jcol,jlev)*pressure(jcol,jlev)+temperature(jcol,jlev+1)*pressure(jcol,jlev+1)) &
                   & /(pressure(jcol,jlev)+pressure(jcol,jlev+1))
            end do
          end do
          !$omp end target teams distribute parallel do
          if (config%do_sw .and. config%i_gas_model_sw == IGasModelECCKD) then
            call config%gas_optics_sw%calc_optical_depth_resident_omp(ncol,nlev,istartcol,iendcol,NMaxGases, &
                 & pressure,temperature_fl,gas%mixing_ratio,concentration_scaling,od_sw,.true.,ssa_sw)
            if (present(incoming_sw)) call config%gas_optics_sw%calc_solar_resident_omp(iendcol-istartcol+1, &
                 & single_level%solar_irradiance,single_level%spectral_solar_cycle_multiplier,incoming_sw)
          end if
          if (config%do_lw .and. config%i_gas_model_lw == IGasModelECCKD) then
            call config%gas_optics_lw%calc_optical_depth_resident_omp(ncol,nlev,istartcol,iendcol,NMaxGases, &
                 & pressure,temperature_fl,gas%mixing_ratio,concentration_scaling,od_lw,.false.,unused_rayleigh)
            if (present(planck_hl) .and. present(lw_emission) .and. present(lw_albedo)) then
              call config%gas_optics_lw%calc_planck_resident_omp(ncol,nlev,istartcol,iendcol, &
                   & temperature,single_level%skin_temperature,lw_albedo,planck_hl,lw_emission)
            end if
          end if
          !$omp end target data
        end associate
        if (lhook) call dr_hook('radiation_ecckd_interface:gas_optics',1,hook_handle)
        return
      end if
    end if
#endif
#ifdef _OPENACC
    use_resident_optics=.false.
    if (present(do_resident_optics)) use_resident_optics=do_resident_optics
    use_resident_planck=.false.
    if (present(do_resident_planck)) use_resident_planck=do_resident_planck
#endif
#if defined(OMPGPU) && !defined(_OPENACC)
    use_omp_absorption=.false.
    if (present(do_omp_absorption)) use_omp_absorption=do_omp_absorption
#endif
    ECRAD_PROFILE_START("ecckd/temperature_scaling")

    !temperature_fl(istartcol:iendcol,:) &
    !     &  = 0.5_jprb * (thermodynamics%temperature_hl(istartcol:iendcol,1:nlev) &
    !     &               +thermodynamics%temperature_hl(istartcol:iendcol,2:nlev+1))
 
    ! Keep the temperature interpolation independent of the column-block
    ! width: Intel vectorization otherwise changes single-precision rounding.
#ifdef _OPENACC
    if (.not. use_resident_optics) then
#endif
    do jlev = 1,nlev
!DIR$ NOVECTOR
      do jcol = istartcol,iendcol
        temperature_fl(jcol,jlev) &
             &  = (thermodynamics%temperature_hl(jcol,jlev) * thermodynamics%pressure_hl(jcol,jlev) &
             &   + thermodynamics%temperature_hl(jcol,jlev+1) * thermodynamics%pressure_hl(jcol,jlev+1)) &
             &    / (thermodynamics%pressure_hl(jcol,jlev) + thermodynamics%pressure_hl(jcol,jlev+1))
      end do
    end do
#ifdef _OPENACC
    end if
#endif

    ! Check that the gas concentrations are stored in volume mixing
    ! ratio with no scaling; if not, return a vector of scalings
    call gas%assert_units(IVolumeMixingRatio, scale_factor=1.0_jprb, &
         &                istatus=is_volume_mixing_ratio)
    if (.not. is_volume_mixing_ratio) then
      call gas%get_scaling(IVolumeMixingRatio, concentration_scaling)
    else
      concentration_scaling = 1.0_jprb
    end if

    ! Default direct callers retain host temperature preparation. Resident
    ! callers prepare it in the same device queue as absorption.
    ECRAD_PROFILE_END
    ECRAD_PROFILE_START("ecckd/preparation_upload")
    !$ACC DATA CREATE(temperature_fl) COPYIN(concentration_scaling)
#ifdef _OPENACC
    if (.not. use_resident_optics) then
      !$ACC UPDATE DEVICE(temperature_fl) ASYNC(1)
    end if
#endif
    ECRAD_PROFILE_END
#ifdef _OPENACC
    if (use_resident_optics) then
      ECRAD_PROFILE_START("ecckd/device_temperature")
      !$acc parallel loop gang vector collapse(2) default(present) async(1)
      do jlev=1,nlev
        do jcol=istartcol,iendcol
          temperature_fl(jcol,jlev) = &
               & (thermodynamics%temperature_hl(jcol,jlev)*thermodynamics%pressure_hl(jcol,jlev) &
               & +thermodynamics%temperature_hl(jcol,jlev+1)*thermodynamics%pressure_hl(jcol,jlev+1)) &
               & /(thermodynamics%pressure_hl(jcol,jlev)+thermodynamics%pressure_hl(jcol,jlev+1))
        end do
      end do
      !$acc end parallel loop
      ECRAD_PROFILE_END
    end if
#endif

#if defined(OMPGPU) && !defined(_OPENACC)
    if (use_omp_absorption) then
      ! TARGET UPDATE is a no-op for unmapped objects. For existing mappings,
      ! force the host-staged inputs and immutable setup tables to agree with
      ! the host rather than silently reusing possibly stale device copies.
      !$omp target update to(thermodynamics%pressure_hl,gas%mixing_ratio,temperature_fl)
      if (config%do_sw .and. config%i_gas_model_sw == IGasModelECCKD) &
           & call refresh_omp_tables(config%gas_optics_sw)
      if (config%do_lw .and. config%i_gas_model_lw == IGasModelECCKD) &
           & call refresh_omp_tables(config%gas_optics_lw)
    end if
#endif
    
    if (config%do_sw .and. config%i_gas_model_sw == IGasModelECCKD) then
      ECRAD_PROFILE_START("ecckd/sw_absorption")

      if (is_volume_mixing_ratio) then
#if defined(_OPENACC)
        call config%gas_optics_sw%calc_optical_depth_acc(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_sw, rayleigh_od_fl=ssa_sw)
#elif defined(OMPGPU)
        if (use_omp_absorption) then
          call config%gas_optics_sw%calc_optical_depth_omp(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, &
               & od_sw, rayleigh_od_fl=ssa_sw)
        else
          call config%gas_optics_sw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, &
               & od_sw, rayleigh_od_fl=ssa_sw)
        end if
#else
        call config%gas_optics_sw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_sw, rayleigh_od_fl=ssa_sw)
#endif
      else
#if defined(_OPENACC)
        call config%gas_optics_sw%calc_optical_depth_acc(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_sw, rayleigh_od_fl=ssa_sw, concentration_scaling=concentration_scaling)
#elif defined(OMPGPU)
        if (use_omp_absorption) then
          call config%gas_optics_sw%calc_optical_depth_omp(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, &
               & od_sw, rayleigh_od_fl=ssa_sw, concentration_scaling=concentration_scaling)
        else
          call config%gas_optics_sw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, &
               & od_sw, rayleigh_od_fl=ssa_sw, concentration_scaling=concentration_scaling)
        end if
#else
        call config%gas_optics_sw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_sw, rayleigh_od_fl=ssa_sw, concentration_scaling=concentration_scaling)
#endif
      end if
#if defined(OMPGPU) && !defined(_OPENACC)
      ! Existing mappings suppress the callee's implicit copy-back. Download
      ! absorption and Rayleigh before the host combines them; when unmapped,
      ! the callee's map(from:) has already returned them to the host.
      if (use_omp_absorption) then
        !$omp target update from(od_sw,ssa_sw)
      end if
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("ecckd/sw_combine")
      ! At this point od_sw = absorption optical depth and ssa_sw =
      ! rayleigh optical depth: convert to total optical depth and
      ! single-scattering albedo
#if defined(_OPENACC)
      !$ACC PARALLEL LOOP COLLAPSE(3) PRESENT(od_sw,ssa_sw) ASYNC(1)
#endif
      do jcol = istartcol,iendcol
        do jlev = 1, nlev
          do jg = 1, config%n_g_sw
            od_sw(jg,jlev,jcol)  = od_sw(jg,jlev,jcol) + ssa_sw(jg,jlev,jcol)
            ssa_sw(jg,jlev,jcol) = ssa_sw(jg,jlev,jcol) / od_sw(jg,jlev,jcol)
          end do
        end do
      end do
#if defined(_OPENACC)
      !$ACC END PARALLEL LOOP
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("ecckd/sw_download")
#if defined(_OPENACC)
      if (.not. use_resident_optics) then
        !$ACC UPDATE HOST(od_sw, ssa_sw) ASYNC(1)
        !$ACC WAIT(1)
      end if
#endif
      ECRAD_PROFILE_END

      if (present(incoming_sw)) then
        ECRAD_PROFILE_START("ecckd/solar_source")
#ifdef _OPENACC
        !$acc data create(incoming_sw)
        call config%gas_optics_sw%calc_incoming_sw_acc(single_level%solar_irradiance, &
             & incoming_sw,single_level%spectral_solar_cycle_multiplier)
        if (.not. use_resident_optics) then
          !$acc update host(incoming_sw) async(1)
          !$acc wait(1)
        end if
        !$acc end data
#else
        if (single_level%spectral_solar_cycle_multiplier == 0.0_jprb) then
          call config%gas_optics_sw%calc_incoming_sw(single_level%solar_irradiance, &
               &        incoming_sw)
        else
          call config%gas_optics_sw%calc_incoming_sw(single_level%solar_irradiance, &
               &        incoming_sw, single_level%spectral_solar_cycle_multiplier)
        end if
#endif
        ECRAD_PROFILE_END
      end if

    end if

    if (config%do_lw .and. config%i_gas_model_lw == IGasModelECCKD) then
      ECRAD_PROFILE_START("ecckd/lw_absorption")

      if (is_volume_mixing_ratio) then
#if defined(_OPENACC)
        call config%gas_optics_lw%calc_optical_depth_acc(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, od_lw)
#elif defined(OMPGPU)
        if (use_omp_absorption) then
          call config%gas_optics_lw%calc_optical_depth_omp(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, od_lw)
        else
          call config%gas_optics_lw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, od_lw)
        end if
#else
        call config%gas_optics_lw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_lw)
#endif
      else
#if defined(_OPENACC)
        call config%gas_optics_lw%calc_optical_depth_acc(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_lw, concentration_scaling=concentration_scaling)
#elif defined(OMPGPU)
        if (use_omp_absorption) then
          call config%gas_optics_lw%calc_optical_depth_omp(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, &
               & od_lw, concentration_scaling=concentration_scaling)
        else
          call config%gas_optics_lw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
               & NMaxGases, thermodynamics%pressure_hl, temperature_fl, gas%mixing_ratio, &
               & od_lw, concentration_scaling=concentration_scaling)
        end if
#else
        call config%gas_optics_lw%calc_optical_depth(ncol,nlev,istartcol,iendcol, &
             &  NMaxGases, thermodynamics%pressure_hl, &
             &  temperature_fl, gas%mixing_ratio, &
             &  od_lw, concentration_scaling=concentration_scaling)
#endif
      end if
#if defined(OMPGPU) && !defined(_OPENACC)
      if (use_omp_absorption) then
        !$omp target update from(od_lw)
      end if
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("ecckd/lw_download")
#if defined(_OPENACC)
      if (.not. use_resident_optics) then
        !$ACC UPDATE HOST(od_lw) ASYNC(1)
        !$ACC WAIT(1)
      end if
#endif
      ECRAD_PROFILE_END

      ! Calculate the Planck function for each g point
      ECRAD_PROFILE_START("ecckd/planck_total")
#ifdef _OPENACC
      n_planck_batch=planck_batch_size
      if (use_resident_planck) n_planck_batch=1024
      allocate(planck_temperature((nlev+2)*min(n_planck_batch,iendcol-istartcol+1)), &
           & planck_batch(config%n_g_lw,(nlev+2)*min(n_planck_batch,iendcol-istartcol+1)), &
           & planck_emissivity(config%n_g_lw,min(n_planck_batch,iendcol-istartcol+1)))
      if (.not. use_resident_planck) then
        planck_temperature = 0.0_jprb
        planck_emissivity = 0.0_jprb
      end if
      do first_batch = istartcol,iendcol,n_planck_batch
        ECRAD_PROFILE_START("ecckd/planck_pack_in")
        batch_columns = min(n_planck_batch,iendcol-first_batch+1)
        batch_points = (nlev+2)*batch_columns
        if (.not. use_resident_planck) then
          do batch_col = 1,batch_columns
            jcol = first_batch+batch_col-1
            point_offset = (batch_col-1)*(nlev+2)
            planck_temperature(point_offset+1:point_offset+nlev+1) = thermodynamics%temperature_hl(jcol,:)
            planck_temperature(point_offset+nlev+2) = single_level%skin_temperature(jcol)
            planck_emissivity(:,batch_col) = 1.0_jprb - lw_albedo(:,jcol)
          end do
        end if
        ECRAD_PROFILE_END
        ECRAD_PROFILE_START("ecckd/planck_upload")
        !$acc data create(planck_temperature,planck_emissivity,planck_batch)
        if (.not. use_resident_planck) then
          !$acc update device(planck_temperature,planck_emissivity) async(1)
        end if
        ECRAD_PROFILE_END
        if (use_resident_planck) then
          ECRAD_PROFILE_START("ecckd/planck_device_pack_in")
          !$acc parallel loop collapse(2) default(present) async(1)
          do batch_col=1,batch_columns
            do jlev=1,nlev+2
              if (jlev <= nlev+1) then
                planck_temperature((batch_col-1)*(nlev+2)+jlev) = &
                     & thermodynamics%temperature_hl(first_batch+batch_col-1,jlev)
              else
                planck_temperature(batch_col*(nlev+2)) = single_level%skin_temperature(first_batch+batch_col-1)
              end if
            end do
          end do
          !$acc end parallel loop
          !$acc parallel loop collapse(2) default(present) async(1)
          do batch_col=1,batch_columns
            do jg=1,config%n_g_lw
              planck_emissivity(jg,batch_col)=1.0_jprb-lw_albedo(jg,first_batch+batch_col-1)
            end do
          end do
          !$acc end parallel loop
          ECRAD_PROFILE_END
        end if
        ECRAD_PROFILE_START("ecckd/planck_interpolation_emissivity")
        call config%gas_optics_lw%calc_planck_function_acc(batch_points, &
             & planck_temperature(1:batch_points),planck_batch(:,1:batch_points))
        !$acc parallel loop collapse(2) present(planck_batch,planck_emissivity) async(1)
        do batch_col = 1,batch_columns
          do jg = 1,config%n_g_lw
            planck_batch(jg,batch_col*(nlev+2)) = &
                 & planck_batch(jg,batch_col*(nlev+2))*planck_emissivity(jg,batch_col)
          end do
        end do
        !$acc end parallel loop
        ECRAD_PROFILE_END
        ECRAD_PROFILE_START("ecckd/planck_download")
        if (.not. use_resident_planck) then
          !$acc update host(planck_batch(:,1:batch_points)) async(1)
          !$acc wait(1)
        end if
        ECRAD_PROFILE_END
        ECRAD_PROFILE_START("ecckd/planck_pack_out")
        if (use_resident_planck) then
          !$acc parallel loop collapse(3) default(present) async(1)
          do batch_col=1,batch_columns
            do jlev=1,nlev+2
              do jg=1,config%n_g_lw
                if (jlev <= nlev+1) then
                  planck_hl(jg,jlev,first_batch+batch_col-1) = &
                       & planck_batch(jg,(batch_col-1)*(nlev+2)+jlev)
                else
                  lw_emission(jg,first_batch+batch_col-1)=planck_batch(jg,batch_col*(nlev+2))
                end if
              end do
            end do
          end do
          !$acc end parallel loop
          ! Scratch must stay alive until its final scatter has completed.
          !$acc wait(1)
        else
          do batch_col = 1,batch_columns
            jcol = first_batch+batch_col-1
            point_offset = (batch_col-1)*(nlev+2)
            planck_hl(:,:,jcol) = planck_batch(:,point_offset+1:point_offset+nlev+1)
            lw_emission(:,jcol) = planck_batch(:,point_offset+nlev+2)
          end do
        end if
        ECRAD_PROFILE_END
        !$acc end data
      end do
      deallocate(planck_temperature,planck_batch,planck_emissivity)
#elif defined(OMPGPU)
      allocate(omp_planck_temperature((nlev+2)*min(1024,iendcol-istartcol+1)), &
           & omp_planck_batch(config%n_g_lw,(nlev+2)*min(1024,iendcol-istartcol+1)))
      do omp_first=istartcol,iendcol,1024
        omp_columns = min(1024,iendcol-omp_first+1)
        omp_points = (nlev+2)*omp_columns
        do omp_col=1,omp_columns
          jcol = omp_first+omp_col-1
          omp_offset = (omp_col-1)*(nlev+2)
          omp_planck_temperature(omp_offset+1:omp_offset+nlev+1) = thermodynamics%temperature_hl(jcol,:)
          omp_planck_temperature(omp_offset+nlev+2) = single_level%skin_temperature(jcol)
        enddo
        call config%gas_optics_lw%calc_planck_function_omp(omp_points, &
             & omp_planck_temperature(1:omp_points),omp_planck_batch(:,1:omp_points))
        do omp_col=1,omp_columns
          jcol = omp_first+omp_col-1
          omp_offset = (omp_col-1)*(nlev+2)
          planck_hl(:,:,jcol) = omp_planck_batch(:,omp_offset+1:omp_offset+nlev+1)
          lw_emission(:,jcol) = omp_planck_batch(:,omp_offset+nlev+2)*(1.0_jprb-lw_albedo(:,jcol))
        enddo
      enddo
      deallocate(omp_planck_temperature,omp_planck_batch)
#else
      do jcol = istartcol,iendcol
        call config%gas_optics_lw%calc_planck_function(nlev+1, &
             &  thermodynamics%temperature_hl(jcol,:), planck_hl(:,:,jcol))
      end do
      call config%gas_optics_lw%calc_planck_function(iendcol+1-istartcol, &
           &  single_level%skin_temperature(istartcol:iendcol), &
           &  lw_emission(:,:))
!NEC$ forced_collapse
      lw_emission = lw_emission * (1.0_jprb - lw_albedo)
#endif
      ECRAD_PROFILE_END

    end if

    !$ACC END DATA

    if (lhook) call dr_hook('radiation_ecckd_interface:gas_optics',1,hook_handle)

#if defined(OMPGPU) && !defined(_OPENACC)
  contains
    subroutine refresh_omp_tables(model)
      use radiation_ecckd, only : ckd_model_type
      type(ckd_model_type), intent(in) :: model
      integer :: jgas
      associate(table => model%temperature1)
        !$omp target update to(table)
      end associate
      if (allocated(model%rayleigh_molar_scat)) then
        associate(table => model%rayleigh_molar_scat)
          !$omp target update to(table)
        end associate
      end if
      do jgas=1,model%ngas
        if (allocated(model%single_gas(jgas)%molar_abs)) then
          associate(table => model%single_gas(jgas)%molar_abs)
            !$omp target update to(table)
          end associate
        end if
        if (allocated(model%single_gas(jgas)%molar_abs_conc)) then
          associate(table => model%single_gas(jgas)%molar_abs_conc)
            !$omp target update to(table)
          end associate
        end if
      end do
    end subroutine refresh_omp_tables
#endif
  end subroutine gas_optics

  ! !---------------------------------------------------------------------
  ! ! Externally facing function for computing the Planck function
  ! ! without reference to any gas profile; typically this would be used
  ! ! for computing the emission by a surface.
  ! subroutine planck_function(config, temperature, planck_surf)

  !   use parkind1,                 only : jprb
  !   use radiation_config,         only : config_type

  !   type(config_type), intent(in) :: config
  !   real(jprb),        intent(in) :: temperature

  !   ! Planck function of the surface (W m-2)
  !   real(jprb), dimension(config%n_g_lw), intent(out) :: planck_surf

  ! end subroutine planck_function

end module radiation_ecckd_interface
