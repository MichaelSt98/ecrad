! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
program private_ecckd_tables
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_ecckd_tables_acc, only : calc_planck_function_acc, calc_incoming_sw_acc
  implicit none
  integer, parameter :: nt=9, first=2, last=8, ns=6, first_sw=2, last_sw=5
  real(jprb), parameter :: sentinel=-9876.0_jprb
  type(ckd_model_type) :: lw, sw
  character(len=1024) :: lw_file, sw_file, mode
  real(jprb) :: temperature(nt), multiplier, tolerance
  real(jprb), allocatable :: host_planck(:,:), device_planck(:,:), previous_planck(:,:)
  real(jprb), allocatable :: host_solar(:,:), device_solar(:,:), previous_solar(:,:)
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
  allocate(host_planck(lw%ng,nt),device_planck(lw%ng,nt),previous_planck(lw%ng,nt))
  allocate(host_solar(sw%ng,ns),device_solar(sw%ng,ns),previous_solar(sw%ng,ns))
  if (command_argument_count() == 3) then
    call get_command_argument(3,mode)
    if (trim(mode) /= 'missing-cycle') error stop 'unknown test mode'
    if (allocated(sw%norm_amplitude_solar_irradiance)) error stop 'unexpected solar-cycle data'
    call calc_incoming_sw_acc(sw,1361.0_jprb,device_solar,0.5_jprb)
    stop 0 ! The guard test must reject a return without aborting.
  end if
  tolerance=32.0_jprb*epsilon(1.0_jprb)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'

  do ipass=1,2
    ! The mean spectrum is from NetCDF. No solar-cycle fixture is assumed;
    ! the optional cycle amplitude is deliberately synthetic.
    if (ipass == 2) then
      allocate(sw%norm_amplitude_solar_irradiance(sw%ng))
      sw%norm_amplitude_solar_irradiance=0.1_jprb*(sw%norm_solar_irradiance-1.0_jprb/real(sw%ng,jprb))
    end if
    temperature=[0.0_jprb,0.5_jprb*lw%temperature1_planck,lw%temperature1_planck, &
         & lw%temperature1_planck+0.5_jprb*lw%d_temperature_planck, &
         & lw%temperature1_planck+lw%d_temperature_planck, &
         & lw%temperature1_planck+real(lw%nplanck-2,jprb)*lw%d_temperature_planck, &
         & lw%temperature1_planck+real(lw%nplanck-1,jprb)*lw%d_temperature_planck, &
         & lw%temperature1_planck+real(lw%nplanck,jprb)*lw%d_temperature_planck,999.0_jprb]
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
      call check_values(host_planck(:,first:last),device_planck(:,first:last),'Planck')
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
        if (any(device_solar(:,1:first_sw-1) /= sentinel) .or. &
             & any(device_solar(:,last_sw+1:ns) /= sentinel)) error stop 'solar range overwritten'
        call check_values(host_solar(:,first_sw:last_sw),device_solar(:,first_sw:last_sw),'solar')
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
contains
  subroutine check_values(expected,actual,name)
    real(jprb), intent(in) :: expected(:,:),actual(:,:)
    character(len=*), intent(in) :: name
    if (.not. all(ieee_is_finite(expected)) .or. .not. all(ieee_is_finite(actual))) then
      print *, trim(name), ' nonfinite'
      error stop 1
    end if
    ! Elementwise scaling: no inactive sentinel or other g-point can mask an
    ! error. The small absolute floor is 32*epsilon*1e-8 in the output units.
    if (any(abs(actual-expected) > tolerance*max(abs(expected),1.0e-8_jprb))) then
      print *, trim(name), ' mismatch, max abs error:', maxval(abs(actual-expected))
      error stop 1
    end if
  end subroutine check_values
end program private_ecckd_tables
