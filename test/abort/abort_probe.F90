! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0.
program abort_probe
  use parkind1, only : jprb
  use radiation_io, only : radiation_abort
  use radiation_gas, only : gas_type, IMassMixingRatio, IVolumeMixingRatio
  use radiation_gas_constants, only : IH2O
  implicit none

  type(gas_type) :: gas
  character(len=32) :: test_case
  logical :: status, is_single, is_status, is_valid

  call get_command_argument(1, test_case)
  if (test_case == 'noarg') then
    call radiation_abort()
  else if (test_case == 'message') then
    call radiation_abort('abort control message')
  else
    is_single = index(test_case, '_single') > 0
    is_status = index(test_case, 'status_') == 1
    is_valid = index(test_case, 'valid_') == 1

    call gas%allocate(1, 1)
    if (index(test_case, 'units_') > 0) then
      call gas%put_well_mixed(IH2O, IMassMixingRatio, 0.01_jprb)
    else if (index(test_case, 'scale_') > 0) then
      call gas%put_well_mixed(IH2O, IVolumeMixingRatio, 0.01_jprb, scale_factor=0.5_jprb)
    else if (is_valid) then
      call gas%put_well_mixed(IH2O, IVolumeMixingRatio, 0.01_jprb)
    else
      stop 90
    end if

    ! Only one gas is used: these abort tests do not depend on the separate
    ! all-gases status aggregation fix.
    if (is_valid .and. index(test_case, 'nostatus') > 0) then
      if (is_single) then
        call gas%assert_units(IVolumeMixingRatio, igas=IH2O, scale_factor=1.0_jprb)
      else
        call gas%assert_units(IVolumeMixingRatio, scale_factor=1.0_jprb)
      end if
      print '(a)', 'EXPECTED CONTROL RETURN'
      stop
    else if (is_status .or. is_valid) then
      if (is_single) then
        call gas%assert_units(IVolumeMixingRatio, igas=IH2O, scale_factor=1.0_jprb, istatus=status)
      else
        call gas%assert_units(IVolumeMixingRatio, scale_factor=1.0_jprb, istatus=status)
      end if
      if (status .neqv. is_valid) stop 91
      print '(a)', 'EXPECTED CONTROL RETURN'
      stop
    else if (is_single) then
      call gas%assert_units(IVolumeMixingRatio, igas=IH2O, scale_factor=1.0_jprb)
    else
      call gas%assert_units(IVolumeMixingRatio, scale_factor=1.0_jprb)
    end if
  end if

  ! A return from an expected abort must not look like a successful test.
  print '(a)', 'UNEXPECTED ABORT RETURN'
  stop 92
end program abort_probe
