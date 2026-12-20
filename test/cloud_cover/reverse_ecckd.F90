! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
program reverse_ecckd_test
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use parkind1, only : jprb
  use radiation_interface, only : setup_radiation, radiation
  use radiation_config, only : config_type, IGasModelECCKD, ISolverTripleclouds, &
       & ISolverCloudless, ISolverHomogeneous, ISolverMcICA, ISolverSpartacus
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_gas, only : gas_type, IVolumeMixingRatio
  use radiation_gas_constants, only : IH2O, ICO2, IO3, ICH4, IN2O
  use radiation_cloud, only : cloud_type
  use radiation_aerosol, only : aerosol_type
  use radiation_flux, only : flux_type
  implicit none
  integer, parameter :: ncol=15,nlev=2
  real(jprb), parameter :: sentinel=-999.0_jprb, tolerance=100.0_jprb*epsilon(1.0_jprb)
  type(config_type) :: config
  type(single_level_type) :: single
  type(thermodynamics_type) :: thermo
  type(gas_type) :: gas
  type(cloud_type) :: cloud
  type(aerosol_type) :: aerosol
  type(flux_type) :: flux, reference
  real(jprb) :: water(ncol,nlev), ozone(ncol,nlev)
  character(len=32) :: mode
  integer :: jcol

  config%i_gas_model_sw = IGasModelECCKD
  config%i_gas_model_lw = IGasModelECCKD
  config%i_solver_sw = ISolverTripleclouds
  config%i_solver_lw = ISolverTripleclouds
  config%directory_name = 'data'
  config%use_general_cloud_optics = .true.
  config%do_lw_cloud_scattering = .false.
  config%do_lw_aerosol_scattering = .false.
  config%do_clear = .true.
  config%do_sw_direct = .true.
  config%iverbose = 0
  config%iverbosesetup = 0
  call setup_radiation(config)
  call single%allocate(ncol,1,1,use_sw_albedo_direct=.true.)
  single%skin_temperature = 290.0_jprb
  single%sw_albedo = 0.15_jprb
  single%sw_albedo_direct = 0.15_jprb
  single%lw_emissivity = 0.98_jprb
  single%iseed = 42
  call thermo%allocate(ncol,nlev)
  call gas%allocate(ncol,nlev)
  call cloud%allocate(ncol,nlev)
  do jcol=1,ncol
    single%cos_sza(jcol) = 0.4_jprb+0.02_jprb*real(jcol,jprb)
    single%skin_temperature(jcol) = 280.0_jprb+real(jcol,jprb)
    thermo%pressure_hl(jcol,:) = [100000.0_jprb,60000.0_jprb,20000.0_jprb] - real(jcol,jprb)*10.0_jprb
    thermo%temperature_hl(jcol,:) = [285.0_jprb,260.0_jprb,235.0_jprb] + real(jcol,jprb)*0.1_jprb
    water(jcol,:) = [0.01_jprb,0.001_jprb]*(1.0_jprb+0.01_jprb*real(jcol,jprb))
    ozone(jcol,:) = [0.1e-6_jprb,1.0e-6_jprb]*(1.0_jprb+0.01_jprb*real(jcol,jprb))
    cloud%fraction(jcol,:) = [0.1_jprb,0.4_jprb]+0.01_jprb*real(jcol,jprb)
    cloud%q_liq(jcol,:) = [0.0001_jprb,0.00004_jprb]*(1.0_jprb+0.01_jprb*real(jcol,jprb))
    cloud%re_liq(jcol,:) = [10.0e-6_jprb,12.0e-6_jprb]
  end do
  call gas%put(IH2O,IVolumeMixingRatio,water)
  call gas%put(IO3,IVolumeMixingRatio,ozone)
  call gas%put_well_mixed(ICO2,IVolumeMixingRatio,420.0e-6_jprb)
  call gas%put_well_mixed(ICH4,IVolumeMixingRatio,1.8e-6_jprb)
  call gas%put_well_mixed(IN2O,IVolumeMixingRatio,0.33e-6_jprb)
  cloud%q_ice = 0.0_jprb
  cloud%re_ice = 30.0e-6_jprb
  cloud%fractional_std = 0.0_jprb
  cloud%overlap_param = 0.5_jprb
  call flux%allocate(config,1,ncol,nlev)
  call reference%allocate(config,1,ncol,nlev)

  ! Form the reference from the same physical profiles in native order.
  call flip_inputs()
  call radiation(ncol,nlev,1,ncol,config,single,thermo,gas,cloud,aerosol,reference)
  call flip_inputs()

  call get_command_argument(1,mode)
  if (trim(mode) == 'spectral') then
    if (.not. all(ieee_is_finite(reference%lw_dn_surf_g))) error stop 'nonfinite LW g point reference'
    ! A reversed g-point or column order must not accidentally pass.
    if (maxval(abs(reference%lw_dn_surf_g-reference%lw_dn_surf_g(config%n_g_lw:1:-1,:))) <= &
         & tolerance*max(1.0_jprb,maxval(abs(reference%lw_dn_surf_g)))) &
         & error stop 'spectral reference cannot detect g-point reversal'
    if (maxval(abs(reference%lw_dn_surf_g(:,5)-reference%lw_dn_surf_g(:,11))) <= &
         & tolerance*max(1.0_jprb,maxval(abs(reference%lw_dn_surf_g)))) &
         & error stop 'spectral reference cannot detect column reversal'
    call check_spectral(1,ncol)
    call check_spectral(5,11)
    call check_lw_solver_matrix()
    ! A disabled band must preserve even the active caller columns.
    flux%lw_dn_surf_g = sentinel
    config%do_lw = .false.
    call radiation(ncol,nlev,5,11,config,single,thermo,gas,cloud,aerosol,flux)
    if (any(flux%lw_dn_surf_g /= sentinel)) error stop 'disabled LW g points changed'
    config%do_lw = .true.
    ! The caller may omit the optional output pointer.
    deallocate(flux%lw_dn_surf_g)
    call radiation(ncol,nlev,5,11,config,single,thermo,gas,cloud,aerosol,flux)
    if (associated(flux%lw_dn_surf_g)) error stop 'LW g points unexpectedly associated'
    stop
  end if
  call seed()
  call check_block(1,ncol)
  call seed()
  call check_block(5,11)
  call seed()
  call check_block(1,4)
  call check_block(5,11)
  call check_block(12,15)
  call seed()
  call check_block(8,8)

contains
  subroutine check_lw_solver_matrix()
    integer, parameter :: solvers(5) = [ ISolverCloudless, ISolverHomogeneous, &
         & ISolverMcICA, ISolverTripleclouds, ISolverSpartacus ]
    character(len=12), parameter :: solver_names(5) = [ character(len=12) :: &
         & 'cloudless', 'homogeneous', 'McICA', 'Tripleclouds', 'SPARTACUS' ]
    type(flux_type) :: block_flux
    integer :: js, jc
    real(jprb) :: difference

    call config%pdf_sampler%setup('data/mcica_gamma.nc', iverbose=0)
    allocate(cloud%inv_cloud_effective_size(ncol,nlev))
    cloud%inv_cloud_effective_size = 1.0e-4_jprb
    cloud%fractional_std = 0.2_jprb
    config%do_sw = .false.
    config%do_3d_effects = .true.
    do jc=1,ncol
      single%iseed(jc) = 42 + 17*jc
    end do
    do js=1,size(solvers)
      config%i_solver_lw = solvers(js)
      config%do_clouds = solvers(js) /= ISolverCloudless
      do jc=1,ncol
        if (solvers(js) == ISolverHomogeneous) then
          cloud%fraction(jc,:) = 1.0_jprb
        else
          cloud%fraction(jc,:) = [0.1_jprb,0.4_jprb]+0.01_jprb*real(jc,jprb)
        end if
      end do
      ! All cloud-aware solvers exercise a clear and a cloudy profile.
      cloud%fraction(8,:) = 0.0_jprb

      ! Compute an independent native-order reference with the same per-column
      ! seeds. No native partial-block cloud-cover output is used as an oracle.
      call flip_inputs()
      call radiation(ncol,nlev,1,ncol,config,single,thermo,gas,cloud,aerosol,reference)
      call flip_inputs()
      if (.not. all(ieee_is_finite(reference%lw_dn_surf_g))) error stop 'nonfinite solver reference'
      print *, 'LW surface g-point solver: ', trim(solver_names(js))
      call check_spectral(1,ncol)
      call check_spectral(5,11)

      ! flux%allocate explicitly supports an output with column lower bound 5.
      call block_flux%allocate(config,5,11,nlev)
      if (lbound(block_flux%lw_dn_surf_g,2) /= 5) error stop 'block output lower bound'
      block_flux%lw_dn_surf_g = sentinel
      call radiation(ncol,nlev,5,11,config,single,thermo,gas,cloud,aerosol,block_flux)
      if (.not. all(ieee_is_finite(block_flux%lw_dn_surf_g))) error stop 'nonfinite block g points'
      difference = maxval(abs(block_flux%lw_dn_surf_g-reference%lw_dn_surf_g(:,5:11)))
      print *, 'block-sized caller maximum absolute difference:', difference
      if (difference > tolerance*max(1.0_jprb,maxval(abs(reference%lw_dn_surf_g(:,5:11))))) &
           & error stop 'block-sized caller g-point mismatch'
      call block_flux%deallocate()
    end do
    config%i_solver_lw = ISolverTripleclouds
    config%do_clouds = .true.
    config%do_sw = .true.
    deallocate(cloud%inv_cloud_effective_size)
  end subroutine check_lw_solver_matrix

  subroutine check_spectral(first,last)
    integer, intent(in) :: first,last
    real(jprb) :: difference
    flux%lw_dn_surf_g = sentinel
    call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,flux)
    if (.not. all(ieee_is_finite(reference%lw_dn_surf_g(:,first:last))) .or. &
         & .not. all(ieee_is_finite(flux%lw_dn_surf_g(:,first:last)))) error stop 'nonfinite LW g points'
    difference = maxval(abs(flux%lw_dn_surf_g(:,first:last)-reference%lw_dn_surf_g(:,first:last)))
    print *, 'LW surface g points, columns and maximum absolute difference:', first,last,difference
    if (difference > tolerance*max(1.0_jprb,maxval(abs(reference%lw_dn_surf_g(:,first:last))))) &
         & error stop 'reversed LW surface g-point output differs'
    if (any(flux%lw_dn_surf_g(:,1:first-1) /= sentinel) .or. &
         & any(flux%lw_dn_surf_g(:,last+1:ncol) /= sentinel)) error stop 'LW g points outside block'
  end subroutine check_spectral

  subroutine flip_inputs()
    thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
    thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
    gas%mixing_ratio = gas%mixing_ratio(:,nlev:1:-1,:)
    cloud%fraction = cloud%fraction(:,nlev:1:-1)
    cloud%q_liq = cloud%q_liq(:,nlev:1:-1)
    cloud%q_ice = cloud%q_ice(:,nlev:1:-1)
    cloud%re_liq = cloud%re_liq(:,nlev:1:-1)
    cloud%re_ice = cloud%re_ice(:,nlev:1:-1)
    cloud%fractional_std = cloud%fractional_std(:,nlev:1:-1)
    if (associated(cloud%inv_cloud_effective_size)) &
         & cloud%inv_cloud_effective_size = cloud%inv_cloud_effective_size(:,nlev:1:-1)
  end subroutine flip_inputs

  subroutine seed()
    flux%lw_up = sentinel
    flux%lw_dn = sentinel
    flux%lw_up_clear = sentinel
    flux%lw_dn_clear = sentinel
    flux%sw_up = sentinel
    flux%sw_dn = sentinel
    flux%sw_dn_direct = sentinel
    flux%sw_up_clear = sentinel
    flux%sw_dn_clear = sentinel
    flux%sw_dn_direct_clear = sentinel
    flux%cloud_cover_sw = sentinel
    flux%cloud_cover_lw = sentinel
  end subroutine seed

  subroutine check_block(first,last)
    integer, intent(in) :: first,last
    real(jprb) :: prior(ncol,nlev+1,10), prior_cover(ncol,2)
    prior(:,:,1) = flux%lw_up
    prior(:,:,2) = flux%lw_dn
    prior(:,:,3) = flux%lw_up_clear
    prior(:,:,4) = flux%lw_dn_clear
    prior(:,:,5) = flux%sw_up
    prior(:,:,6) = flux%sw_dn
    prior(:,:,7) = flux%sw_dn_direct
    prior(:,:,8) = flux%sw_up_clear
    prior(:,:,9) = flux%sw_dn_clear
    prior(:,:,10) = flux%sw_dn_direct_clear
    prior_cover(:,1) = flux%cloud_cover_lw
    prior_cover(:,2) = flux%cloud_cover_sw
    call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,flux)
    call check_profile('lw_up',flux%lw_up,reference%lw_up,prior(:,:,1),first,last)
    call check_profile('lw_dn',flux%lw_dn,reference%lw_dn,prior(:,:,2),first,last)
    call check_profile('lw_up_clear',flux%lw_up_clear,reference%lw_up_clear,prior(:,:,3),first,last)
    call check_profile('lw_dn_clear',flux%lw_dn_clear,reference%lw_dn_clear,prior(:,:,4),first,last)
    call check_profile('sw_up',flux%sw_up,reference%sw_up,prior(:,:,5),first,last)
    call check_profile('sw_dn',flux%sw_dn,reference%sw_dn,prior(:,:,6),first,last)
    call check_profile('sw_dn_direct',flux%sw_dn_direct,reference%sw_dn_direct,prior(:,:,7),first,last)
    call check_profile('sw_up_clear',flux%sw_up_clear,reference%sw_up_clear,prior(:,:,8),first,last)
    call check_profile('sw_dn_clear',flux%sw_dn_clear,reference%sw_dn_clear,prior(:,:,9),first,last)
    call check_profile('sw_dn_direct_clear',flux%sw_dn_direct_clear,reference%sw_dn_direct_clear,prior(:,:,10),first,last)
    call check_cover('lw_cover',flux%cloud_cover_lw,reference%cloud_cover_lw,prior_cover(:,1),first,last)
    call check_cover('sw_cover',flux%cloud_cover_sw,reference%cloud_cover_sw,prior_cover(:,2),first,last)
  end subroutine check_block

  subroutine check_profile(name,actual,expected,prior,first,last)
    character(*), intent(in) :: name
    integer, intent(in) :: first,last
    real(jprb), intent(in) :: actual(:,:),expected(:,:),prior(:,:)
    real(jprb) :: difference
    if (.not. all(ieee_is_finite(actual(first:last,:))) .or. &
         & .not. all(ieee_is_finite(expected(first:last,:)))) error stop 'nonfinite profile'
    difference = maxval(abs(actual(first:last,:)-expected(first:last,nlev+1:1:-1)))
    if (difference > tolerance*max(1.0_jprb,maxval(abs(expected(first:last,:))))) then
      print *, trim(name), first,last,difference
      error stop 'profile mismatch'
    end if
    if (any(actual(1:first-1,:) /= prior(1:first-1,:)) .or. &
         & any(actual(last+1:ncol,:) /= prior(last+1:ncol,:))) error stop 'profile outside block'
  end subroutine check_profile

  subroutine check_cover(name,actual,expected,prior,first,last)
    character(*), intent(in) :: name
    integer, intent(in) :: first,last
    real(jprb), intent(in) :: actual(:),expected(:),prior(:)
    if (.not. all(ieee_is_finite(actual(first:last))) .or. &
         & .not. all(ieee_is_finite(expected(first:last)))) error stop 'nonfinite cover'
    if (maxval(abs(actual(first:last)-expected(first:last))) > tolerance) then
      print *, trim(name), first,last
      error stop 'cover mismatch'
    end if
    if (any(actual(1:first-1) /= prior(1:first-1)) .or. &
         & any(actual(last+1:ncol) /= prior(last+1:ncol))) error stop 'cover outside block'
  end subroutine check_cover
end program reverse_ecckd_test
