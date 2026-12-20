! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
program reverse_cloud_cover
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use parkind1, only : jprb
  use radiation_interface, only : radiation
  use radiation_config, only : config_type, IGasModelMonochromatic, &
       & ISolverTripleclouds, ISolverSpartacus, ISolverMcICA, ISolverCloudless, ISolverHomogeneous
  use radiation_monochromatic, only : setup_gas_optics
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_gas, only : gas_type
  use radiation_cloud, only : cloud_type
  use radiation_aerosol, only : aerosol_type
  use radiation_flux, only : flux_type
  implicit none

  integer, parameter :: ncol=15, nlev=2
  real(jprb), parameter :: sentinel_sw=-21.0_jprb, sentinel_lw=-32.0_jprb
  real(jprb), parameter :: tolerance=100.0_jprb*epsilon(1.0_jprb)
  type(config_type) :: config
  type(single_level_type) :: single
  type(thermodynamics_type) :: thermo
  type(gas_type) :: gas
  type(cloud_type) :: cloud
  type(aerosol_type) :: aerosol
  type(flux_type) :: flux
  real(jprb) :: expected(ncol), c1, c2
  real(jprb) :: sw_up_rev(ncol,nlev+1), sw_dn_rev(ncol,nlev+1)
  real(jprb) :: lw_up_rev(ncol,nlev+1), lw_dn_rev(ncol,nlev+1)
  real(jprb) :: derivative_rev(ncol,nlev+1)
  integer :: jcol
  character(len=80) :: argument

  config%i_gas_model_sw = IGasModelMonochromatic
  config%i_gas_model_lw = IGasModelMonochromatic
  config%i_solver_sw = ISolverTripleclouds
  config%i_solver_lw = ISolverTripleclouds
  config%do_lw_cloud_scattering = .false.
  config%do_lw_aerosol_scattering = .false.
  config%use_canopy_full_spectrum_sw = .true.
  config%use_canopy_full_spectrum_lw = .true.
  config%mono_lw_total_od = 1.0_jprb
  config%mono_sw_total_od = 0.1_jprb
  config%iverbose = 0
  ! Use the public monochromatic optics setup and full-spectrum surface
  ! inputs; no external gas or cloud lookup tables are needed.
  call setup_gas_optics(config, '.')
  config%n_g_lw_if_scattering = 0
  config%n_bands_lw_if_scattering = 0
  call single%allocate(ncol,1,1,use_sw_albedo_direct=.true.)
  single%cos_sza = 0.6_jprb
  single%cos_sza(7) = -0.2_jprb
  single%cos_sza(9) = 0.0_jprb
  single%skin_temperature = 290.0_jprb
  single%sw_albedo = 0.15_jprb
  single%sw_albedo_direct = 0.15_jprb
  single%lw_emissivity = 0.98_jprb
  single%iseed = 42
  call thermo%allocate(ncol,nlev)
  thermo%pressure_hl(:,1) = 100000.0_jprb
  thermo%pressure_hl(:,2) = 60000.0_jprb
  thermo%pressure_hl(:,3) = 20000.0_jprb
  thermo%temperature_hl(:,1) = 285.0_jprb
  thermo%temperature_hl(:,2) = 260.0_jprb
  thermo%temperature_hl(:,3) = 235.0_jprb
  call gas%allocate(ncol,nlev)
  call cloud%allocate(ncol,nlev)
  cloud%q_liq = 0.0001_jprb
  cloud%q_ice = 0.0_jprb
  cloud%re_liq = 10.0e-6_jprb
  cloud%re_ice = 30.0e-6_jprb
  cloud%fractional_std = 0.0_jprb
  cloud%overlap_param = 0.5_jprb
  do jcol=1,ncol
    c1 = 0.1_jprb + real(jcol,jprb)*0.01_jprb
    c2 = 0.4_jprb + real(jcol,jprb)*0.01_jprb
    cloud%fraction(jcol,1) = c1
    cloud%fraction(jcol,2) = c2
    ! Half maximum overlap, half random overlap for two layers.
    expected(jcol) = 0.5_jprb*max(c1,c2) + 0.5_jprb*(c1+c2-c1*c2)
  end do
  cloud%fraction(8,:) = 0.0_jprb
  expected(8) = 0.0_jprb
  call flux%allocate(config,1,ncol,nlev)

  ! Manual, unwaived reproducer for the separate whole-flux native block
  ! issue documented in KNOWN_ISSUES.md. It is not a normal CTest case.
  call get_command_argument(1,argument)
  if (trim(argument)=='whole_flux_block_native') then
    call flux%deallocate()
    config%do_sw = .false.
    call flux%allocate(config,5,11,nlev)
    thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
    thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
    cloud%fraction = cloud%fraction(:,nlev:1:-1)
    call run_block(5,11)
    stop
  end if

  ! A non-one-based temporary is created even with a full-sized caller flux.
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call run_block(5,11)
  call check_range(5,11)
  if (any(flux%cloud_cover_sw(1:4)/=sentinel_sw) .or. &
       & any(flux%cloud_cover_sw(12:15)/=sentinel_sw)) error stop 'SW outside block'
  if (any(flux%cloud_cover_lw(1:4)/=sentinel_lw) .or. &
       & any(flux%cloud_cover_lw(12:15)/=sentinel_lw)) error stop 'LW outside block'

  call run_block(1,4)
  call run_block(12,15)
  call check_range(1,ncol)

  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call run_block(1,ncol)
  call check_range(1,ncol)

  ! Compare broadband profiles with the same physical inputs in the
  ! native vertical order, without relying on native partial-block cover.
  sw_up_rev = flux%sw_up(:,nlev+1:1:-1)
  sw_dn_rev = flux%sw_dn(:,nlev+1:1:-1)
  lw_up_rev = flux%lw_up(:,nlev+1:1:-1)
  lw_dn_rev = flux%lw_dn(:,nlev+1:1:-1)
  thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
  thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
  cloud%fraction = cloud%fraction(:,nlev:1:-1)
  call run_block(1,ncol)
  if (.not. all(ieee_is_finite(sw_up_rev)) .or. .not. all(ieee_is_finite(flux%sw_up))) &
       & error stop 'nonfinite SW up profile'
  if (.not. all(ieee_is_finite(sw_dn_rev)) .or. .not. all(ieee_is_finite(flux%sw_dn))) &
       & error stop 'nonfinite SW down profile'
  if (.not. all(ieee_is_finite(lw_up_rev)) .or. .not. all(ieee_is_finite(flux%lw_up))) &
       & error stop 'nonfinite LW up profile'
  if (.not. all(ieee_is_finite(lw_dn_rev)) .or. .not. all(ieee_is_finite(flux%lw_dn))) &
       & error stop 'nonfinite LW down profile'
  if (maxval(abs(flux%sw_up-sw_up_rev))>tolerance*max(1.0_jprb,maxval(abs(sw_up_rev)))) &
       & error stop 'SW up profile reversal'
  if (maxval(abs(flux%sw_dn-sw_dn_rev))>tolerance*max(1.0_jprb,maxval(abs(sw_dn_rev)))) &
       & error stop 'SW down profile reversal'
  if (maxval(abs(flux%lw_up-lw_up_rev))>tolerance*max(1.0_jprb,maxval(abs(lw_up_rev)))) &
       & error stop 'LW up profile reversal'
  if (maxval(abs(flux%lw_dn-lw_dn_rev))>tolerance*max(1.0_jprb,maxval(abs(lw_dn_rev)))) &
       & error stop 'LW down profile reversal'
  thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
  thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
  cloud%fraction = cloud%fraction(:,nlev:1:-1)

  ! SPARTACUS uses the same overlap diagnostic in both bands.
  config%i_solver_sw = ISolverSpartacus
  config%i_solver_lw = ISolverSpartacus
  config%do_3d_effects = .false.
  config%do_lw_side_emissivity = .false.
  config%do_lw_derivatives = .true.
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call run_block(5,11)
  call check_range(5,11)
  if (any(flux%cloud_cover_sw(1:4)/=sentinel_sw) .or. &
       & any(flux%cloud_cover_sw(12:15)/=sentinel_sw)) error stop 'SPARTACUS SW outside block'
  if (any(flux%cloud_cover_lw(1:4)/=sentinel_lw) .or. &
       & any(flux%cloud_cover_lw(12:15)/=sentinel_lw)) error stop 'SPARTACUS LW outside block'
  allocate(cloud%inv_cloud_effective_size(ncol,nlev))
  cloud%inv_cloud_effective_size = 1.0e-4_jprb
  config%do_3d_effects = .true.
  call run_block(5,11)
  call check_range(5,11)
  config%do_3d_effects = .false.
  deallocate(cloud%inv_cloud_effective_size)

  ! McICA diagnoses the same two-layer cover in daylight but does not
  ! write shortwave cover at night. Its optical-depth sampling is seeded.
  call config%pdf_sampler%setup('data/mcica_gamma.nc', iverbose=0)
  config%i_solver_sw = ISolverMcICA
  config%i_solver_lw = ISolverMcICA
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call run_block(5,11)
  do jcol=5,11
    if (.not. ieee_is_finite(flux%cloud_cover_lw(jcol))) error stop 'nonfinite McICA LW cover'
    if (abs(flux%cloud_cover_lw(jcol)-expected(jcol))>tolerance) error stop 'McICA LW cover'
    if (jcol==7 .or. jcol==9) then
      if (flux%cloud_cover_sw(jcol)/=sentinel_sw) error stop 'McICA nighttime cover'
    else
      if (.not. ieee_is_finite(flux%cloud_cover_sw(jcol))) error stop 'nonfinite McICA SW cover'
      if (abs(flux%cloud_cover_sw(jcol)-expected(jcol))>tolerance) error stop 'McICA SW cover'
    end if
  end do
  if (any(flux%cloud_cover_sw(1:4)/=sentinel_sw) .or. &
       & any(flux%cloud_cover_sw(12:15)/=sentinel_sw)) error stop 'McICA SW outside block'
  if (any(flux%cloud_cover_lw(1:4)/=sentinel_lw) .or. &
       & any(flux%cloud_cover_lw(12:15)/=sentinel_lw)) error stop 'McICA LW outside block'
  config%do_lw_derivatives = .false.

  ! Reverse copies the active derivative half-levels back. Compare to a
  ! native-order calculation with a valid, globally based output pointer.
  config%i_solver_sw = ISolverTripleclouds
  config%i_solver_lw = ISolverTripleclouds
  config%do_lw_derivatives = .true.
  allocate(flux%lw_derivatives(ncol,nlev+1))
  flux%lw_derivatives = sentinel_lw
  call run_block(5,11)
  call check_range(5,11)
  derivative_rev = flux%lw_derivatives
  if (.not. all(ieee_is_finite(derivative_rev(5:11,:)))) error stop 'nonfinite reverse derivative'
  if (any(derivative_rev(1:4,:)/=sentinel_lw) .or. &
       & any(derivative_rev(12:ncol,:)/=sentinel_lw)) error stop 'reverse derivative outside block'
  thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
  thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
  cloud%fraction = cloud%fraction(:,nlev:1:-1)
  flux%lw_derivatives = sentinel_lw
  call run_block(5,11)
  if (.not. all(ieee_is_finite(flux%lw_derivatives(5:11,:)))) error stop 'nonfinite native derivative'
  if (maxval(abs(flux%lw_derivatives(5:11,:)-derivative_rev(5:11,nlev+1:1:-1)))>tolerance) &
       & error stop 'derivative reversal'
  thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
  thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
  cloud%fraction = cloud%fraction(:,nlev:1:-1)
  config%do_lw_derivatives = .false.

  config%do_sw = .false.
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call seed_broadband()
  call run_block(5,11)
  if (any(flux%cloud_cover_sw/=sentinel_sw)) error stop 'disabled SW cover'
  if (any(abs(flux%cloud_cover_lw(5:11)-expected(5:11))>tolerance)) error stop 'enabled LW cover'
  call check_sw_preserved(1,ncol)
  call check_lw_preserved(1,4)
  call check_lw_preserved(12,ncol)
  if (any(flux%lw_up(5:11,:)==-201.0_jprb) .or. &
       & any(flux%lw_dn(5:11,:)==-202.0_jprb) .or. &
       & any(flux%lw_up_clear(5:11,:)==-203.0_jprb) .or. &
       & any(flux%lw_dn_clear(5:11,:)==-204.0_jprb)) error stop 'enabled LW broadband not written'
  config%do_sw = .true.
  config%do_lw = .false.
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call seed_broadband()
  call run_block(5,11)
  if (any(flux%cloud_cover_lw/=sentinel_lw)) error stop 'disabled LW cover'
  if (any(abs(flux%cloud_cover_sw(5:11)-expected(5:11))>tolerance)) error stop 'enabled SW cover'
  call check_lw_preserved(1,ncol)
  call check_sw_preserved(1,4)
  call check_sw_preserved(12,ncol)
  if (any(flux%sw_up(5:11,:)==-101.0_jprb) .or. &
       & any(flux%sw_dn(5:11,:)==-102.0_jprb) .or. &
       & any(flux%sw_dn_direct(5:11,:)==-103.0_jprb) .or. &
       & any(flux%sw_up_clear(5:11,:)==-104.0_jprb) .or. &
       & any(flux%sw_dn_clear(5:11,:)==-105.0_jprb) .or. &
       & any(flux%sw_dn_direct_clear(5:11,:)==-106.0_jprb)) error stop 'enabled SW broadband not written'
  config%do_lw = .true.

  ! The overlap solvers support an absent optional cover pointer.
  deallocate(flux%cloud_cover_sw)
  flux%cloud_cover_lw = sentinel_lw
  call run_block(5,11)
  if (associated(flux%cloud_cover_sw)) error stop 'SW cover unexpectedly associated'
  if (any(abs(flux%cloud_cover_lw(5:11)-expected(5:11))>tolerance)) error stop 'LW cover with absent SW'
  allocate(flux%cloud_cover_sw(ncol))
  flux%cloud_cover_sw = sentinel_sw
  deallocate(flux%cloud_cover_lw)
  call run_block(5,11)
  if (associated(flux%cloud_cover_lw)) error stop 'LW cover unexpectedly associated'
  if (any(abs(flux%cloud_cover_sw(5:11)-expected(5:11))>tolerance)) error stop 'SW cover with absent LW'
  allocate(flux%cloud_cover_lw(ncol))

  ! No-writing solvers must not replace caller data with the temporary's -1.
  config%i_solver_sw = ISolverCloudless
  config%i_solver_lw = ISolverCloudless
  config%do_clouds = .false.
  config%do_lw_derivatives = .true.
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call run_block(5,11)
  if (any(flux%cloud_cover_sw/=sentinel_sw)) error stop 'cloudless SW cover'
  if (any(flux%cloud_cover_lw/=sentinel_lw)) error stop 'cloudless LW cover'

  config%i_solver_sw = ISolverHomogeneous
  config%i_solver_lw = ISolverHomogeneous
  config%do_clouds = .true.
  cloud%fraction = 1.0_jprb
  call run_block(5,11)
  if (any(flux%cloud_cover_sw/=sentinel_sw)) error stop 'homogeneous SW cover'
  if (any(flux%cloud_cover_lw/=sentinel_lw)) error stop 'homogeneous LW cover'
  config%do_lw_derivatives = .false.

  ! The flux allocator also permits a genuinely block-sized caller.
  do jcol=1,ncol
    cloud%fraction(jcol,1) = 0.1_jprb + real(jcol,jprb)*0.01_jprb
    cloud%fraction(jcol,2) = 0.4_jprb + real(jcol,jprb)*0.01_jprb
  end do
  cloud%fraction(8,:) = 0.0_jprb
  config%i_solver_sw = ISolverTripleclouds
  config%i_solver_lw = ISolverTripleclouds
  call flux%deallocate()
  call flux%allocate(config,5,11,nlev)
  flux%cloud_cover_sw = sentinel_sw
  flux%cloud_cover_lw = sentinel_lw
  call run_block(5,11)
  call check_range(5,11)

contains
  subroutine seed_broadband()
    ! All arrays are associated by the initial flux allocation. Distinct
    ! initialized sentinels make disabled-band and outside-block checks valid.
    flux%sw_up = -101.0_jprb
    flux%sw_dn = -102.0_jprb
    flux%sw_dn_direct = -103.0_jprb
    flux%sw_up_clear = -104.0_jprb
    flux%sw_dn_clear = -105.0_jprb
    flux%sw_dn_direct_clear = -106.0_jprb
    flux%lw_up = -201.0_jprb
    flux%lw_dn = -202.0_jprb
    flux%lw_up_clear = -203.0_jprb
    flux%lw_dn_clear = -204.0_jprb
  end subroutine seed_broadband

  subroutine check_sw_preserved(first,last)
    integer, intent(in) :: first,last
    if (any(flux%sw_up(first:last,:)/=-101.0_jprb) .or. &
         & any(flux%sw_dn(first:last,:)/=-102.0_jprb) .or. &
         & any(flux%sw_dn_direct(first:last,:)/=-103.0_jprb) .or. &
         & any(flux%sw_up_clear(first:last,:)/=-104.0_jprb) .or. &
         & any(flux%sw_dn_clear(first:last,:)/=-105.0_jprb) .or. &
         & any(flux%sw_dn_direct_clear(first:last,:)/=-106.0_jprb)) error stop 'SW broadband changed'
  end subroutine check_sw_preserved

  subroutine check_lw_preserved(first,last)
    integer, intent(in) :: first,last
    if (any(flux%lw_up(first:last,:)/=-201.0_jprb) .or. &
         & any(flux%lw_dn(first:last,:)/=-202.0_jprb) .or. &
         & any(flux%lw_up_clear(first:last,:)/=-203.0_jprb) .or. &
         & any(flux%lw_dn_clear(first:last,:)/=-204.0_jprb)) error stop 'LW broadband changed'
  end subroutine check_lw_preserved

  subroutine run_block(first,last)
    integer, intent(in) :: first,last
    call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,flux)
  end subroutine run_block

  subroutine check_range(first,last)
    integer, intent(in) :: first,last
    integer :: j
    do j=first,last
      if (.not. ieee_is_finite(flux%cloud_cover_sw(j))) error stop 'nonfinite SW cover'
      if (.not. ieee_is_finite(flux%cloud_cover_lw(j))) error stop 'nonfinite LW cover'
      if (abs(flux%cloud_cover_sw(j)-expected(j))>tolerance) then
        print *, 'SW mismatch', j, flux%cloud_cover_sw(j), expected(j)
        error stop 'SW cover'
      end if
      if (abs(flux%cloud_cover_lw(j)-expected(j))>tolerance) then
        print *, 'LW mismatch', j, flux%cloud_cover_lw(j), expected(j)
        error stop 'LW cover'
      end if
    end do
  end subroutine check_range
end program reverse_cloud_cover
