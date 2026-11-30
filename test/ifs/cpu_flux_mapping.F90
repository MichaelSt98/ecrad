! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Native CPU spectral flux mapping, with partial columns and canopy modes.
program cpu_flux_mapping
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_flux, only : flux_type
#if defined(OMPGPU) || defined(ACCGPU)
  use radiation_flux_cpu, only : calc_surface_spectral, calc_toa_spectral
#endif
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none
  integer, parameter :: ncol=7, first=2, last=6, ng=4, nband=3
  type(config_type) :: config
  type(flux_type) :: flux
  character(len=512) :: output_file
  integer :: mode, ncanopy, i, j, unit

  config%n_g_sw = ng
  config%n_g_lw = ng
  config%n_bands_sw = nband
  config%n_bands_lw = nband
  config%do_sw = .true.
  config%do_lw = .true.
  config%do_clear = .true.
  config%do_surface_sw_spectral_flux = .true.
  config%do_canopy_fluxes_sw = .true.
  config%do_canopy_fluxes_lw = .true.
  config%do_toa_spectral_flux = .true.
  allocate(config%i_band_from_reordered_g_sw(ng),config%i_band_from_reordered_g_lw(ng))
  allocate(config%i_albedo_from_band_sw(nband),config%i_emiss_from_band_lw(nband))
  allocate(config%sw_albedo_weights(2,nband),config%lw_emiss_weights(2,nband))
  config%i_band_from_reordered_g_sw = [3,1,2,1]
  config%i_band_from_reordered_g_lw = [2,3,1,2]
  config%i_albedo_from_band_sw = [2,1,2]
  config%i_emiss_from_band_lw = [1,2,1]
  config%sw_albedo_weights = reshape([0.25_jprb,0.75_jprb,0.0_jprb,1.0_jprb,0.5_jprb,0.5_jprb],[2,nband])
  config%lw_emiss_weights = reshape([0.75_jprb,0.25_jprb,1.0_jprb,0.0_jprb,0.5_jprb,0.5_jprb],[2,nband])
  allocate(flux%sw_dn_direct_surf_g(ng,ncol),flux%sw_dn_diffuse_surf_g(ng,ncol), &
       & flux%sw_dn_direct_surf_clear_g(ng,ncol),flux%sw_dn_diffuse_surf_clear_g(ng,ncol), &
       & flux%lw_dn_surf_g(ng,ncol),flux%sw_dn_toa_g(ng,ncol),flux%sw_up_toa_g(ng,ncol), &
       & flux%sw_up_toa_clear_g(ng,ncol),flux%lw_up_toa_g(ng,ncol),flux%lw_up_toa_clear_g(ng,ncol))
  allocate(flux%sw_dn_direct_surf_band(nband,ncol),flux%sw_dn_surf_band(nband,ncol), &
       & flux%sw_dn_direct_surf_clear_band(nband,ncol),flux%sw_dn_surf_clear_band(nband,ncol), &
       & flux%sw_dn_toa_band(nband,ncol),flux%sw_up_toa_band(nband,ncol), &
       & flux%sw_up_toa_clear_band(nband,ncol),flux%lw_up_toa_band(nband,ncol),flux%lw_up_toa_clear_band(nband,ncol))
  do j=1,ncol
    do i=1,ng
      flux%sw_dn_direct_surf_g(i,j) = 0.1_jprb*real(i+j,jprb)
      flux%sw_dn_diffuse_surf_g(i,j) = 0.05_jprb*real(i+2*j,jprb)
      flux%sw_dn_direct_surf_clear_g(i,j) = 0.2_jprb*real(i+j,jprb)
      flux%sw_dn_diffuse_surf_clear_g(i,j) = 0.025_jprb*real(i+2*j,jprb)
      flux%lw_dn_surf_g(i,j) = 0.15_jprb*real(2*i+j,jprb)
      flux%sw_dn_toa_g(i,j) = 0.11_jprb*real(i+j,jprb)
      flux%sw_up_toa_g(i,j) = 0.12_jprb*real(i+j,jprb)
      flux%sw_up_toa_clear_g(i,j) = 0.13_jprb*real(i+j,jprb)
      flux%lw_up_toa_g(i,j) = 0.14_jprb*real(i+j,jprb)
      flux%lw_up_toa_clear_g(i,j) = 0.15_jprb*real(i+j,jprb)
    end do
  end do
  call get_command_argument(1,output_file)
  if (len_trim(output_file) > 0) &
       & open(newunit=unit,file=trim(output_file),access='stream',form='unformatted',status='replace')
  do mode=1,3
    config%do_nearest_spectral_sw_albedo = mode == 2
    config%do_nearest_spectral_lw_emiss = mode == 2
    config%use_canopy_full_spectrum_sw = mode == 3
    config%use_canopy_full_spectrum_lw = mode == 3
    ncanopy = 2
    if (mode == 3) ncanopy = ng
    allocate(flux%sw_dn_direct_surf_canopy(ncanopy,ncol),flux%sw_dn_diffuse_surf_canopy(ncanopy,ncol), &
         & flux%lw_dn_surf_canopy(ncanopy,ncol))
    flux%sw_dn_direct_surf_band = -1.0_jprb
    flux%sw_dn_surf_band = -1.0_jprb
    flux%sw_dn_direct_surf_clear_band = -1.0_jprb
    flux%sw_dn_surf_clear_band = -1.0_jprb
    flux%sw_dn_toa_band = -1.0_jprb
    flux%sw_up_toa_band = -1.0_jprb
    flux%sw_up_toa_clear_band = -1.0_jprb
    flux%lw_up_toa_band = -1.0_jprb
    flux%lw_up_toa_clear_band = -1.0_jprb
    flux%sw_dn_direct_surf_canopy = -1.0_jprb
    flux%sw_dn_diffuse_surf_canopy = -1.0_jprb
    flux%lw_dn_surf_canopy = -1.0_jprb
#if defined(OMPGPU) || defined(ACCGPU)
    call calc_surface_spectral(flux,config,first,last)
    call calc_toa_spectral(flux,config,first,last)
#else
    call flux%calc_surface_spectral(config,first,last)
    call flux%calc_toa_spectral(config,first,last)
#endif
    if (.not. all(ieee_is_finite(flux%sw_dn_surf_band(:,first:last))) .or. &
         & .not. all(ieee_is_finite(flux%lw_dn_surf_canopy(:,first:last)))) error stop 'Non-finite flux mapping'
    if (any(flux%sw_dn_surf_band(:,1) /= -1.0_jprb) .or. &
         & any(flux%sw_dn_surf_band(:,ncol) /= -1.0_jprb)) error stop 'Inactive columns changed'
    if (len_trim(output_file) > 0) write(unit) flux%sw_dn_direct_surf_band,flux%sw_dn_surf_band, &
         & flux%sw_dn_direct_surf_clear_band,flux%sw_dn_surf_clear_band, &
         & flux%sw_dn_direct_surf_canopy,flux%sw_dn_diffuse_surf_canopy,flux%lw_dn_surf_canopy, &
         & flux%sw_dn_toa_band,flux%sw_up_toa_band,flux%sw_up_toa_clear_band, &
         & flux%lw_up_toa_band,flux%lw_up_toa_clear_band
    deallocate(flux%sw_dn_direct_surf_canopy,flux%sw_dn_diffuse_surf_canopy,flux%lw_dn_surf_canopy)
  end do
  if (len_trim(output_file) > 0) close(unit)
end program cpu_flux_mapping
