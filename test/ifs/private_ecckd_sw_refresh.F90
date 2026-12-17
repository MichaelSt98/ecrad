! Independently varied host inputs for the private ecCKD SW component.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
program private_ecckd_sw_refresh
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use, intrinsic :: iso_fortran_env, only : int8
  use openacc, only : acc_init, acc_get_num_devices, acc_device_nvidia, acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_config, only : config_type, IGasModelECCKD
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_single_level, only : single_level_type
  use radiation_gas, only : gas_type, IVolumeMixingRatio
  use radiation_gas_constants, only : IH2O, ICO2, IO3, IN2O, ICO, ICH4, IO2, NMaxGases
  use radiation_ecckd_interface, only : gas_optics
  use radiation_ecckd_mapping_acc, only : enter_ecckd_model_acc, exit_ecckd_model_acc
  use radiation_ecckd_sw_host_acc, only : gas_optics_sw_host_acc
  implicit none
  integer, parameter :: ncol=67,nlev=9,first=5,last=60,ncase=5
  real(jprb), parameter :: sentinel=-999.0_jprb, scale_floor=1.0e-12_jprb
  character(len=11), parameter :: case_name(ncase) = &
       & [character(len=11) :: 'temperature','water','pressure','scaling','solar']
  type(config_type) :: config
  type(thermodynamics_type) :: thermo
  type(single_level_type) :: single
  type(gas_type) :: gas
  real(jprb), allocatable :: odlw(:,:,:),h_od(:,:,:),d_od(:,:,:),saved_od(:,:,:)
  real(jprb), allocatable :: h_ssa(:,:,:),d_ssa(:,:,:),saved_ssa(:,:,:)
  real(jprb), allocatable :: h_sw(:,:),d_sw(:,:),saved_sw(:,:)
  real(jprb) :: temperature_a(ncol,nlev+1),pressure_a(ncol,nlev+1),water_a(ncol,nlev)
  real(jprb) :: scaling_a(NMaxGases),solar_a,weighted_center
  logical :: changed(ncase),is_volume_mixing_ratio
  character(len=1024) :: filename,mode
  integer :: lev,col,jgas,icase,ipass,on_host

  if (command_argument_count() == 1) then
    call get_command_argument(1,mode)
    if (trim(mode) == 'controls') then
      call metrics_controls()
      stop 0
    end if
  end if
  if (command_argument_count() < 1 .or. command_argument_count() > 2) error stop 'expected SW file and optional mode'
  call get_command_argument(1,filename)
  mode='device'
  if (command_argument_count() == 2) call get_command_argument(2,mode)
  if (trim(mode) /= 'device' .and. trim(mode) /= 'missing-present') error stop 'unknown test mode'
  if (acc_get_num_devices(acc_device_nvidia) < 1) error stop 'test requires NVIDIA GPU'
  call acc_init(acc_device_nvidia)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'unexpected host execution'

  config%do_sw=.true.
  config%do_lw=.false.
  config%i_gas_model_sw=IGasModelECCKD
  config%i_gas_model_lw=IGasModelECCKD
  config%n_g_lw=0
  call config%gas_optics_sw%read(trim(filename),0)
  config%n_g_sw=config%gas_optics_sw%ng
  if (.not. config%gas_optics_sw%is_sw .or. config%n_g_sw < 1) error stop 'unexpected SW coefficients'
  if (allocated(config%gas_optics_sw%norm_amplitude_solar_irradiance)) error stop 'fixture unexpectedly has amplitude'
  call thermo%allocate(ncol,nlev)
  do lev=1,nlev+1
    do col=1,ncol
      thermo%pressure_hl(col,lev)=real(3000+10000*(lev-1)+10*col,jprb)
      thermo%temperature_hl(col,lev)=real(205+5*lev,jprb)+0.125_jprb*real(col,jprb)
    end do
  end do
  call gas%allocate(ncol,nlev)
  gas%mixing_ratio=1.0e-10_jprb
  gas%mixing_ratio(:,:,ICO2)=4.2e-4_jprb
  gas%mixing_ratio(:,:,IO3)=4.0e-6_jprb
  gas%mixing_ratio(:,:,IN2O)=3.3e-7_jprb
  gas%mixing_ratio(:,:,ICO)=1.0e-7_jprb
  gas%mixing_ratio(:,:,ICH4)=1.8e-6_jprb
  gas%mixing_ratio(:,:,IO2)=0.2095_jprb
  do lev=1,nlev
    do col=1,ncol
      gas%mixing_ratio(col,lev,IH2O)=2.0e-4_jprb+1.0e-4_jprb*real(lev,jprb)+1.0e-6_jprb*real(col,jprb)
    end do
  end do
  ! Put H2O last: the native assert_units routine reports the last checked
  ! status, so the scaling case must not be masked by a later unscaled gas.
  gas%ntype=NMaxGases
  do jgas=1,NMaxGases-1
    gas%icode(jgas)=jgas+1
  end do
  gas%icode(NMaxGases)=IH2O
  gas%is_present=.true.
  gas%iunits=IVolumeMixingRatio
  gas%scale_factor=1.0_jprb
  allocate(odlw(0,nlev,first:last),h_od(config%n_g_sw,nlev,ncol),d_od(config%n_g_sw,nlev,ncol), &
       & saved_od(config%n_g_sw,nlev,ncol),h_ssa(config%n_g_sw,nlev,ncol), &
       & d_ssa(config%n_g_sw,nlev,ncol),saved_ssa(config%n_g_sw,nlev,ncol), &
       & h_sw(config%n_g_sw,ncol),d_sw(config%n_g_sw,ncol),saved_sw(config%n_g_sw,ncol))
  temperature_a=thermo%temperature_hl
  pressure_a=thermo%pressure_hl
  water_a=gas%mixing_ratio(:,:,IH2O)
  scaling_a=gas%scale_factor
  solar_a=single%solar_irradiance
  call enter_ecckd_model_acc(config%gas_optics_sw)
  if (trim(mode) == 'missing-present') then
    single%spectral_solar_cycle_multiplier=0.5_jprb
    print '(a)', 'EXPECT_MISSING_SOLAR_AMPLITUDE'
    call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
         & d_od(:,:,first:last),d_ssa(:,:,first:last),incoming_sw=d_sw(:,first:last))
    error stop 'missing solar amplitude unexpectedly accepted'
  end if

  do icase=1,ncase
    do ipass=1,3
      call reset_inputs()
      if (ipass == 2) then
        select case(icase)
        case(1)
          thermo%temperature_hl(first:last,:)=temperature_a(first:last,:)+5.0_jprb
        case(2)
          gas%mixing_ratio(first:last,:,IH2O)=1.5_jprb*water_a(first:last,:)
        case(3)
          thermo%pressure_hl(first:last,:)=1.05_jprb*pressure_a(first:last,:)
        case(4)
          gas%scale_factor(IH2O)=0.7_jprb
        case(5)
          single%solar_irradiance=1.05_jprb*solar_a
        end select
      end if
      changed(1)=any(thermo%temperature_hl /= temperature_a)
      changed(2)=any(gas%mixing_ratio(:,:,IH2O) /= water_a)
      changed(3)=any(thermo%pressure_hl /= pressure_a)
      changed(4)=any(gas%scale_factor /= scaling_a)
      changed(5)=single%solar_irradiance /= solar_a
      do jgas=1,ncase
        if (changed(jgas) .neqv. (ipass == 2 .and. jgas == icase)) error stop 'inputs were not varied independently'
      end do
      if (any(thermo%pressure_hl(:,1:nlev) >= thermo%pressure_hl(:,2:nlev+1)) .or. &
           & any(thermo%pressure_hl <= 0.0_jprb)) error stop 'pressure fixture is not physically ordered'
      call gas%assert_units(IVolumeMixingRatio,scale_factor=1.0_jprb,istatus=is_volume_mixing_ratio)
      if (is_volume_mixing_ratio .eqv. (ipass == 2 .and. icase == 4)) &
           & error stop 'scaling decision was not exercised'
      call calculate_present()
      if (ipass == 1) then
        saved_od=d_od
        saved_ssa=d_ssa
        saved_sw=d_sw
      else if (ipass == 2) then
        ! This is an intentional stale-result control, not an illegal device
        ! mapping: compare saved A with the independently calculated host B.
        if (icase == 5) then
          call require_stale(reshape(h_sw,[config%n_g_sw,1,ncol]), &
               & reshape(saved_sw,[config%n_g_sw,1,ncol]),case_name(icase))
          if (.not. identical_bits(d_od,saved_od) .or. .not. identical_bits(d_ssa,saved_ssa)) &
               & error stop 'solar irradiance changed gas optics'
        else
          call require_stale(h_od,saved_od,case_name(icase))
          if (.not. identical_bits(reshape(d_sw,[config%n_g_sw,1,ncol]), &
               & reshape(saved_sw,[config%n_g_sw,1,ncol]))) error stop 'atmospheric input changed solar spectrum'
        end if
      else
        if (.not. identical_bits(d_od,saved_od) .or. .not. identical_bits(d_ssa,saved_ssa) .or. &
             & .not. identical_bits(reshape(d_sw,[config%n_g_sw,1,ncol]), &
             & reshape(saved_sw,[config%n_g_sw,1,ncol]))) error stop 'input A was not restored exactly'
      end if
      print '(a,1x,a,1x,i0)', 'REFRESH_PASS',trim(case_name(icase)),ipass
    end do
  end do

  ! A nonzero cycle multiplier is irrelevant when the optional output is
  ! absent. The native path also omits its table call in this configuration.
  call reset_inputs()
  single%spectral_solar_cycle_multiplier=0.5_jprb
  call calculate_absent('missing-amplitude')
  print '(a)', 'PASS absent incoming SW with nonzero cycle and missing amplitude'
  call exit_ecckd_model_acc(config%gas_optics_sw)

  ! Allocate the synthetic amplitude before mapping: changing coefficient
  ! allocations while a model is mapped is outside the ownership contract.
  allocate(config%gas_optics_sw%norm_amplitude_solar_irradiance(config%n_g_sw))
  weighted_center=0.0_jprb
  do jgas=1,config%n_g_sw
    weighted_center=weighted_center+real(jgas,jprb)*config%gas_optics_sw%norm_solar_irradiance(jgas)
  end do
  do jgas=1,config%n_g_sw
    config%gas_optics_sw%norm_amplitude_solar_irradiance(jgas)= &
         & 0.1_jprb*config%gas_optics_sw%norm_solar_irradiance(jgas) &
         & *(real(jgas,jprb)-weighted_center)/real(config%n_g_sw,jprb)
  end do
  if (.not. any(config%gas_optics_sw%norm_amplitude_solar_irradiance /= 0.0_jprb)) &
       & error stop 'cycle amplitude fixture is zero'
  if (abs(sum(config%gas_optics_sw%norm_amplitude_solar_irradiance)) > &
       & 32.0_jprb*epsilon(1.0_jprb)*real(config%n_g_sw,jprb) &
       & *maxval(abs(config%gas_optics_sw%norm_amplitude_solar_irradiance))) &
       & error stop 'cycle amplitude fixture does not sum to zero'
  if (any(config%gas_optics_sw%norm_solar_irradiance + &
       & 0.5_jprb*config%gas_optics_sw%norm_amplitude_solar_irradiance < 0.0_jprb)) &
       & error stop 'cycle fixture has negative solar irradiance'
  call enter_ecckd_model_acc(config%gas_optics_sw)
  do ipass=1,3
    single%spectral_solar_cycle_multiplier=0.0_jprb
    if (ipass == 2) single%spectral_solar_cycle_multiplier=0.5_jprb
    if (any(thermo%temperature_hl /= temperature_a) .or. any(thermo%pressure_hl /= pressure_a) .or. &
         & any(gas%mixing_ratio(:,:,IH2O) /= water_a) .or. any(gas%scale_factor /= scaling_a) .or. &
         & single%solar_irradiance /= solar_a) error stop 'cycle test changed another input'
    call calculate_present()
    if (ipass == 1) then
      saved_od=d_od
      saved_ssa=d_ssa
      saved_sw=d_sw
    else if (ipass == 2) then
      call require_stale(reshape(h_sw,[config%n_g_sw,1,ncol]), &
           & reshape(saved_sw,[config%n_g_sw,1,ncol]),'cycle multiplier')
      if (.not. identical_bits(d_od,saved_od) .or. .not. identical_bits(d_ssa,saved_ssa)) &
           & error stop 'cycle multiplier changed gas optics'
      call calculate_absent('present-amplitude')
      if (.not. identical_bits(d_od,saved_od) .or. .not. identical_bits(d_ssa,saved_ssa)) &
           & error stop 'omitted solar changed nonzero-cycle optics'
    else
      if (.not. identical_bits(d_od,saved_od) .or. .not. identical_bits(d_ssa,saved_ssa) .or. &
           & .not. identical_bits(reshape(d_sw,[config%n_g_sw,1,ncol]), &
           &                       reshape(saved_sw,[config%n_g_sw,1,ncol]))) &
           & error stop 'cycle multiplier A was not restored exactly'
    end if
    print '(a,1x,i0)', 'CYCLE_PASS',ipass
  end do
  call exit_ecckd_model_acc(config%gas_optics_sw)
  print '(a)', 'PASS present and absent incoming SW with nonzero cycle and synthetic amplitude'
  print '(a)', 'PASS independent ecCKD SW input refresh'
contains
  subroutine reset_inputs()
    thermo%temperature_hl=temperature_a
    thermo%pressure_hl=pressure_a
    gas%mixing_ratio(:,:,IH2O)=water_a
    gas%scale_factor=scaling_a
    single%solar_irradiance=solar_a
    single%spectral_solar_cycle_multiplier=0.0_jprb
  end subroutine reset_inputs
  subroutine calculate_present()
    h_od=sentinel; d_od=sentinel; h_ssa=sentinel; d_ssa=sentinel; h_sw=sentinel; d_sw=sentinel
    call gas_optics(ncol,nlev,first,last,config,single,thermo,gas,odlw,h_od(:,:,first:last), &
         & h_ssa(:,:,first:last),incoming_sw=h_sw(:,first:last))
    call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
         & d_od(:,:,first:last),d_ssa(:,:,first:last),incoming_sw=d_sw(:,first:last))
    call require_match(h_od,d_od,'optical depth')
    call require_match(h_ssa,d_ssa,'single scattering albedo')
    call require_match(reshape(h_sw,[config%n_g_sw,1,ncol]),reshape(d_sw,[config%n_g_sw,1,ncol]),'solar')
  end subroutine calculate_present
  subroutine calculate_absent(label)
    character(len=*), intent(in) :: label
    h_od=sentinel; d_od=sentinel; h_ssa=sentinel; d_ssa=sentinel
    call gas_optics(ncol,nlev,first,last,config,single,thermo,gas,odlw, &
         & h_od(:,:,first:last),h_ssa(:,:,first:last))
    call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
         & d_od(:,:,first:last),d_ssa(:,:,first:last))
    call require_match(h_od,d_od,trim(label)//' optical depth')
    call require_match(h_ssa,d_ssa,trim(label)//' SSA')
  end subroutine calculate_absent
  integer function field_status(ref,actual,err,scale) result(status)
    real(jprb), intent(in) :: ref(:,:,:),actual(:,:,:)
    real(jprb), intent(out) :: err,scale
    status=0
    err=0.0_jprb; scale=0.0_jprb
    if (any(shape(ref) /= shape(actual)) .or. size(ref,3) /= ncol) then
      status=4
      return
    end if
    if (.not. all(ieee_is_finite(ref)) .or. .not. all(ieee_is_finite(actual))) then
      status=1
      return
    end if
    if (any(ref(:,:,1:first-1)/=sentinel) .or. any(ref(:,:,last+1:ncol)/=sentinel) .or. &
         & any(actual(:,:,1:first-1)/=sentinel) .or. any(actual(:,:,last+1:ncol)/=sentinel)) then
      status=2
      return
    end if
    err=maxval(abs(actual(:,:,first:last)-ref(:,:,first:last)))
    scale=max(scale_floor,maxval(abs(ref(:,:,first:last))))
    if (.not. ieee_is_finite(err) .or. .not. ieee_is_finite(scale)) then
      status=1
    else if (err > 100.0_jprb*epsilon(1.0_jprb)*scale) then
      status=3
    end if
  end function field_status
  subroutine require_match(ref,actual,label)
    real(jprb), intent(in) :: ref(:,:,:),actual(:,:,:)
    character(len=*), intent(in) :: label
    real(jprb) :: err,scale
    integer :: status
    status=field_status(ref,actual,err,scale)
    if (status /= 0) then
      print *, trim(label),' mismatch status',status
      error stop 1
    end if
    print *, 'MATCH ',trim(label),' max_abs=',err,' active_relative=',err/scale
  end subroutine require_match
  subroutine require_stale(ref,actual,label)
    real(jprb), intent(in) :: ref(:,:,:),actual(:,:,:)
    character(len=*), intent(in) :: label
    real(jprb) :: err,scale
    integer :: status
    status=field_status(ref,actual,err,scale)
    if (status /= 3) then
      print *, trim(label),' stale control status',status
      error stop 'stale result was not rejected numerically'
    end if
    print *, 'STALE_REJECTED ',trim(label),' max_abs=',err,' active_relative=',err/scale
  end subroutine require_stale
  logical function identical_bits(left,right)
    real(jprb), intent(in) :: left(:,:,:),right(:,:,:)
    integer :: nbytes
    if (any(shape(left) /= shape(right))) then
      identical_bits=.false.
      return
    end if
    nbytes=size(left)*storage_size(left(1,1,1))/8
    identical_bits=all(transfer(left,[0_int8],nbytes) == transfer(right,[0_int8],nbytes))
  end function identical_bits
  subroutine metrics_controls()
    real(jprb) :: ref(2,2,ncol),actual(2,2,ncol),err,scale
    ref=sentinel
    ref(:,:,first:last)=1.0_jprb
    actual=ref
    if (field_status(ref,actual,err,scale) /= 0) error stop 'valid control rejected'
    actual(1,1,first)=2.0_jprb
    if (field_status(ref,actual,err,scale) /= 3) error stop 'stale numerical control accepted'
    actual=ref
    actual(1,1,first)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (field_status(ref,actual,err,scale) /= 1) error stop 'active NaN accepted'
    actual=ref
    actual(1,1,1)=0.0_jprb
    if (field_status(ref,actual,err,scale) /= 2) error stop 'inactive corruption accepted'
    actual=ref
    actual(1,1,1)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (field_status(ref,actual,err,scale) /= 1) error stop 'inactive NaN accepted'
    print '(a)', 'REFRESH_CPU_CONTROLS_PASSED'
  end subroutine metrics_controls
end program private_ecckd_sw_refresh
