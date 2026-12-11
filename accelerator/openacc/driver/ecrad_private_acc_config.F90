! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
module ecrad_private_acc_config
  use radiation_config, only : config_type, IGasModelIFSRRTMG, ISolverMcICAACC
  use radiation_io, only : radiation_abort
  implicit none
  private
  public :: check_private_acc_config

contains

  subroutine check_private_acc_config(config)
    type(config_type), intent(in) :: config

    ! The flat private driver does not implement a mixed-backend fallback.
    if (config%i_gas_model_sw /= IGasModelIFSRRTMG .or. config%i_gas_model_lw /= IGasModelIFSRRTMG &
        .or. config%i_solver_sw /= ISolverMcICAACC .or. config%i_solver_lw /= ISolverMcICAACC) then
      call radiation_abort('Private OpenACC requires RRTMG-IFS and McICA ACC in both wavebands')
    end if

    ! Its output path unconditionally accesses the LW, SW and clear-sky
    ! flux arrays and passes direct-beam arrays to the IFS interface.
    if (.not. (config%do_lw .and. config%do_sw .and. config%do_clear .and. config%do_sw_direct)) then
      call radiation_abort('Private OpenACC requires LW, SW, clear-sky and direct-SW fluxes')
    end if
  end subroutine check_private_acc_config
end module ecrad_private_acc_config
