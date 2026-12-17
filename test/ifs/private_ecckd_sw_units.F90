! Real-coefficient mixed gas unit/order comparisons for the private SW entry.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
program private_ecckd_sw_units
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use, intrinsic :: iso_fortran_env, only : int8
  use openacc, only : acc_init, acc_get_num_devices, acc_device_nvidia, acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_config, only : config_type, IGasModelECCKD
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_single_level, only : single_level_type
  use radiation_gas, only : gas_type, IVolumeMixingRatio, IMassMixingRatio
  use radiation_gas_constants, only : IH2O, ICO2, IO3, IN2O, ICO, ICH4, IO2, NMaxGases, AirMolarMass, GasMolarMass
  use radiation_ecckd_interface, only : gas_optics
  use radiation_ecckd_mapping_acc, only : enter_ecckd_model_acc, exit_ecckd_model_acc
  use radiation_ecckd_sw_host_acc, only : gas_optics_sw_host_acc
  implicit none
  integer, parameter :: ncol=67,nlev=9,first=5,last=60
  real(jprb), parameter :: sentinel=-999.0_jprb, scale_floor=1.0e-12_jprb
  type(config_type) :: config
  type(thermodynamics_type) :: thermo
  type(single_level_type) :: single
  type(gas_type) :: gas
  real(jprb) :: physical(ncol,nlev,NMaxGases),scaling(NMaxGases)
  real(jprb), allocatable :: odlw(:,:,:),h_od(:,:,:),d_od(:,:,:),h_absent(:,:,:),d_absent(:,:,:)
  real(jprb), allocatable :: h_ssa(:,:,:),d_ssa(:,:,:),h_absent_ssa(:,:,:),d_absent_ssa(:,:,:)
  real(jprb), allocatable :: h_sw(:,:),d_sw(:,:),normal_h(:,:,:),normal_d(:,:,:),normal_sw(:,:)
  real(jprb), allocatable :: normal_hssa(:,:,:),normal_dssa(:,:,:)
  real(jprb), allocatable :: order_h(:,:,:),order_d(:,:,:),order_hssa(:,:,:),order_dssa(:,:,:),order_sw(:,:)
  real(jprb) :: err,scale
  character(len=1024) :: filename
  integer :: lev,col,jgas,irepresentation,iorder,on_host,status
  logical :: is_volume

  if (command_argument_count() /= 1) error stop 'expected SW coefficient file or controls'
  call get_command_argument(1,filename)
  if (trim(filename) == 'controls') then
    call metrics_controls()
    stop 0
  end if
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
  call thermo%allocate(ncol,nlev)
  do lev=1,nlev+1
    do col=1,ncol
      thermo%pressure_hl(col,lev)=real(3000+10000*(lev-1)+10*col,jprb)
      thermo%temperature_hl(col,lev)=real(205+5*lev,jprb)+0.125_jprb*real(col,jprb)
    end do
  end do
  call gas%allocate(ncol,nlev)
  physical=1.0e-10_jprb
  physical(:,:,ICO2)=4.2e-4_jprb
  physical(:,:,IO3)=4.0e-6_jprb
  physical(:,:,IN2O)=3.3e-7_jprb
  physical(:,:,ICO)=1.0e-7_jprb
  physical(:,:,ICH4)=1.8e-6_jprb
  physical(:,:,IO2)=0.2095_jprb
  do lev=1,nlev
    do col=1,ncol
      ! Construct the normalized field from exactly represented integer ppmv.
      physical(col,lev,IH2O)=real(300+50*lev+col,jprb)*1.0e-6_jprb
    end do
  end do
  gas%ntype=NMaxGases
  gas%is_present=.true.
  allocate(odlw(0,nlev,first:last),h_od(config%n_g_sw,nlev,ncol),d_od(config%n_g_sw,nlev,ncol), &
       & h_absent(config%n_g_sw,nlev,ncol),d_absent(config%n_g_sw,nlev,ncol), &
       & h_ssa(config%n_g_sw,nlev,ncol),d_ssa(config%n_g_sw,nlev,ncol), &
       & h_absent_ssa(config%n_g_sw,nlev,ncol),d_absent_ssa(config%n_g_sw,nlev,ncol), &
       & h_sw(config%n_g_sw,ncol),d_sw(config%n_g_sw,ncol), &
       & normal_h(config%n_g_sw,nlev,ncol),normal_d(config%n_g_sw,nlev,ncol), &
       & normal_hssa(config%n_g_sw,nlev,ncol),normal_dssa(config%n_g_sw,nlev,ncol), &
       & normal_sw(config%n_g_sw,ncol),order_h(config%n_g_sw,nlev,ncol), &
       & order_d(config%n_g_sw,nlev,ncol),order_hssa(config%n_g_sw,nlev,ncol), &
       & order_dssa(config%n_g_sw,nlev,ncol),order_sw(config%n_g_sw,ncol))
  call enter_ecckd_model_acc(config%gas_optics_sw)
  do irepresentation=0,2
    do iorder=1,3
      call set_representation(irepresentation,iorder)
      call gas%assert_units(IVolumeMixingRatio,scale_factor=1.0_jprb,istatus=is_volume)
      if (is_volume .neqv. (irepresentation == 0)) error stop 'aggregate gas-unit status incorrect'
      call gas%get_scaling(IVolumeMixingRatio,scaling)
      do jgas=1,NMaxGases
        err=maxval(abs(gas%mixing_ratio(:,:,jgas)*scaling(jgas)-physical(:,:,jgas)))
        scale=max(1.0e-20_jprb,maxval(abs(physical(:,:,jgas))))
        if (err > 8.0_jprb*epsilon(1.0_jprb)*scale) error stop 'physical gas representation mismatch'
      end do
      call evaluate()
      if (irepresentation == 0 .and. iorder == 1) then
        normal_h=h_od
        normal_d=d_od
        normal_hssa=h_ssa
        normal_dssa=d_ssa
        normal_sw=d_sw
      else
        call require_match(normal_h,h_od,'normalized/native')
        call require_match(normal_d,d_od,'normalized/device')
        call require_match(normal_hssa,h_ssa,'normalized/native SSA')
        call require_match(normal_dssa,d_ssa,'normalized/device SSA')
        if (.not. identical_bits(reshape(normal_sw,[config%n_g_sw,1,ncol]), &
             & reshape(d_sw,[config%n_g_sw,1,ncol]))) error stop 'gas representation changed incoming SW'
      end if
      if (iorder == 1) then
        order_h=h_od; order_d=d_od; order_hssa=h_ssa; order_dssa=d_ssa; order_sw=d_sw
      else
        if (.not. identical_bits(order_h,h_od) .or. .not. identical_bits(order_d,d_od) .or. &
             & .not. identical_bits(order_hssa,h_ssa) .or. .not. identical_bits(order_dssa,d_ssa) .or. &
             & .not. identical_bits(reshape(order_sw,[config%n_g_sw,1,ncol]), &
             &                       reshape(d_sw,[config%n_g_sw,1,ncol]))) &
             & error stop 'gas ordering changed output bits'
        print *, 'PASS exact first/last/first order',irepresentation,iorder
      end if
      print *, 'PASS equivalent representation/order',irepresentation,iorder
    end do
  end do
  ! Normalized A was saved before either alternative representation. Revisit
  ! mixed-unit B and then normalized A while retaining the same model mapping.
  call set_representation(2,1)
  call evaluate()
  call require_match(normal_h,h_od,'ABA mixed/native')
  call require_match(normal_d,d_od,'ABA mixed/device')
  call set_representation(0,1)
  call evaluate()
  if (.not. identical_bits(normal_h,h_od) .or. .not. identical_bits(normal_d,d_od) .or. &
       & .not. identical_bits(normal_hssa,h_ssa) .or. .not. identical_bits(normal_dssa,d_ssa) .or. &
       & .not. identical_bits(reshape(normal_sw,[config%n_g_sw,1,ncol]), &
       &                       reshape(d_sw,[config%n_g_sw,1,ncol]))) &
       & error stop 'normalized representation A was not restored exactly'
  print '(a)', 'PASS normalized/mixed/normalized A-B-A'
  ! A deliberately different, still plausible physical profile: the raw H2O
  ! field is unchanged but its scaling is halved, and H2O is listed first.
  ! If a later matching gas masks the status, this comparison would pass
  ! incorrectly and the negative control would reject it.
  call set_representation(0,1)
  gas%scale_factor(IH2O)=0.5_jprb
  call gas%assert_units(IVolumeMixingRatio,scale_factor=1.0_jprb,istatus=is_volume)
  if (is_volume) error stop 'first-gas scaling mismatch was masked'
  call evaluate()
  status=field_status(normal_h,h_od,err,scale)
  if (status /= 3) error stop 'deliberately different water profile was accepted'
  print *, 'PASS physically different water negative, active_relative=',err/scale
  call exit_ecckd_model_acc(config%gas_optics_sw)
  print '(a)', 'PASS private ecCKD mixed gas units and orderings'
contains
  subroutine set_representation(which,order)
    integer, intent(in) :: which,order
    gas%mixing_ratio=physical
    gas%iunits=IVolumeMixingRatio
    gas%scale_factor=1.0_jprb
    if (which >= 1) then
      gas%scale_factor(IH2O)=1.0e-6_jprb
      do lev=1,nlev
        do col=1,ncol
          gas%mixing_ratio(col,lev,IH2O)=real(300+50*lev+col,jprb)
        end do
      end do
    end if
    if (which == 2) then
      ! CO2 is stored as g/kg (mass mixing ratio with 1e-3 scale),
      ! while O2 is stored in percent and H2O is stored in ppmv.
      gas%iunits(ICO2)=IMassMixingRatio
      gas%scale_factor(ICO2)=1.0e-3_jprb
      gas%mixing_ratio(:,:,ICO2)=physical(:,:,ICO2) / &
           & (gas%scale_factor(ICO2)*AirMolarMass/GasMolarMass(ICO2))
      gas%scale_factor(IO2)=0.01_jprb
      gas%mixing_ratio(:,:,IO2)=physical(:,:,IO2)/gas%scale_factor(IO2)
    end if
    if (order == 1 .or. order == 3) then
      do jgas=1,NMaxGases
        gas%icode(jgas)=jgas
      end do
    else
      do jgas=1,NMaxGases-1
        gas%icode(jgas)=jgas+1
      end do
      gas%icode(NMaxGases)=IH2O
    end if
  end subroutine set_representation
  subroutine evaluate()
    h_od=sentinel; d_od=sentinel; h_absent=sentinel; d_absent=sentinel
    h_ssa=sentinel; d_ssa=sentinel; h_absent_ssa=sentinel; d_absent_ssa=sentinel
    h_sw=sentinel; d_sw=sentinel
    call gas_optics(ncol,nlev,first,last,config,single,thermo,gas,odlw,h_od(:,:,first:last), &
         & h_ssa(:,:,first:last),incoming_sw=h_sw(:,first:last))
    call gas_optics(ncol,nlev,first,last,config,single,thermo,gas,odlw, &
         & h_absent(:,:,first:last),h_absent_ssa(:,:,first:last))
    call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
         & d_od(:,:,first:last),d_ssa(:,:,first:last),incoming_sw=d_sw(:,first:last))
    call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
         & d_absent(:,:,first:last),d_absent_ssa(:,:,first:last))
    call require_match(h_od,d_od,'native/device OD')
    call require_match(h_ssa,d_ssa,'native/device SSA')
    call require_match(reshape(h_sw,[config%n_g_sw,1,ncol]),reshape(d_sw,[config%n_g_sw,1,ncol]),'native/device solar')
    if (.not. identical_bits(h_od,h_absent) .or. .not. identical_bits(h_ssa,h_absent_ssa) .or. &
         & .not. identical_bits(d_od,d_absent) .or. .not. identical_bits(d_ssa,d_absent_ssa)) &
         & error stop 'optional incoming SW changed optical outputs or inactive padding'
  end subroutine evaluate
  integer function field_status(ref,actual,maxerr,maxscale) result(code)
    real(jprb), intent(in) :: ref(:,:,:),actual(:,:,:)
    real(jprb), intent(out) :: maxerr,maxscale
    code=0
    maxerr=0.0_jprb; maxscale=0.0_jprb
    if (any(shape(ref) /= shape(actual)) .or. size(ref,3) /= ncol) then
      code=4
      return
    end if
    if (.not. all(ieee_is_finite(ref)) .or. .not. all(ieee_is_finite(actual))) then
      code=1
      return
    end if
    if (any(ref(:,:,1:first-1)/=sentinel) .or. any(ref(:,:,last+1:ncol)/=sentinel) .or. &
         & any(actual(:,:,1:first-1)/=sentinel) .or. any(actual(:,:,last+1:ncol)/=sentinel)) then
      code=2
      return
    end if
    maxerr=maxval(abs(actual(:,:,first:last)-ref(:,:,first:last)))
    maxscale=max(scale_floor,maxval(abs(ref(:,:,first:last))))
    if (.not. ieee_is_finite(maxerr) .or. .not. ieee_is_finite(maxscale)) then
      code=1
    else if (maxerr > 100.0_jprb*epsilon(1.0_jprb)*maxscale) then
      code=3
    end if
  end function field_status
  subroutine require_match(ref,actual,label)
    real(jprb), intent(in) :: ref(:,:,:),actual(:,:,:)
    character(len=*), intent(in) :: label
    real(jprb) :: maxerr,maxscale
    integer :: code
    code=field_status(ref,actual,maxerr,maxscale)
    if (code /= 0) then
      print *, trim(label),' mismatch status',code,' abs',maxerr,' scale',maxscale
      error stop 1
    end if
    print *, 'UNITS_MATCH ',trim(label),' max_abs=',maxerr,' active_relative=',maxerr/maxscale
  end subroutine require_match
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
    real(jprb) :: ref(2,2,ncol),actual(2,2,ncol),maxerr,maxscale
    ref=sentinel; ref(:,:,first:last)=1.0_jprb; actual=ref
    if (field_status(ref,actual,maxerr,maxscale) /= 0) error stop 'valid control rejected'
    actual(1,1,first)=2.0_jprb
    if (field_status(ref,actual,maxerr,maxscale) /= 3) error stop 'numeric corruption accepted'
    actual=ref; actual(1,1,first)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (field_status(ref,actual,maxerr,maxscale) /= 1) error stop 'active NaN accepted'
    actual=ref; actual(1,1,1)=0.0_jprb
    if (field_status(ref,actual,maxerr,maxscale) /= 2) error stop 'inactive corruption accepted'
    actual=ref; actual(1,1,1)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (field_status(ref,actual,maxerr,maxscale) /= 1) error stop 'inactive NaN accepted'
    print '(a)', 'UNITS_CPU_CONTROLS_PASSED'
  end subroutine metrics_controls
end program private_ecckd_sw_units
