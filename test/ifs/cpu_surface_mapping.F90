! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Compare this output with the native CPU build for all surface mappings.
program cpu_surface_mapping
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_single_level, only : single_level_type
#if defined(OMPGPU) || defined(ACCGPU)
  use radiation_single_level_cpu, only : get_albedos_cpu
  use radiation_single_level_gpu_host, only : get_albedos_gpu_host
#endif
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none
  integer, parameter :: ncol=7, first=2, last=6, ng=4, nband=3
  type(config_type) :: config
  type(single_level_type) :: surface
  real(jprb) :: direct(ng,first:last), diffuse(ng,first:last), lw(ng,first:last)
#if defined(OMPGPU) || defined(ACCGPU)
  real(jprb) :: gpu_direct(ng,first:last), gpu_diffuse(ng,first:last), gpu_lw(ng,first:last)
#endif
  character(len=512) :: output_file
  integer :: mode, ninterval, i, j, unit

  config%n_g_sw = ng
  config%n_g_lw = ng
  config%n_bands_sw = nband
  config%n_bands_lw = nband
  config%do_sw = .true.
  config%do_lw = .true.
  allocate(config%i_band_from_reordered_g_sw(ng),config%i_band_from_reordered_g_lw(ng))
  allocate(config%i_albedo_from_band_sw(nband),config%i_emiss_from_band_lw(nband))
  allocate(config%sw_albedo_weights(2,nband),config%lw_emiss_weights(2,nband))
  config%i_band_from_reordered_g_sw = [3,1,2,1]
  config%i_band_from_reordered_g_lw = [2,3,1,2]
  config%i_albedo_from_band_sw = [2,1,2]
  config%i_emiss_from_band_lw = [1,2,1]
  config%sw_albedo_weights = reshape([0.25_jprb,0.75_jprb,0.0_jprb,1.0_jprb,0.5_jprb,0.5_jprb],[2,nband])
  config%lw_emiss_weights = reshape([0.75_jprb,0.25_jprb,1.0_jprb,0.0_jprb,0.5_jprb,0.5_jprb],[2,nband])
  call get_command_argument(1,output_file)
  if (len_trim(output_file) > 0) &
       & open(newunit=unit,file=trim(output_file),access='stream',form='unformatted',status='replace')

  do mode=1,6
    config%use_canopy_full_spectrum_sw = mode == 5
    config%use_canopy_full_spectrum_lw = mode == 5
    config%do_nearest_spectral_sw_albedo = mode == 3 .or. mode == 4 .or. mode == 6
    config%do_nearest_spectral_lw_emiss = mode == 3 .or. mode == 4 .or. mode == 6
    ninterval = 2
    if (mode == 5) ninterval = ng
    allocate(surface%sw_albedo(ncol,ninterval),surface%lw_emissivity(ncol,ninterval))
    if (mode == 1 .or. mode == 3 .or. mode == 5) allocate(surface%sw_albedo_direct(ncol,ninterval))
    do j=1,ninterval
      do i=1,ncol
        surface%sw_albedo(i,j) = 0.02_jprb*real(i+j,jprb)
        surface%lw_emissivity(i,j) = 0.90_jprb + 0.005_jprb*real(i+j,jprb)
        if (associated(surface%sw_albedo_direct)) surface%sw_albedo_direct(i,j) = 0.01_jprb*real(i+j,jprb)
      end do
    end do
    lw = -1.0_jprb
    if (mode == 6) then
#if defined(OMPGPU) || defined(ACCGPU)
      call get_albedos_cpu(surface,first,last,config,direct,diffuse)
#else
      call surface%get_albedos(first,last,config,direct,diffuse)
#endif
      if (any(lw /= -1.0_jprb)) error stop 'Omitted LW output changed'
    else
#if defined(OMPGPU) || defined(ACCGPU)
      call get_albedos_cpu(surface,first,last,config,direct,diffuse,lw)
#else
      call surface%get_albedos(first,last,config,direct,diffuse,lw)
#endif
    end if
#if defined(OMPGPU) || defined(ACCGPU)
    gpu_lw = -1.0_jprb
    if (mode == 6) then
      call get_albedos_gpu_host(surface,first,last,config,gpu_direct,gpu_diffuse)
    else
      call get_albedos_gpu_host(surface,first,last,config,gpu_direct,gpu_diffuse,gpu_lw)
    end if
    if (any(abs(gpu_direct-direct) > 16.0_jprb*epsilon(1.0_jprb)) .or. &
         & any(abs(gpu_diffuse-diffuse) > 16.0_jprb*epsilon(1.0_jprb)) .or. &
         & any(abs(gpu_lw-lw) > 16.0_jprb*epsilon(1.0_jprb))) &
         & error stop 'GPU algorithm host albedo differs'
#endif
    if (.not. all(ieee_is_finite(direct)) .or. .not. all(ieee_is_finite(diffuse)) .or. &
         & .not. all(ieee_is_finite(lw))) error stop 'Non-finite CPU albedo'
    if (len_trim(output_file) > 0) write(unit) direct, diffuse, lw
    deallocate(surface%sw_albedo,surface%lw_emissivity)
    if (associated(surface%sw_albedo_direct)) deallocate(surface%sw_albedo_direct)
  end do
  if (len_trim(output_file) > 0) close(unit)
end program cpu_surface_mapping
