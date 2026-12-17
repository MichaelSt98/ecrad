! Private ecCKD coefficient-component mappings adapted from OpenACC donor
! 1bd375f9 by Michael Staneker, based on ecCKD by Robin Hogan.
! (C) Copyright 2020- ECMWF. Licensed under Apache-2.0; see COPYING.
module radiation_ecckd_mapping_acc
  use radiation_ecckd, only : ckd_model_type
  implicit none
  private
  public :: map_ecckd_components_acc, unmap_ecckd_components_acc
  public :: enter_ecckd_model_acc, exit_ecckd_model_acc
contains
  ! Private single-owner experiment. The model and all its components must
  ! be initially unmapped and immutable until the matching exit. Only queue 1
  ! may access them, and callers must finish any other users before exit.
  subroutine enter_ecckd_model_acc(this)
    type(ckd_model_type), intent(inout) :: this
    !$acc enter data copyin(this) async(1)
    call map_ecckd_components_acc(this)
    !$acc wait(1)
  end subroutine enter_ecckd_model_acc

  subroutine exit_ecckd_model_acc(this)
    type(ckd_model_type), intent(inout) :: this
    !$acc wait(1)
    call unmap_ecckd_components_acc(this)
    !$acc exit data delete(this) async(1)
    !$acc wait(1)
  end subroutine exit_ecckd_model_acc

  ! Caller must map this exact parent object first, keep it and its
  ! allocatable components unchanged, and wait on queue 1 before use from
  ! another queue or the host. This routine does not own the parent.
  subroutine map_ecckd_components_acc(this)
    type(ckd_model_type), intent(inout) :: this
    integer :: jgas
    !$acc enter data copyin(this%temperature1) if(allocated(this%temperature1)) async(1)
    !$acc enter data copyin(this%planck_function) if(allocated(this%planck_function)) async(1)
    !$acc enter data copyin(this%norm_solar_irradiance) if(allocated(this%norm_solar_irradiance)) async(1)
    !$acc enter data copyin(this%norm_amplitude_solar_irradiance) &
    !$acc   if(allocated(this%norm_amplitude_solar_irradiance)) async(1)
    !$acc enter data copyin(this%rayleigh_molar_scat) if(allocated(this%rayleigh_molar_scat)) async(1)
    if (allocated(this%single_gas)) then
      !$acc enter data copyin(this%single_gas) async(1)
      do jgas=1,size(this%single_gas)
        if (allocated(this%single_gas(jgas)%molar_abs)) then
          !$acc enter data copyin(this%single_gas(jgas)%molar_abs) async(1)
        end if
        if (allocated(this%single_gas(jgas)%molar_abs_conc)) then
          !$acc enter data copyin(this%single_gas(jgas)%molar_abs_conc) async(1)
        end if
      end do
    end if
  end subroutine map_ecckd_components_acc

  ! Caller must complete all users before teardown, wait for queue 1
  ! afterward, and delete the parent mapping only after its children.
  subroutine unmap_ecckd_components_acc(this)
    type(ckd_model_type), intent(inout) :: this
    integer :: jgas
    if (allocated(this%single_gas)) then
      do jgas=1,size(this%single_gas)
        if (allocated(this%single_gas(jgas)%molar_abs)) then
          !$acc exit data delete(this%single_gas(jgas)%molar_abs) async(1)
        end if
        if (allocated(this%single_gas(jgas)%molar_abs_conc)) then
          !$acc exit data delete(this%single_gas(jgas)%molar_abs_conc) async(1)
        end if
      end do
      !$acc exit data delete(this%single_gas) async(1)
    end if
    !$acc exit data delete(this%temperature1) if(allocated(this%temperature1)) async(1)
    !$acc exit data delete(this%planck_function) if(allocated(this%planck_function)) async(1)
    !$acc exit data delete(this%norm_solar_irradiance) if(allocated(this%norm_solar_irradiance)) async(1)
    !$acc exit data delete(this%norm_amplitude_solar_irradiance) &
    !$acc   if(allocated(this%norm_amplitude_solar_irradiance)) async(1)
    !$acc exit data delete(this%rayleigh_molar_scat) if(allocated(this%rayleigh_molar_scat)) async(1)
  end subroutine unmap_ecckd_components_acc
end module radiation_ecckd_mapping_acc
