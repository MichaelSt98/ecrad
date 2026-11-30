! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! The same deterministic input can be run with a CPU build and with the
! namespaced CPU adapter in a GPU build.  A second argument optionally writes
! raw output for exact comparison with the independently built CPU reference.
program cpu_gas_optics
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_gas, only : gas_type, ih2o, ico2, ich4, in2o, io3
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
#if defined(OMPGPU) || defined(ACCGPU)
  use radiation_ifs_rrtm_cpu, only : setup_gas_optics, gas_optics
#else
  use radiation_ifs_rrtm, only : setup_gas_optics, gas_optics
#endif
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none

  integer, parameter :: ncol=7, first=3, last=5, nlev=4
  type(config_type) :: config
  type(gas_type) :: gas
  type(single_level_type) :: surface
  type(thermodynamics_type) :: thermo
  real(jprb), allocatable :: lw(:,:,:), sw(:,:,:), ssa(:,:,:)
  character(len=512) :: data_dir, output_file
  integer :: k, unit

  call get_command_argument(1,data_dir)
  if (len_trim(data_dir) == 0) error stop 'Supply the coefficient directory'
  call setup_gas_optics(config,trim(data_dir))
  call gas%allocate(ncol,nlev)
  call thermo%allocate(ncol,nlev)
  allocate(surface%cos_sza(ncol))
  gas%mixing_ratio = 0.0_jprb
  gas%mixing_ratio(:,:,ih2o) = 0.002_jprb
  gas%mixing_ratio(:,:,ico2) = 0.0006_jprb
  gas%mixing_ratio(:,:,ich4) = 1.0e-6_jprb
  gas%mixing_ratio(:,:,in2o) = 1.0e-6_jprb
  gas%mixing_ratio(:,:,io3) = 1.0e-6_jprb
  surface%cos_sza = 0.7_jprb
  do k=1,nlev+1
    thermo%pressure_hl(:,k) = 1000.0_jprb + 20000.0_jprb*real(k-1,jprb)
    thermo%temperature_hl(:,k) = 210.0_jprb + 10.0_jprb*real(k,jprb)
  end do
  allocate(lw(config%n_g_lw,nlev,first:last),sw(config%n_g_sw,nlev,first:last), &
       & ssa(config%n_g_sw,nlev,first:last))
  call gas_optics(ncol,nlev,first,last,config,surface,thermo,gas,lw,sw,ssa)
  if (.not. all(ieee_is_finite(lw)) .or. .not. all(ieee_is_finite(sw)) .or. &
       & .not. all(ieee_is_finite(ssa))) error stop 'Non-finite CPU gas optics'
  if (maxval(lw) <= 0.0_jprb .or. maxval(sw) <= 0.0_jprb) error stop 'Empty CPU gas optics'
  call get_command_argument(2,output_file)
  if (len_trim(output_file) > 0) then
    open(newunit=unit,file=trim(output_file),access='stream',form='unformatted',status='replace')
    write(unit) lw, sw, ssa
    close(unit)
  end if
end program cpu_gas_optics
