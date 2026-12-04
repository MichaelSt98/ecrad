! (C) Copyright 2026 ECMWF. Licensed under Apache 2.0.
!
! Compare the OpenMP LW block with the host solver in a resident port build.
program omp_tripleclouds_lw_block
  use parkind1, only : jprb
  use omp_lib, only : omp_is_initial_device
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use radiation_config, only : config_type, IPdfShapeGamma
  use radiation_cloud, only : cloud_type
  use radiation_flux, only : flux_type
  use radiation_regions, only : calc_region_properties
  use radiation_overlap, only : calc_overlap_matrices
  use radiation_tripleclouds_lw, only : solver_tripleclouds_lw, solver_tripleclouds_lw_block_acc
  implicit none
  integer, parameter :: ncol=8, first=2, last=6, nlev=4, ng=4, nb=2, ns=2
  real(jprb), parameter :: sentinel=-9999.0_jprb
  ! Allows small differences from device math and the host SIMD summations,
  ! while scaling with precision and the magnitude of the reference flux.
  real(jprb), parameter :: tol=1000.0_jprb*epsilon(1.0_jprb)
  type(config_type) :: config
  type(cloud_type) :: cloud
  type(flux_type) :: reference, result
  real(jprb) :: od(ng,nlev,ncol), oc(nb,nlev,ncol), planck(ng,nlev+1,ncol)
  real(jprb) :: emission(ng,ncol), albedo(ng,ncol)
  real(jprb) :: gas_scatter(0,nlev,ncol)
  real(jprb) :: cloud_ssa(nb,nlev,ncol),cloud_g(nb,nlev,ncol)
  real(jprb) :: frac(3,nlev,first:last), scale(2:3,nlev,first:last)
  real(jprb) :: u(3,3,nlev+1,first:last), v(3,3,nlev+1,first:last), cover(ncol)
  integer :: col, lev, g, mode, nscatter
  logical :: on_host

  !$omp target map(from:on_host)
  on_host=omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'device execution required'

  config%do_lw=.true.
  config%do_sw=.false.
  config%use_aerosols=.false.
  config%do_lw_aerosol_scattering=.false.
  config%do_lw_cloud_scattering=.false.
  config%n_g_lw=ng
  config%n_bands_lw=nb
  config%n_spec_lw=ns
  config%n_g_lw_if_scattering=0
  config%n_bands_lw_if_scattering=0
  config%i_cloud_pdf_shape=IPdfShapeGamma
  config%use_beta_overlap=.false.
  config%cloud_fraction_threshold=1.0e-6_jprb
  config%cloud_inhom_decorr_scaling=0.5_jprb
  allocate(config%i_band_from_reordered_g_lw(ng),config%i_spec_from_reordered_g_lw(ng))
  config%i_band_from_reordered_g_lw=[1,2,1,2]
  config%i_spec_from_reordered_g_lw=[2,1,2,1]

  allocate(cloud%fraction(ncol,nlev),cloud%fractional_std(ncol,nlev),cloud%overlap_param(ncol,nlev-1))
  cloud%fraction=0.0_jprb
  cloud%fractional_std=0.55_jprb
  cloud%overlap_param=0.6_jprb
  ! Include all-clear, cloud at the top and bottom, and separated clouds.
  cloud%fraction(3,:)=[0.35_jprb,0.6_jprb,0.0_jprb,0.45_jprb]
  cloud%fraction(4,:)=[0.0_jprb,0.4_jprb,0.0_jprb,0.0_jprb]
  cloud%fraction(5,:)=[0.0_jprb,0.0_jprb,0.0_jprb,0.8_jprb]
  cloud%fraction(6,:)=[1.0_jprb,0.7_jprb,0.5_jprb,0.3_jprb]
  do col=1,ncol
    do lev=1,nlev
      do g=1,ng
        od(g,lev,col)=0.025_jprb*real(g+lev,jprb)+0.002_jprb*real(col,jprb)
      end do
      oc(:,lev,col)=[0.2_jprb,0.7_jprb]+0.01_jprb*real(lev+col,jprb)
    end do
    do lev=1,nlev+1
      do g=1,ng
        planck(g,lev,col)=real(15+2*g+3*lev,jprb)+0.1_jprb*real(col,jprb)
      end do
    end do
    do g=1,ng
      emission(g,col)=real(45+g,jprb)+0.1_jprb*real(col,jprb)
      albedo(g,col)=0.03_jprb*real(g,jprb)
    end do
  end do

  call calc_region_properties(nlev,3,first,last,.true.,cloud%fraction,cloud%fractional_std, &
       & frac,scale,config%cloud_fraction_threshold)
  call calc_overlap_matrices(nlev,3,first,last,frac,cloud%overlap_param,u,v, &
       & config%cloud_inhom_decorr_scaling,config%cloud_fraction_threshold,cover,config%use_beta_overlap)

  cloud_ssa=0.8_jprb
  cloud_g=0.65_jprb
  ! Both scattering modes and both sets of optional outputs. Keep device
  ! guard columns initialized so unexpected writes are visible on download.
  do mode=1,4
    config%do_clear=mod(mode,2) == 1
    config%do_save_spectral_flux=config%do_clear
    config%do_lw_derivatives=config%do_clear
    config%do_lw_cloud_scattering=mode >= 3
    nscatter=merge(nb,0,config%do_lw_cloud_scattering)
    config%n_bands_lw_if_scattering=nscatter
    call reference%allocate(config,1,ncol,nlev)
    call result%allocate(config,1,ncol,nlev)
    call initialize(reference)
    call initialize(result)
    call solver_tripleclouds_lw(nlev,first,last,config,cloud,od(:,:,first:last), &
         & gas_scatter(:,:,first:last),gas_scatter(:,:,first:last),oc(:,:,first:last), &
         & cloud_ssa(:nscatter,:,first:last),cloud_g(:nscatter,:,first:last),planck(:,:,first:last), &
         & emission(:,first:last),albedo(:,first:last),reference)
    call result%create_device()
    call result%update_device()
    call solver_tripleclouds_lw_block_acc(nlev,first,last,config,cloud%fraction,od(:,:,first:last), &
         & oc(:,:,first:last),cloud_ssa(:nscatter,:,first:last),cloud_g(:nscatter,:,first:last), &
         & planck(:,:,first:last),emission(:,first:last),albedo(:,first:last),frac,scale,u,v,result,.true.)
    if (any(result%lw_up /= sentinel)) error stop 'device LW path wrote host flux'
    call result%update_host()
    call compare_fluxes(reference,result)
    call result%delete_device()
    call reference%deallocate()
    call result%deallocate()
  end do
  print *, 'experimental Tripleclouds LW block comparison passed'

contains
  subroutine initialize(f)
    type(flux_type), intent(inout) :: f
    f%lw_up=sentinel
    f%lw_dn=sentinel
    f%lw_dn_surf_g=sentinel
    f%lw_up_toa_g=sentinel
    f%cloud_cover_lw=sentinel
    if (config%do_clear) then
      f%lw_up_clear=sentinel
      f%lw_dn_clear=sentinel
      f%lw_dn_surf_clear_g=sentinel
      f%lw_up_toa_clear_g=sentinel
    end if
    if (config%do_lw_derivatives) f%lw_derivatives=sentinel
    if (config%do_save_spectral_flux) then
      f%lw_up_band=sentinel
      f%lw_dn_band=sentinel
      if (config%do_clear) then
        f%lw_up_clear_band=sentinel
        f%lw_dn_clear_band=sentinel
      end if
    end if
  end subroutine initialize

  subroutine check(name,expected,actual)
    character(*), intent(in) :: name
    real(jprb), intent(in) :: expected(:),actual(:)
    real(jprb) :: difference,scale_value
    if (.not. all(ieee_is_finite(expected)) .or. .not. all(ieee_is_finite(actual))) then
      print *, 'nonfinite: ',name
      error stop 1
    end if
    difference=maxval(abs(actual-expected))
    scale_value=max(1.0_jprb,maxval(abs(expected)))
    if (difference > tol*scale_value) then
      print *, 'mismatch: ',name,' max difference=',difference,' scale=',scale_value,' tolerance=',tol
      error stop 1
    end if
  end subroutine check

  subroutine compare_fluxes(ref,got)
    type(flux_type), intent(in) :: ref,got
    call check('up',pack(ref%lw_up(first:last,:),.true.),pack(got%lw_up(first:last,:),.true.))
    call check('down',pack(ref%lw_dn(first:last,:),.true.),pack(got%lw_dn(first:last,:),.true.))
    call check('surface g',pack(ref%lw_dn_surf_g(:,first:last),.true.), &
         & pack(got%lw_dn_surf_g(:,first:last),.true.))
    call check('TOA g',pack(ref%lw_up_toa_g(:,first:last),.true.),pack(got%lw_up_toa_g(:,first:last),.true.))
    if (config%do_clear) then
      call check('clear up',pack(ref%lw_up_clear(first:last,:),.true.),pack(got%lw_up_clear(first:last,:),.true.))
      call check('clear down',pack(ref%lw_dn_clear(first:last,:),.true.),pack(got%lw_dn_clear(first:last,:),.true.))
      call check('clear surface g',pack(ref%lw_dn_surf_clear_g(:,first:last),.true.), &
           & pack(got%lw_dn_surf_clear_g(:,first:last),.true.))
      call check('clear TOA g',pack(ref%lw_up_toa_clear_g(:,first:last),.true.), &
           & pack(got%lw_up_toa_clear_g(:,first:last),.true.))
    end if
    if (config%do_lw_derivatives) call check('derivatives', &
         & pack(ref%lw_derivatives(first:last,:),.true.),pack(got%lw_derivatives(first:last,:),.true.))
    if (config%do_save_spectral_flux) then
      call check('band up',pack(ref%lw_up_band(:,first:last,:),.true.),pack(got%lw_up_band(:,first:last,:),.true.))
      call check('band down',pack(ref%lw_dn_band(:,first:last,:),.true.),pack(got%lw_dn_band(:,first:last,:),.true.))
      if (config%do_clear) then
        call check('clear band up',pack(ref%lw_up_clear_band(:,first:last,:),.true.), &
             & pack(got%lw_up_clear_band(:,first:last,:),.true.))
        call check('clear band down',pack(ref%lw_dn_clear_band(:,first:last,:),.true.), &
             & pack(got%lw_dn_clear_band(:,first:last,:),.true.))
      end if
    end if
    if (any(got%lw_up(1:first-1,:) /= sentinel) .or. any(got%lw_up(last+1:ncol,:) /= sentinel) .or. &
         & any(got%lw_dn(1:first-1,:) /= sentinel) .or. any(got%lw_dn(last+1:ncol,:) /= sentinel) .or. &
         & any(got%lw_dn_surf_g(:,1:first-1) /= sentinel) .or. &
         & any(got%lw_dn_surf_g(:,last+1:ncol) /= sentinel) .or. &
         & any(got%lw_up_toa_g(:,1:first-1) /= sentinel) .or. &
         & any(got%lw_up_toa_g(:,last+1:ncol) /= sentinel)) error stop 'outside block overwritten'
  end subroutine compare_fluxes
end program omp_tripleclouds_lw_block
