! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Run a native-CPU radiation calculation using the same inputs in a CPU build
! and in an accelerator build with the experimental CPU path.
program cpu_radiation_flow
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_gas, only : gas_type, nmaxgases
  use radiation_cloud, only : cloud_type
  use radiation_aerosol, only : aerosol_type
  use radiation_flux, only : flux_type
#if defined(OMPGPU) || defined(ACCGPU)
  use radiation_interface_cpu, only : setup_radiation, set_gas_units, radiation
#else
  use radiation_interface, only : setup_radiation, set_gas_units, radiation
#endif
  use ecrad_driver_config, only : driver_config_type
  use ecrad_driver_read_input, only : read_input
  use easy_netcdf, only : netcdf_file
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none

  type(config_type) :: config
  type(driver_config_type) :: driver_config
  type(single_level_type) :: surface
  type(thermodynamics_type) :: thermo
  type(gas_type) :: gas
  type(cloud_type) :: cloud
  type(aerosol_type) :: aerosol
  type(flux_type) :: flux
  type(netcdf_file) :: file
  real(jprb), allocatable :: lw_up(:,:),lw_dn(:,:),sw_up(:,:),sw_dn(:,:)
  character(len=512) :: namelist_file,input_file,output_file
  integer :: ncol,nlev,first,last,jgas,unit

  call get_command_argument(1,namelist_file)
  call get_command_argument(2,input_file)
  if (len_trim(namelist_file) == 0 .or. len_trim(input_file) == 0) error stop 'Supply configuration and input'
  call driver_config%read(namelist_file)
  call config%read(file_name=namelist_file)
  call setup_radiation(config)
  call file%open(trim(input_file),iverbose=0)
  call file%transpose_matrices(.true.)
  call read_input(file,config,driver_config,ncol,nlev,surface,thermo,gas,cloud,aerosol)
  call file%close()
  ! GPU builds defer zeroing until device creation; this test deliberately uses
  ! host-resident input, so establish the native CPU default for absent gases.
  do jgas=1,nmaxgases
    if (.not. gas%is_present(jgas)) gas%mixing_ratio(:,:,jgas) = 0.0_jprb
  end do
  call set_gas_units(config,gas)
  first = 2
  last = ncol-1
  if (last < first) error stop 'Need a nontrivial active column range'
  call thermo%calc_saturation_wrt_liquid(first,last)
  call flux%allocate(config,1,ncol,nlev)
  call radiation(ncol,nlev,first,last,config,surface,thermo,gas,cloud,aerosol,flux)
  if (.not. all(ieee_is_finite(flux%lw_up(first:last,:))) .or. &
       & .not. all(ieee_is_finite(flux%sw_dn(first:last,:)))) error stop 'Non-finite CPU radiation'
  lw_up = flux%lw_up(first:last,:)
  lw_dn = flux%lw_dn(first:last,:)
  sw_up = flux%sw_up(first:last,:)
  sw_dn = flux%sw_dn(first:last,:)
  call radiation(ncol,nlev,first,last,config,surface,thermo,gas,cloud,aerosol,flux)
  if (any(lw_up /= flux%lw_up(first:last,:)) .or. any(lw_dn /= flux%lw_dn(first:last,:)) .or. &
       & any(sw_up /= flux%sw_up(first:last,:)) .or. any(sw_dn /= flux%sw_dn(first:last,:))) &
       & error stop 'Repeated CPU radiation changed'
  call get_command_argument(3,output_file)
  if (len_trim(output_file) > 0) then
    open(newunit=unit,file=trim(output_file),access='stream',form='unformatted',status='replace')
    write(unit) lw_up,lw_dn,sw_up,sw_dn,flux%lw_up_clear(first:last,:),flux%lw_dn_clear(first:last,:), &
         & flux%sw_up_clear(first:last,:),flux%sw_dn_clear(first:last,:)
    close(unit)
  end if
end program cpu_radiation_flow
