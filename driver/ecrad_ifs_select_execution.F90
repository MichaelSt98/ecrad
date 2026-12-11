! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Experimental flat IFS driver only. Choose the backend once before setup;
! both driver procedures read the ordinary three arguments unchanged.
program ecrad_ifs_select_execution
  use iso_c_binding, only : c_int
  implicit none
  character(len=16) :: execution_mode
  integer :: status

  interface
    subroutine ecrad_private_acc_run_mode(mode) bind(c)
      import :: c_int
      integer(c_int), value, intent(in) :: mode
    end subroutine ecrad_private_acc_run_mode
    subroutine ecrad_native_ifs_run()
    end subroutine ecrad_native_ifs_run
  end interface

  call get_environment_variable('ECRAD_IFS_EXECUTION', execution_mode, status=status)
  if (status == 1) execution_mode = 'native'
  if (status /= 0 .and. status /= 1) error stop 'Invalid ECRAD_IFS_EXECUTION'
  select case (execution_mode)
  case ('native')
    call ecrad_native_ifs_run()
  case ('acc-host')
    call ecrad_private_acc_run_mode(0_c_int)
  case ('device')
    call ecrad_private_acc_run_mode(1_c_int)
  case default
    error stop 'ECRAD_IFS_EXECUTION must be native, acc-host or device'
  end select
end program ecrad_ifs_select_execution
