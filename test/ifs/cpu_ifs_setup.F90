! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Exercise the CPU IFS setup using the same public type in either build.
program cpu_ifs_setup
  use radiation_setup, only : tradiation
#if defined(OMPGPU) || defined(ACCGPU)
  use radiation_setup_cpu, only : setup_cpu => setup_radiation_scheme, &
       & cpu_trop => itype_trop_bg_aer, cpu_strat => itype_strat_bg_aer
  use radiation_setup, only : setup_gpu => setup_radiation_scheme, &
       & gpu_trop => itype_trop_bg_aer, gpu_strat => itype_strat_bg_aer
  use parkind1, only : jprb
  use radiation_gas, only : gas_type, ih2o, ico2, ich4, in2o, io3
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_ifs_rrtm_cpu, only : gas_optics
#else
  use radiation_setup, only : setup_cpu => setup_radiation_scheme, &
       & cpu_trop => itype_trop_bg_aer, cpu_strat => itype_strat_bg_aer
#endif
  implicit none
  type(tradiation) :: cpu
#if defined(OMPGPU) || defined(ACCGPU)
  type(tradiation) :: gpu
  type(gas_type) :: gas
  type(single_level_type) :: surface
  type(thermodynamics_type) :: thermo
  integer, parameter :: ncol=7, first=3, last=5, nlev=4
  real(jprb), allocatable :: lw(:,:,:,:), sw(:,:,:,:), ssa(:,:,:,:)
  integer :: k
#endif
  character(len=512) :: namelist_file, output_file
  integer :: unit

  call get_command_argument(1,namelist_file)
  if (len_trim(namelist_file) == 0) error stop 'Supply a configuration namelist'
  call cpu%rad_config%read(file_name=namelist_file)
  if (cpu%rad_config%use_aerosols) cpu%yrerad%naermacc = 1
  call setup_cpu(cpu,.false.,file_name=namelist_file)
  if (cpu_trop /= 12 .or. cpu_strat /= 13) error stop 'CPU aerosol indices changed'
  if (cpu%rad_config%n_g_lw <= 0 .or. cpu%rad_config%n_g_sw <= 0) error stop 'Missing gas bands'

  call get_command_argument(2,output_file)
  if (len_trim(output_file) > 0) then
    open(newunit=unit,file=trim(output_file),access='stream',form='unformatted',status='replace')
    write(unit) cpu%rad_config%n_g_lw, cpu%rad_config%n_g_sw, cpu%rad_config%n_aerosol_types, &
         & cpu%rad_config%i_aerosol_type_map(1:cpu%rad_config%n_aerosol_types), &
         & cpu%trop_bg_aer_mass_ext, cpu%strat_bg_aer_mass_ext, &
         & cpu%rad_config%sw_albedo_weights, cpu%rad_config%lw_emiss_weights
    close(unit)
  end if
#if defined(OMPGPU) || defined(ACCGPU)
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
  allocate(lw(cpu%rad_config%n_g_lw,nlev,first:last,2),sw(cpu%rad_config%n_g_sw,nlev,first:last,2), &
       & ssa(cpu%rad_config%n_g_sw,nlev,first:last,2))
  call gas_optics(ncol,nlev,first,last,cpu%rad_config,surface,thermo,gas,lw(:,:,:,1),sw(:,:,:,1),ssa(:,:,:,1))
  if (gpu_trop /= 8 .or. gpu_strat /= 12) error stop 'GPU aerosol indices changed'
  call gpu%rad_config%read(file_name=namelist_file)
  if (gpu%rad_config%use_aerosols) gpu%yrerad%naermacc = 1
  call setup_gpu(gpu,.false.,file_name=namelist_file)
  if (gpu%rad_config%n_g_lw <= 0 .or. gpu%rad_config%n_g_sw <= 0) error stop 'Missing GPU gas bands'
  call gas_optics(ncol,nlev,first,last,cpu%rad_config,surface,thermo,gas,lw(:,:,:,2),sw(:,:,:,2),ssa(:,:,:,2))
  if (any(lw(:,:,:,1) /= lw(:,:,:,2)) .or. any(sw(:,:,:,1) /= sw(:,:,:,2)) .or. &
       & any(ssa(:,:,:,1) /= ssa(:,:,:,2))) error stop 'GPU setup changed CPU gas optics'
#endif
end program cpu_ifs_setup
