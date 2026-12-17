! Private ecCKD shortwave gas-optics staging based on ecCKD by Robin Hogan
! and OpenACC donor 1bd375f9 by Michael Staneker.
! (C) Copyright 2020- ECMWF. Licensed under Apache-2.0; see COPYING.
module radiation_ecckd_sw_acc
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_ecckd_optics_acc, only : calc_optical_depth_acc
  use radiation_ecckd_tables_acc, only : calc_incoming_sw_acc
  implicit none
  private
  public :: gas_optics_sw_acc
contains
  ! All model components and arrays are caller-mapped and current. Work
  ! is enqueued on queue 1; the caller owns the completion wait and mapping
  ! lifetime. temperature_fl uses the native non-one-based active range.
  ! The caller supplies the native gas-units decision and scaling vector;
  ! keep the omitted-scaling path distinct from multiplying by one.
  subroutine gas_optics_sw_acc(model,ncol,nlev,first,last,nmaxgas, &
       & pressure_hl,temperature_fl,mixing_ratio,is_volume_mixing_ratio,concentration_scaling, &
       & solar_irradiance,solar_multiplier,od_sw,ssa_sw,incoming_sw)
    type(ckd_model_type), intent(in) :: model
    integer, intent(in) :: ncol,nlev,first,last,nmaxgas
    real(jprb), intent(in) :: pressure_hl(ncol,nlev+1)
    real(jprb), intent(in) :: temperature_fl(first:last,nlev)
    real(jprb), intent(in) :: mixing_ratio(ncol,nlev,nmaxgas),concentration_scaling(nmaxgas)
    logical, intent(in) :: is_volume_mixing_ratio
    real(jprb), intent(in) :: solar_irradiance,solar_multiplier
    real(jprb), intent(out) :: od_sw(model%ng,nlev,first:last),ssa_sw(model%ng,nlev,first:last)
    real(jprb), optional, intent(out) :: incoming_sw(model%ng,first:last)
    integer :: jcol,jlev,jg

    ! Match the native interface: initially ssa_sw contains Rayleigh
    ! optical depth; then convert absorption plus Rayleigh to total and SSA.
    if (is_volume_mixing_ratio) then
      call calc_optical_depth_acc(model,ncol,nlev,first,last,nmaxgas, &
           & pressure_hl,temperature_fl,mixing_ratio,od_sw,rayleigh_od_fl=ssa_sw)
    else
      call calc_optical_depth_acc(model,ncol,nlev,first,last,nmaxgas, &
           & pressure_hl,temperature_fl,mixing_ratio,od_sw, &
           & rayleigh_od_fl=ssa_sw,concentration_scaling=concentration_scaling)
    end if
    !$acc parallel loop collapse(3) default(present) async(1)
    do jcol=first,last
      do jlev=1,nlev
        do jg=1,model%ng
          od_sw(jg,jlev,jcol)=od_sw(jg,jlev,jcol)+ssa_sw(jg,jlev,jcol)
          ssa_sw(jg,jlev,jcol)=ssa_sw(jg,jlev,jcol)/od_sw(jg,jlev,jcol)
        end do
      end do
    end do
    !$acc end parallel loop
    if (present(incoming_sw)) then
      call calc_incoming_sw_acc(model,solar_irradiance,incoming_sw,solar_multiplier)
    end if
  end subroutine gas_optics_sw_acc
end module radiation_ecckd_sw_acc
