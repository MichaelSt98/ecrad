! Private table kernels adapted from radiation_ecckd by Robin Hogan and
! OpenACC donor commits 336ab26c and 5eb7ebaf by Michael Staneker, as
! integrated in 1bd375f9.
! (C) Copyright 2020- ECMWF. Licensed under Apache-2.0; see COPYING.
module radiation_ecckd_tables_acc
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  implicit none
  private
  public :: calc_planck_function_acc, calc_incoming_sw_acc
contains
  ! Caller maps each model and the corresponding allocated table components,
  ! attaches the components to the device model, and maps inputs and outputs.
  ! Planck requires planck_function; solar requires norm_solar_irradiance and,
  ! when the multiplier is nonzero, norm_amplitude_solar_irradiance. These
  ! kernels do not own, refresh or delete mappings. Work is asynchronous on
  ! queue 1: the caller must order updates, reuse and deletion accordingly.
  subroutine calc_planck_function_acc(this, nt, temperature, planck)
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: nt
    real(jprb), intent(in) :: temperature(:)
    real(jprb), intent(out) :: planck(this%ng,nt)
    real(jprb) :: tindex1, tw1, tw2
    integer :: it1, jt, jg

    !$acc parallel loop collapse(2) default(present) async(1) private(tindex1,tw1,tw2,it1)
    do jt = 1,nt
      do jg = 1,this%ng
        tindex1 = (temperature(jt) - this%temperature1_planck) &
             &   * (1.0_jprb / this%d_temperature_planck)
        if (tindex1 >= 0) then
          tindex1 = 1.0_jprb + tindex1
          it1 = min(int(tindex1), this%nplanck-1)
          tw2 = tindex1 - it1
          tw1 = 1.0_jprb - tw2
          planck(jg,jt) = tw1 * this%planck_function(jg,it1) &
               &        + tw2 * this%planck_function(jg,it1+1)
        else
          planck(jg,jt) = this%planck_function(jg,1) &
               &        * (temperature(jt)/this%temperature1_planck)
        end if
      end do
    end do
    !$acc end parallel loop
  end subroutine calc_planck_function_acc

  subroutine calc_incoming_sw_acc(this,total_solar_irradiance,spectral_solar_irradiance,solar_spectral_multiplier)
    use radiation_io, only : nulerr, radiation_abort
    class(ckd_model_type), intent(in) :: this
    real(jprb), intent(in) :: total_solar_irradiance,solar_spectral_multiplier
    real(jprb), intent(out) :: spectral_solar_irradiance(:,:)
    integer :: jg,jcol
    if (solar_spectral_multiplier /= 0.0_jprb .and. .not. allocated(this%norm_amplitude_solar_irradiance)) then
      write(nulerr, '(a)') '*** Error in calc_incoming_sw: no information present on solar cycle'
      ! The message-bearing path also returns a failure exit status with NVHPC.
      call radiation_abort('Error in radiation scheme')
    end if
    if (solar_spectral_multiplier == 0.0_jprb) then
      !$acc parallel loop collapse(2) default(present) async(1)
      do jcol=1,size(spectral_solar_irradiance,2)
        do jg=1,this%ng
          spectral_solar_irradiance(jg,jcol)=total_solar_irradiance*this%norm_solar_irradiance(jg)
        end do
      end do
      !$acc end parallel loop
    else
      !$acc parallel loop collapse(2) default(present) async(1)
      do jcol=1,size(spectral_solar_irradiance,2)
        do jg=1,this%ng
          spectral_solar_irradiance(jg,jcol)=total_solar_irradiance*(this%norm_solar_irradiance(jg) &
               & +solar_spectral_multiplier*this%norm_amplitude_solar_irradiance(jg))
        end do
      end do
      !$acc end parallel loop
    end if
  end subroutine calc_incoming_sw_acc
end module radiation_ecckd_tables_acc
