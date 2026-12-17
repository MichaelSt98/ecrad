! Isolated, host-orchestrated ecCKD SW component; not a radiation dispatcher.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
module radiation_ecckd_sw_host_acc
  use parkind1, only : jprb
  use radiation_config, only : config_type, IGasModelECCKD
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_single_level, only : single_level_type
  use radiation_gas, only : gas_type, IVolumeMixingRatio
  use radiation_gas_constants, only : NMaxGases
  use radiation_io, only : radiation_abort
  use radiation_ecckd_sw_acc, only : gas_optics_sw_acc
  use openacc, only : acc_device_nvidia, acc_get_device_type, acc_get_num_devices
  implicit none
  private
  public :: gas_optics_sw_host_acc
contains
  ! Private experiment only: SW must be enabled, LW disabled, and BOTH gas
  ! selectors must be ecCKD. This deliberately cannot accept LW outputs.
  !
  ! The caller owns an immutable, previously mapped and attached exact
  ! config%gas_optics_sw object, exclusively used on queue 1 until completion.
  ! All host inputs must be current. Every input and output passed here must
  ! be unmapped before entry and remain untouched by other users until return;
  ! this precondition is not inferred from OpenACC's presence table. Arrays
  ! must be contiguous and non-overlapping. The caller must not concurrently
  ! invoke this routine on the same inputs, outputs or model. This routine
  ! maps its per-call arrays, waits on queue 1, and returns host-current
  ! outputs; it neither maps nor deletes coefficients. No host fallback.
  subroutine gas_optics_sw_host_acc(ncol,nlev,istartcol,iendcol,config,single_level, &
       & thermodynamics,gas,od_sw,ssa_sw,incoming_sw)
    integer, intent(in) :: ncol,nlev,istartcol,iendcol
    type(config_type), intent(in) :: config
    type(single_level_type), intent(in) :: single_level
    type(thermodynamics_type), intent(in) :: thermodynamics
    type(gas_type), intent(in) :: gas
    real(jprb), intent(out) :: od_sw(config%n_g_sw,nlev,istartcol:iendcol)
    real(jprb), intent(out) :: ssa_sw(config%n_g_sw,nlev,istartcol:iendcol)
    real(jprb), optional, intent(out) :: incoming_sw(config%n_g_sw,istartcol:iendcol)
    real(jprb) :: temperature_fl(istartcol:iendcol,nlev), concentration_scaling(NMaxGases)
    logical :: is_volume_mixing_ratio
    integer :: jcol,jlev

    if (.not. config%do_sw .or. config%do_lw .or. &
         & config%i_gas_model_sw /= IGasModelECCKD .or. config%i_gas_model_lw /= IGasModelECCKD) then
      call radiation_abort('Private ecCKD SW component requires SW-only and both ecCKD selectors')
    end if
    if (ncol < 1 .or. nlev < 1 .or. istartcol < 1 .or. &
         & iendcol > ncol .or. iendcol < istartcol) then
      call radiation_abort('Private ecCKD SW component received invalid column or level bounds')
    end if
    if (config%n_g_sw < 1 .or. config%gas_optics_sw%ng /= config%n_g_sw) then
      call radiation_abort('Private ecCKD SW component requires an initialized SW model')
    end if
    if (.not. config%gas_optics_sw%is_sw) then
      call radiation_abort('Private ecCKD SW component received a longwave model')
    end if
    if (.not. associated(thermodynamics%pressure_hl) .or. &
         & .not. associated(thermodynamics%temperature_hl) .or. .not. associated(gas%mixing_ratio)) then
      call radiation_abort('Private ecCKD SW component requires allocated host inputs')
    end if
    if (size(thermodynamics%pressure_hl,1) /= ncol .or. size(thermodynamics%pressure_hl,2) /= nlev+1 .or. &
         & size(thermodynamics%temperature_hl,1) /= ncol .or. size(thermodynamics%temperature_hl,2) /= nlev+1 .or. &
         & size(gas%mixing_ratio,1) /= ncol .or. size(gas%mixing_ratio,2) /= nlev .or. &
         & size(gas%mixing_ratio,3) /= NMaxGases) then
      call radiation_abort('Private ecCKD SW component received incompatible input shapes')
    end if
    if (acc_get_device_type() /= acc_device_nvidia) then
      call radiation_abort('Private ecCKD SW component requires an active NVIDIA device')
    end if
    if (acc_get_num_devices(acc_device_nvidia) < 1) then
      call radiation_abort('Private ecCKD SW component requires an active NVIDIA device')
    end if

    do jlev=1,nlev
!DIR$ NOVECTOR
      do jcol=istartcol,iendcol
        temperature_fl(jcol,jlev) = &
             & (thermodynamics%temperature_hl(jcol,jlev)*thermodynamics%pressure_hl(jcol,jlev) &
             & +thermodynamics%temperature_hl(jcol,jlev+1)*thermodynamics%pressure_hl(jcol,jlev+1)) &
             & /(thermodynamics%pressure_hl(jcol,jlev)+thermodynamics%pressure_hl(jcol,jlev+1))
      end do
    end do
    call gas%assert_units(IVolumeMixingRatio,scale_factor=1.0_jprb,istatus=is_volume_mixing_ratio)
    concentration_scaling=1.0_jprb
    if (.not. is_volume_mixing_ratio) then
      call gas%get_scaling(IVolumeMixingRatio,concentration_scaling)
    end if

    !$acc data copyin(thermodynamics%pressure_hl,temperature_fl,gas%mixing_ratio,concentration_scaling)
    if (present(incoming_sw)) then
      !$acc data copyout(od_sw,ssa_sw,incoming_sw)
      call gas_optics_sw_acc(config%gas_optics_sw,ncol,nlev,istartcol,iendcol,NMaxGases, &
           & thermodynamics%pressure_hl,temperature_fl,gas%mixing_ratio,is_volume_mixing_ratio, &
           & concentration_scaling,single_level%solar_irradiance, &
           & single_level%spectral_solar_cycle_multiplier,od_sw,ssa_sw,incoming_sw)
      !$acc wait(1)
      !$acc end data
    else
      !$acc data copyout(od_sw,ssa_sw)
      call gas_optics_sw_acc(config%gas_optics_sw,ncol,nlev,istartcol,iendcol,NMaxGases, &
           & thermodynamics%pressure_hl,temperature_fl,gas%mixing_ratio,is_volume_mixing_ratio, &
           & concentration_scaling,single_level%solar_irradiance, &
           & single_level%spectral_solar_cycle_multiplier,od_sw,ssa_sw)
      !$acc wait(1)
      !$acc end data
    end if
    !$acc end data
  end subroutine gas_optics_sw_host_acc
end module radiation_ecckd_sw_host_acc
