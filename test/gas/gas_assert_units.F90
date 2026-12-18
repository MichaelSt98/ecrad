! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0.
program gas_assert_units_test
  use parkind1, only : jprb
  use radiation_gas, only : gas_type, IMassMixingRatio, IVolumeMixingRatio
  use radiation_gas_constants, only : IH2O, ICO2, IO3, IN2O, NMaxGases, AirMolarMass, GasMolarMass
  implicit none

  type(gas_type) :: gas
  integer, parameter :: gases(3) = [IH2O, ICO2, IO3]
  integer :: ja, jb, jc, jp, jk, itype, ifail, igas
  integer :: order(3)
  real(jprb) :: scaling(NMaxGases), expected
  logical :: status
  character(len=32) :: mode

#ifdef ECRAD_PRIVATE_GAS_MODULE_TEST
  ! This private-only component makes native-module contamination fail at
  ! compile time, before an incompatible derived-type interface can be used.
  if (gas%defer_device_metadata) error stop 'unexpected private gas default'
#endif
  call get_command_argument(1, mode)
  if (len_trim(mode) > 0) then
    call gas%allocate(1, 1)
    if (index(mode, 'units') > 0) then
      call gas%put_well_mixed(IH2O, IMassMixingRatio, 0.1_jprb)
    else
      call gas%put_well_mixed(IH2O, IVolumeMixingRatio, 0.1_jprb, scale_factor=0.5_jprb)
    end if
    call gas%put_well_mixed(ICO2, IVolumeMixingRatio, 0.1_jprb)
    if (index(mode, 'single') == 1) then
      call gas%assert_units(IVolumeMixingRatio, igas=IH2O)
    else
      call gas%assert_units(IVolumeMixingRatio)
    end if
    ! Returning normally means that the required abort did not happen.
    stop
  end if

  ifail = 0
  order = 0
  jp = 0
  itype = 0
  ! Empty set and individual missing gas both match, with or without status.
  call gas%assert_units(IVolumeMixingRatio, istatus=status)
  call check(status, 'empty set')
  call gas%assert_units(IVolumeMixingRatio)
  call gas%assert_units(IVolumeMixingRatio, igas=IN2O, istatus=status)
  call check(status, 'missing individual gas')
  call gas%assert_units(IVolumeMixingRatio, igas=IN2O)
  call gas%allocate(1, 1)
  call gas%put_well_mixed(IH2O, IVolumeMixingRatio, 0.1_jprb)
  call gas%put_well_mixed(ICO2, IVolumeMixingRatio, 0.1_jprb)
  call gas%assert_units(IVolumeMixingRatio, istatus=status)
  call check(status, 'all gases match default scale')
  call gas%assert_units(IVolumeMixingRatio)
  call gas%assert_units(IVolumeMixingRatio, igas=IN2O)
  call gas%put_well_mixed(IH2O, IMassMixingRatio, 0.1_jprb)
  call gas%put_well_mixed(ICO2, IVolumeMixingRatio, 0.1_jprb, scale_factor=0.5_jprb)
  call gas%put_well_mixed(IO3, IVolumeMixingRatio, 0.1_jprb)
  call gas%assert_units(IVolumeMixingRatio, istatus=status)
  call check(.not. status, 'multiple mismatches followed by match')

  ! Every permutation of insertion order, each mismatch position, both kinds.
  do ja = 1,3
    do jb = 1,3
      do jc = 1,3
        if (ja == jb .or. ja == jc .or. jb == jc) cycle
        order = [gases(ja), gases(jb), gases(jc)]
        do itype = 1,2
          do jp = 1,3
            ! The private image requires explicit deallocation before reuse;
            ! this is also harmless for the native allocate binding.
            call gas%deallocate()
            call gas%allocate(1, 1)
            do jk = 1,3
              igas = order(jk)
              if (jk == jp .and. itype == 1) then
                call gas%put_well_mixed(igas, IMassMixingRatio, 0.1_jprb)
              else if (jk == jp .and. itype == 2) then
                call gas%put_well_mixed(igas, IVolumeMixingRatio, 0.1_jprb, scale_factor=0.5_jprb)
              else
                call gas%put_well_mixed(igas, IVolumeMixingRatio, 0.1_jprb)
              end if
            end do
            call gas%assert_units(IVolumeMixingRatio, istatus=status)
            call check(.not. status, 'all gases mismatch')
            ! This is the decision made by the native ecCKD interface.
            if (.not. status) then
              call gas%get_scaling(IVolumeMixingRatio, scaling)
            else
              scaling = 1.0_jprb
            end if
            if (itype == 1) then
              expected = AirMolarMass / GasMolarMass(order(jp))
            else
              expected = 0.5_jprb
            end if
            call check(abs(scaling(order(jp))-expected) <= epsilon(expected)*abs(expected), 'ecCKD scaling')
            do jk = 1,3
              call gas%assert_units(IVolumeMixingRatio, igas=order(jk), istatus=status)
              call check(status .eqv. (jk /= jp), 'individual gas')
            end do
            call gas%assert_units(IVolumeMixingRatio, igas=IN2O, istatus=status)
            call check(status, 'missing gas among present gases')
          end do
        end do
        call gas%deallocate()
        call gas%allocate(1, 1)
        do jk = 1,3
          call gas%put_well_mixed(order(jk), IVolumeMixingRatio, 0.1_jprb, scale_factor=0.5_jprb)
        end do
        call gas%assert_units(IVolumeMixingRatio, scale_factor=0.5_jprb, istatus=status)
        call check(status, 'all gases match explicit scale')
        call gas%assert_units(IVolumeMixingRatio, scale_factor=0.5_jprb)
        call gas%put_well_mixed(order(2), IVolumeMixingRatio, 0.1_jprb, scale_factor=0.25_jprb)
        call gas%assert_units(IVolumeMixingRatio, scale_factor=0.5_jprb, istatus=status)
        call check(.not. status, 'middle gas differs from explicit scale')
        call gas%assert_units(IVolumeMixingRatio, istatus=status)
        call check(.not. status, 'default scale differs')
      end do
    end do
  end do
  call gas%deallocate()
  if (ifail /= 0) then
    write(*,*) 'Failures:', ifail
    error stop 1
  end if
contains
  subroutine check(condition, message)
    logical, intent(in) :: condition
    character(len=*), intent(in) :: message
    if (.not. condition) then
      write(*,*) trim(message), ' order=', order, ' position=', jp, ' type=', itype
      ifail = ifail + 1
    end if
  end subroutine check
end program gas_assert_units_test
