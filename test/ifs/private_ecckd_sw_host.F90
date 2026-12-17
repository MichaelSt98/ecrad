! Real-coefficient host-orchestrated ecCKD SW interface test.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
program private_ecckd_sw_host
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use, intrinsic :: iso_fortran_env, only : int8
  use openacc, only : acc_init, acc_get_num_devices, acc_device_nvidia, acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_config, only : config_type, IGasModelECCKD, IGasModelIFSRRTMG
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_single_level, only : single_level_type
  use radiation_gas, only : gas_type, IVolumeMixingRatio
  use radiation_gas_constants, only : IH2O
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
  real(jprb), allocatable :: odlw(:,:,:),h_od(:,:,:),d_od(:,:,:),a_od(:,:,:),saved_od(:,:,:)
  real(jprb), allocatable :: h_ssa(:,:,:),d_ssa(:,:,:),a_ssa(:,:,:),saved_ssa(:,:,:)
  real(jprb), allocatable :: h_sw(:,:),d_sw(:,:),saved_sw(:,:)
  real(jprb) :: temperature_a(ncol,nlev+1), water_a(ncol,nlev)
  character(len=1024) :: filename,mode
  character(len=64) :: snapshot
  integer :: lev,col,iscale,ipass,on_host,unit

  if (command_argument_count() < 1 .or. command_argument_count() > 2) error stop 'expected SW file and optional mode'
  call get_command_argument(1,filename)
  mode='device'
  if (command_argument_count() == 2) call get_command_argument(2,mode)
  config%do_sw=.true.
  config%do_lw=.false.
  config%i_gas_model_sw=IGasModelECCKD
  config%i_gas_model_lw=IGasModelECCKD
  config%n_g_lw=0
  call config%gas_optics_sw%read(trim(filename),0)
  config%n_g_sw=config%gas_optics_sw%ng
  if (.not. config%gas_optics_sw%is_sw .or. config%n_g_sw < 1) error stop 'unexpected coefficient fixture'
  call thermo%allocate(ncol,nlev)
  do lev=1,nlev+1
    do col=1,ncol
      thermo%pressure_hl(col,lev)=real(5000+18000*lev+100*col,jprb)
      thermo%temperature_hl(col,lev)=real(195+8*lev,jprb)+0.125_jprb*real(col,jprb)
    end do
  end do
  call gas%allocate(ncol,nlev)
  gas%mixing_ratio=1.0e-5_jprb
  do col=1,ncol
    gas%mixing_ratio(col,:,:)=gas%mixing_ratio(col,:,:)*(1.0_jprb+0.01_jprb*real(col,jprb))
  end do
  gas%ntype=1
  gas%icode(1)=IH2O
  gas%is_present(IH2O)=.true.
  gas%iunits(IH2O)=IVolumeMixingRatio
  gas%scale_factor=1.0_jprb
  allocate(odlw(0,nlev,first:last),h_od(config%n_g_sw,nlev,ncol),d_od(config%n_g_sw,nlev,ncol), &
       & a_od(config%n_g_sw,nlev,ncol),saved_od(config%n_g_sw,nlev,ncol), &
       & h_ssa(config%n_g_sw,nlev,ncol),d_ssa(config%n_g_sw,nlev,ncol), &
       & a_ssa(config%n_g_sw,nlev,ncol),saved_ssa(config%n_g_sw,nlev,ncol), &
       & h_sw(config%n_g_sw,ncol),d_sw(config%n_g_sw,ncol),saved_sw(config%n_g_sw,ncol))
  select case(trim(mode))
  case('reject-mixed-sw')
    config%i_gas_model_sw=IGasModelIFSRRTMG
  case('reject-mixed-lw')
    config%i_gas_model_lw=IGasModelIFSRRTMG
  case('reject-lw')
    config%do_lw=.true.
  case('reject-disabled-sw')
    config%do_sw=.false.
  case('reject-no-gpu','device')
  case default
    error stop 'unknown test mode'
  end select
  if (trim(mode) /= 'device') then
    ! No coefficients are mapped; the guard must stop before any device data.
    call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
         & d_od(:,:,first:last),d_ssa(:,:,first:last))
    error stop 'unsupported configuration unexpectedly returned'
  end if
  if (acc_get_num_devices(acc_device_nvidia) < 1) error stop 'test requires NVIDIA GPU'
  call acc_init(acc_device_nvidia)
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'unexpected host execution'
  temperature_a=thermo%temperature_hl
  water_a=gas%mixing_ratio(:,:,IH2O)
  call enter_ecckd_model_acc(config%gas_optics_sw)
  do iscale=1,2
    gas%scale_factor=1.0_jprb
    if (iscale == 2) gas%scale_factor(IH2O)=0.9_jprb
    do ipass=1,3
      thermo%temperature_hl=temperature_a
      gas%mixing_ratio(:,:,IH2O)=water_a
      if (ipass == 2) then
        thermo%temperature_hl(first:last,:)=temperature_a(first:last,:)+2.5_jprb
        gas%mixing_ratio(first:last,:,IH2O)=1.1_jprb*water_a(first:last,:)
      end if
      h_od=sentinel; d_od=sentinel; a_od=sentinel
      h_ssa=sentinel; d_ssa=sentinel; a_ssa=sentinel
      h_sw=sentinel; d_sw=sentinel
      call gas_optics(ncol,nlev,first,last,config,single,thermo,gas,odlw,h_od(:,:,first:last), &
           & h_ssa(:,:,first:last),incoming_sw=h_sw(:,first:last))
      call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
           & d_od(:,:,first:last),d_ssa(:,:,first:last),incoming_sw=d_sw(:,first:last))
      call gas_optics_sw_host_acc(ncol,nlev,first,last,config,single,thermo,gas, &
           & a_od(:,:,first:last),a_ssa(:,:,first:last))
      call check_field(h_od,d_od,'optical depth')
      call check_field(h_ssa,d_ssa,'single scattering albedo')
      call check_field(reshape(h_sw,[config%n_g_sw,1,ncol]),reshape(d_sw,[config%n_g_sw,1,ncol]),'solar')
      if (.not. identical_bits(d_od,a_od) .or. .not. identical_bits(d_ssa,a_ssa)) &
           & error stop 'absent solar changed optics or inactive padding'
      if (ipass == 1) then
        saved_od=d_od
        saved_ssa=d_ssa
        saved_sw=d_sw
        write(snapshot,'("sw-host-scale",i1,".bin")') iscale
        open(newunit=unit,file=trim(snapshot),access='stream',form='unformatted',status='replace')
        write(unit) d_od,d_ssa,d_sw
        close(unit)
      else if (ipass == 2) then
        if (identical_bits(d_od,saved_od)) error stop 'input B did not change optical depth'
      else
        if (.not. identical_bits(d_od,saved_od) .or. .not. identical_bits(d_ssa,saved_ssa) .or. &
             & .not. identical_bits(reshape(d_sw,[config%n_g_sw,1,ncol]), &
             &                       reshape(saved_sw,[config%n_g_sw,1,ncol]))) &
             & error stop 'input A was not restored exactly'
      end if
      print *, 'SW interface scale/pass',iscale,ipass,'passed'
    end do
  end do
  call exit_ecckd_model_acc(config%gas_optics_sw)
  print *, 'PASS private ecCKD SW host interface'
contains
  subroutine check_field(ref,actual,label)
    real(jprb), intent(in) :: ref(:,:,:),actual(:,:,:)
    character(len=*), intent(in) :: label
    real(jprb) :: err,scale
    if (.not. all(ieee_is_finite(ref)) .or. .not. all(ieee_is_finite(actual))) error stop 'nonfinite field'
    if (any(ref(:,:,1:first-1)/=sentinel) .or. any(ref(:,:,last+1:ncol)/=sentinel) .or. &
         & any(actual(:,:,1:first-1)/=sentinel) .or. any(actual(:,:,last+1:ncol)/=sentinel)) &
         & error stop 'inactive field changed'
    err=maxval(abs(actual(:,:,first:last)-ref(:,:,first:last)))
    scale=max(scale_floor,maxval(abs(ref(:,:,first:last))))
    print *, trim(label),' max_abs=',err,' active_relative=',err/scale
    if (err > 100.0_jprb*epsilon(1.0_jprb)*scale) error stop 'active comparison failed'
  end subroutine check_field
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
end program private_ecckd_sw_host
