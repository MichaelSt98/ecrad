! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
program private_ecckd_tables
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use, intrinsic :: iso_fortran_env, only : int8
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_ecckd_tables_acc, only : calc_planck_function_acc, calc_incoming_sw_acc
  implicit none
  integer, parameter :: nt=11, first=2, last=10, ns=6, first_sw=2, last_sw=5
  real(jprb), parameter :: sentinel=-9876.0_jprb
  real(jprb), parameter :: scale_floor=1.0e-8_jprb
  type(ckd_model_type) :: lw, sw
  character(len=1024) :: lw_file, sw_file, mode
  character(len=64) :: label
  real(jprb) :: temperature(nt), multiplier, tolerance
  real(jprb), allocatable :: host_planck(:,:), device_planck(:,:), previous_planck(:,:)
  real(jprb), allocatable :: host_solar(:,:), device_solar(:,:), previous_solar(:,:)
  real(jprb), allocatable :: solar_from_file(:)
  integer :: ipass, irefresh, imult, on_host

  if (command_argument_count() < 2 .or. command_argument_count() > 3) &
       & error stop 'expected LW and SW coefficient files and optional test mode'
  call get_command_argument(1,lw_file)
  call get_command_argument(2,sw_file)
  call lw%read(trim(lw_file),0)
  call sw%read(trim(sw_file),0)
  if (lw%is_sw .or. .not. sw%is_sw .or. lw%nplanck < 2 .or. lw%ng < 1 .or. sw%ng < 1) &
       & error stop 'unexpected coefficient files'
  if (.not. all(ieee_is_finite(lw%planck_function)) .or. &
       & .not. all(ieee_is_finite(sw%norm_solar_irradiance))) error stop 'nonfinite coefficients'
  solar_from_file=sw%norm_solar_irradiance
  allocate(host_planck(lw%ng,nt),device_planck(lw%ng,nt),previous_planck(lw%ng,nt))
  allocate(host_solar(sw%ng,ns),device_solar(sw%ng,ns),previous_solar(sw%ng,ns))
  tolerance=32.0_jprb*epsilon(1.0_jprb)
  if (command_argument_count() == 3) then
    call get_command_argument(3,mode)
    select case (trim(mode))
    case ('missing-cycle')
      if (allocated(sw%norm_amplitude_solar_irradiance)) error stop 'unexpected solar-cycle data'
      call calc_incoming_sw_acc(sw,1361.0_jprb,device_solar,0.5_jprb)
      stop 0 ! The guard test must reject a return without aborting.
    case ('metrics-self-test')
      call metrics_self_test()
      stop 0
    case default
      error stop 'unknown test mode'
    end select
  end if
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'
  print '(a)', 'TABLE_DEVICE_EXECUTION_CONFIRMED'

  do ipass=1,2
    ! The mean spectrum is from NetCDF. No solar-cycle fixture is assumed;
    ! the optional cycle amplitude is deliberately synthetic.
    if (ipass == 2) then
      allocate(sw%norm_amplitude_solar_irradiance(sw%ng))
      sw%norm_amplitude_solar_irradiance=0.1_jprb*(sw%norm_solar_irradiance-1.0_jprb/real(sw%ng,jprb))
    end if
    temperature=[-777.0_jprb,0.0_jprb,0.5_jprb*lw%temperature1_planck,lw%temperature1_planck, &
         & lw%temperature1_planck+0.5_jprb*lw%d_temperature_planck, &
         & lw%temperature1_planck+lw%d_temperature_planck, &
         & lw%temperature1_planck+real(lw%nplanck-2,jprb)*lw%d_temperature_planck, &
         & lw%temperature1_planck+real(lw%nplanck-1,jprb)*lw%d_temperature_planck, &
         & lw%temperature1_planck+real(lw%nplanck,jprb)*lw%d_temperature_planck,999.0_jprb,-777.0_jprb]
    device_planck=sentinel
    device_solar=sentinel
    !$acc enter data copyin(lw,sw,temperature,device_planck,device_solar)
    !$acc enter data copyin(lw%planck_function,sw%norm_solar_irradiance) async(1)
    if (allocated(sw%norm_amplitude_solar_irradiance)) then
      !$acc enter data copyin(sw%norm_amplitude_solar_irradiance) async(1)
    end if
    do irefresh=1,2
      if (irefresh == 2) then
        ! Refresh in the same mappings; outputs must reflect both changed tables
        ! and changed inputs, not the initial device copies.
        lw%planck_function=1.125_jprb*lw%planck_function
        sw%norm_solar_irradiance=1.125_jprb*sw%norm_solar_irradiance
        temperature(first:last)=temperature(first:last)+3.0_jprb
        !$acc update device(lw%planck_function,sw%norm_solar_irradiance,temperature) async(1)
        if (allocated(sw%norm_amplitude_solar_irradiance)) then
          sw%norm_amplitude_solar_irradiance=1.5_jprb*sw%norm_amplitude_solar_irradiance
          !$acc update device(sw%norm_amplitude_solar_irradiance) async(1)
        end if
      end if
      host_planck=sentinel
      call lw%calc_planck_function(last-first+1,temperature(first:last),host_planck(:,first:last))
      call calc_planck_function_acc(lw,last-first+1,temperature(first:last),device_planck(:,first:last))
      !$acc update host(device_planck) async(1)
      !$acc wait(1)
      if (any(device_planck(:,1:first-1) /= sentinel) .or. &
           & any(device_planck(:,last+1:nt) /= sentinel)) error stop 'Planck range overwritten'
      write(label,'(a,i0,a,i0)') 'planck_p',ipass,'_r',irefresh
      call check_values(host_planck(:,first:last),device_planck(:,first:last),label,.true.)
      if (irefresh == 1) then
        previous_planck=device_planck
      else if (.not. any(device_planck(:,first:last) /= previous_planck(:,first:last))) then
        error stop 'Planck refresh not observed'
      end if
      do imult=1,merge(3,1,ipass == 2)
        multiplier=0.0_jprb
        if (imult == 2) multiplier=0.5_jprb
        if (imult == 3) multiplier=-0.5_jprb
        host_solar=sentinel
        call sw%calc_incoming_sw(1361.0_jprb,host_solar(:,first_sw:last_sw),multiplier)
        call calc_incoming_sw_acc(sw,1361.0_jprb,device_solar(:,first_sw:last_sw),multiplier)
        !$acc update host(device_solar) async(1)
        !$acc wait(1)
        if (.not. solar_sentinels_ok(device_solar)) error stop 'solar range overwritten'
        write(label,'(a,i0,a,i0,a,i0)') 'solar_p',ipass,'_r',irefresh,'_m',imult
        call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),label,.true.)
        if (imult == 1) then
          if (irefresh == 1) then
            previous_solar=device_solar
          else if (.not. any(device_solar(:,first_sw:last_sw) /= previous_solar(:,first_sw:last_sw))) then
            error stop 'solar refresh not observed'
          end if
        end if
      end do
    end do
    if (allocated(sw%norm_amplitude_solar_irradiance)) then
      !$acc exit data delete(sw%norm_amplitude_solar_irradiance) async(1)
    end if
    !$acc exit data delete(lw%planck_function,sw%norm_solar_irradiance) async(1)
    !$acc wait(1)
    !$acc exit data delete(lw,sw,temperature,device_planck,device_solar)
  end do
  ! Use the original file-derived mean for ABA, rather than the deliberately
  ! rescaled mean used by the earlier refresh checks.
  sw%norm_solar_irradiance=solar_from_file
  sw%norm_amplitude_solar_irradiance=0.1_jprb*(solar_from_file-1.0_jprb/real(sw%ng,jprb))
  call check_amplitude_aba()
  call check_isolated_aba(.true.)
  call check_isolated_aba(.false.)
contains
  subroutine check_values(expected,actual,name,expect_match)
    real(jprb), intent(in) :: expected(:,:),actual(:,:)
    character(len=*), intent(in) :: name
    logical, intent(in) :: expect_match
    real(jprb) :: max_abs, max_scaled, max_reference, max_actual
    logical :: matches
    if (.not. arrays_finite(expected,actual)) then
      print *, trim(name), ' nonfinite'
      error stop 1
    end if
    ! Elementwise scaling: no inactive sentinel or other g-point can mask an
    ! error. The small absolute floor is 32*epsilon*1e-8 in the output units.
    max_abs=maxval(abs(actual-expected))
    max_scaled=maxval(abs(actual-expected)/max(abs(expected),scale_floor))
    max_reference=maxval(abs(expected))
    max_actual=maxval(abs(actual))
    if (.not. ieee_is_finite(max_abs) .or. .not. ieee_is_finite(max_scaled) .or. &
         & .not. ieee_is_finite(max_reference) .or. .not. ieee_is_finite(max_actual)) &
         & error stop 'nonfinite comparison metrics'
    matches=.not. any(abs(actual-expected) > tolerance*max(abs(expected),scale_floor))
    ! CSV fields: case, precision bits, active count, max absolute error,
    ! max elementwise scaled error, max abs reference, max abs device,
    ! tolerance, scale floor.
    write(*,'(a,",",a,",",i0,",",i0,6(",",es25.16e3))') 'TABLE_METRIC',trim(name), &
         & storage_size(1.0_jprb),size(expected),max_abs,max_scaled,max_reference,max_actual,tolerance,scale_floor
    if (matches .neqv. expect_match) then
      print *, trim(name), ' unexpected comparison result'
      error stop 1
    end if
  end subroutine check_values

  logical function arrays_finite(expected,actual)
    real(jprb), intent(in) :: expected(:,:),actual(:,:)
    arrays_finite=all(ieee_is_finite(expected)) .and. all(ieee_is_finite(actual))
  end function arrays_finite

  logical function solar_sentinels_ok(values)
    real(jprb), intent(in) :: values(:,:)
    solar_sentinels_ok=all(values(:,1:first_sw-1) == sentinel) .and. &
         & all(values(:,last_sw+1:ns) == sentinel)
  end function solar_sentinels_ok

  logical function identical_bits(left,right)
    real(jprb), intent(in) :: left(:,:),right(:,:)
    integer :: nbytes
    if (any(shape(left) /= shape(right))) then
      identical_bits=.false.
      return
    end if
    nbytes=size(left)*storage_size(left(1,1))/8
    identical_bits=all(transfer(left,[0_int8],nbytes) == transfer(right,[0_int8],nbytes))
  end function identical_bits

  subroutine metrics_self_test()
    real(jprb) :: expected(2,2),actual(2,2),ranges(2,ns)
    expected=1.0_jprb
    actual=expected
    call check_values(expected,actual,'cpu_match',.true.)
    actual(1,1)=2.0_jprb
    call check_values(expected,actual,'cpu_expected_mismatch',.false.)
    actual(1,1)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (arrays_finite(expected,actual)) error stop 'NaN control not rejected'
    ranges=sentinel
    if (.not. solar_sentinels_ok(ranges)) error stop 'valid sentinels rejected'
    ranges(1,1)=0.0_jprb
    if (solar_sentinels_ok(ranges)) error stop 'bad sentinel accepted'
    actual=expected
    if (.not. identical_bits(expected,actual)) error stop 'identical-bit control failed'
    actual(2,2)=2.0_jprb
    if (identical_bits(expected,actual)) error stop 'different-bit control failed'
    print '(a)', 'TABLE_CPU_CONTROLS_PASSED'
  end subroutine metrics_self_test

  subroutine check_amplitude_aba()
    real(jprb) :: amplitude_a(sw%ng),solar_a(sw%ng,ns),solar_b(sw%ng,ns)
    if (.not. allocated(sw%norm_amplitude_solar_irradiance)) error stop 'missing ABA amplitude'
    amplitude_a=sw%norm_amplitude_solar_irradiance
    device_solar=sentinel
    ! One mapping for the complete sequence. Mean irradiance and all other
    ! inputs stay fixed; only the amplitude changes on the host/device.
    !$acc enter data copyin(sw,device_solar)
    !$acc enter data copyin(sw%norm_solar_irradiance,sw%norm_amplitude_solar_irradiance) async(1)
    call sw%calc_incoming_sw(1361.0_jprb,host_solar(:,first_sw:last_sw),0.5_jprb)
    call run_aba_device()
    call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),'aba_a1',.true.)
    solar_a=device_solar

    sw%norm_amplitude_solar_irradiance=2.0_jprb*amplitude_a
    call sw%calc_incoming_sw(1361.0_jprb,host_solar(:,first_sw:last_sw),0.5_jprb)
    ! Deliberately omit the update: the stale device must still produce A,
    ! and comparison with the host's B must fail the original tolerance.
    call run_aba_device()
    if (.not. identical_bits(device_solar,solar_a)) error stop 'stale B did not retain A'
    call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),'aba_stale_b',.false.)
    !$acc update device(sw%norm_amplitude_solar_irradiance) async(1)
    call run_aba_device()
    call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),'aba_b',.true.)
    if (identical_bits(device_solar,solar_a)) error stop 'amplitude B did not change output'
    solar_b=device_solar

    sw%norm_amplitude_solar_irradiance=amplitude_a
    call sw%calc_incoming_sw(1361.0_jprb,host_solar(:,first_sw:last_sw),0.5_jprb)
    ! Omitting restoration must retain B and fail the comparison to A.
    call run_aba_device()
    if (.not. identical_bits(device_solar,solar_b)) error stop 'stale A did not retain B'
    call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),'aba_stale_a',.false.)
    !$acc update device(sw%norm_amplitude_solar_irradiance) async(1)
    call run_aba_device()
    call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),'aba_a2',.true.)
    if (.not. identical_bits(device_solar,solar_a)) error stop 'restored A is not bit-identical'
    print '(a)', 'TABLE_ABA_EXACT_CONTROLS_PASSED'
    !$acc exit data delete(sw%norm_amplitude_solar_irradiance,sw%norm_solar_irradiance) async(1)
    !$acc wait(1)
    !$acc exit data delete(sw,device_solar)
  end subroutine check_amplitude_aba

  subroutine run_aba_device()
    call calc_incoming_sw_acc(sw,1361.0_jprb,device_solar(:,first_sw:last_sw),0.5_jprb)
    !$acc update host(device_solar) async(1)
    !$acc wait(1)
    if (.not. solar_sentinels_ok(device_solar)) error stop 'ABA solar range overwritten'
  end subroutine run_aba_device

  subroutine check_isolated_aba(is_planck)
    logical, intent(in) :: is_planck
    integer :: npoints,ncolumns,lo,hi
    character(len=16) :: prefix
    real(jprb), allocatable :: host(:,:),device(:,:),a(:,:),b(:,:),planck_a(:,:),mean_a(:)
    if (is_planck) then
      npoints=lw%ng; ncolumns=nt; lo=first; hi=last; prefix='planck_aba_'
      planck_a=lw%planck_function
    else
      npoints=sw%ng; ncolumns=ns; lo=first_sw; hi=last_sw; prefix='mean_aba_'
      mean_a=sw%norm_solar_irradiance
    end if
    allocate(host(npoints,ncolumns),device(npoints,ncolumns),a(npoints,ncolumns),b(npoints,ncolumns))
    host=sentinel
    device=sentinel
    if (is_planck) then
      !$acc enter data copyin(lw,temperature,device)
      !$acc enter data copyin(lw%planck_function) async(1)
    else
      !$acc enter data copyin(sw,device)
      !$acc enter data copyin(sw%norm_solar_irradiance) async(1)
    end if
    call isolated_host(is_planck,host,lo,hi)
    call isolated_device(is_planck,device,lo,hi)
    call check_values(host(:,lo:hi),device(:,lo:hi),trim(prefix)//'a1',.true.)
    a=device
    if (is_planck) then
      lw%planck_function=2.0_jprb*planck_a
    else
      sw%norm_solar_irradiance=2.0_jprb*mean_a
    end if
    call isolated_host(is_planck,host,lo,hi)
    call isolated_device(is_planck,device,lo,hi)
    if (.not. identical_bits(device,a)) error stop 'isolated stale B did not retain A'
    call check_values(host(:,lo:hi),device(:,lo:hi),trim(prefix)//'stale_b',.false.)
    if (is_planck) then
      !$acc update device(lw%planck_function) async(1)
    else
      !$acc update device(sw%norm_solar_irradiance) async(1)
    end if
    call isolated_device(is_planck,device,lo,hi)
    call check_values(host(:,lo:hi),device(:,lo:hi),trim(prefix)//'b',.true.)
    if (identical_bits(device,a)) error stop 'isolated B did not change output'
    b=device
    if (is_planck) then
      lw%planck_function=planck_a
    else
      sw%norm_solar_irradiance=mean_a
    end if
    call isolated_host(is_planck,host,lo,hi)
    call isolated_device(is_planck,device,lo,hi)
    if (.not. identical_bits(device,b)) error stop 'isolated stale A did not retain B'
    call check_values(host(:,lo:hi),device(:,lo:hi),trim(prefix)//'stale_a',.false.)
    if (is_planck) then
      !$acc update device(lw%planck_function) async(1)
    else
      !$acc update device(sw%norm_solar_irradiance) async(1)
    end if
    call isolated_device(is_planck,device,lo,hi)
    call check_values(host(:,lo:hi),device(:,lo:hi),trim(prefix)//'a2',.true.)
    if (.not. identical_bits(device,a)) error stop 'isolated restored A not bit-identical'
    if (is_planck) then
      print '(a)', 'TABLE_PLANCK_ABA_EXACT_CONTROLS_PASSED'
      !$acc exit data delete(lw%planck_function) async(1)
      !$acc wait(1)
      !$acc exit data delete(lw,temperature,device)
    else
      print '(a)', 'TABLE_MEAN_ABA_EXACT_CONTROLS_PASSED'
      !$acc exit data delete(sw%norm_solar_irradiance) async(1)
      !$acc wait(1)
      !$acc exit data delete(sw,device)
    end if
  end subroutine check_isolated_aba

  subroutine isolated_host(is_planck,host,lo,hi)
    logical, intent(in) :: is_planck
    real(jprb), intent(inout) :: host(:,:)
    integer, intent(in) :: lo,hi
    if (is_planck) then
      call lw%calc_planck_function(hi-lo+1,temperature(lo:hi),host(:,lo:hi))
    else
      call sw%calc_incoming_sw(1361.0_jprb,host(:,lo:hi),0.0_jprb)
    end if
  end subroutine isolated_host

  subroutine isolated_device(is_planck,device,lo,hi)
    logical, intent(in) :: is_planck
    real(jprb), intent(inout) :: device(:,:)
    integer, intent(in) :: lo,hi
    if (is_planck) then
      call calc_planck_function_acc(lw,hi-lo+1,temperature(lo:hi),device(:,lo:hi))
    else
      call calc_incoming_sw_acc(sw,1361.0_jprb,device(:,lo:hi),0.0_jprb)
    end if
    !$acc update host(device) async(1)
    !$acc wait(1)
    if (any(device(:,1:lo-1) /= sentinel) .or. any(device(:,hi+1:) /= sentinel)) &
         & error stop 'isolated padding overwritten'
  end subroutine isolated_device
end program private_ecckd_tables
