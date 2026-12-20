! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
program lw_derivative_blocks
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
  integer, parameter :: ncol=15, nlev=2, first=5, last=11
  real(jprb), parameter :: tol=500.0_jprb*epsilon(1.0_jprb), fd_tol=0.002_jprb
  real(jprb), parameter :: perturbations(5) = [4.0_jprb,2.0_jprb,1.0_jprb,0.5_jprb,0.25_jprb]
  type(config_type) :: config
  type(single_level_type) :: single
  type(thermodynamics_type) :: thermo
  type(gas_type) :: gas
  type(cloud_type) :: cloud
  type(aerosol_type) :: aerosol
  type(flux_type) :: flux
  real(jprb) :: reference(ncol,nlev+1), plus(ncol,nlev+1), minus(ncol,nlev+1)
  real(jprb) :: old_values(ncol,nlev+1), fd(ncol,nlev+1)
  real(jprb) :: denominator, min_relative_gap, scale, abs_error, rel_error
  integer :: jcol, jsolver, iorder, jstep
  integer, parameter :: solvers(5) = [ISolverCloudless, ISolverHomogeneous, &
       & ISolverTripleclouds, ISolverSpartacus, ISolverMcICA]

  config%i_gas_model_sw = IGasModelMonochromatic
  config%i_gas_model_lw = IGasModelMonochromatic
  config%do_sw = .false.
  config%do_lw = .true.
  config%do_lw_derivatives = .true.
  config%do_lw_cloud_scattering = .false.
  config%do_lw_aerosol_scattering = .false.
  config%do_3d_effects = .false.
  config%do_lw_side_emissivity = .false.
  config%use_canopy_full_spectrum_sw = .true.
  config%use_canopy_full_spectrum_lw = .true.
  config%mono_lw_total_od = 1.0_jprb
  config%mono_sw_total_od = 0.1_jprb
  config%iverbose = 0
  call setup_gas_optics(config,'.')
  config%n_g_lw_if_scattering = 0
  config%n_bands_lw_if_scattering = 0
  call config%pdf_sampler%setup('data/mcica_gamma.nc', iverbose=0)
  call single%allocate(ncol,1,1,use_sw_albedo_direct=.true.)
  single%cos_sza = 0.6_jprb
  single%skin_temperature = 290.0_jprb
  single%sw_albedo = 0.15_jprb
  single%sw_albedo_direct = 0.15_jprb
  single%lw_emissivity = 1.0_jprb
  single%iseed = 42
  call thermo%allocate(ncol,nlev)
  thermo%pressure_hl(:,1) = 20000.0_jprb
  thermo%pressure_hl(:,2) = 60000.0_jprb
  thermo%pressure_hl(:,3) = 100000.0_jprb
  thermo%temperature_hl(:,1) = 235.0_jprb
  thermo%temperature_hl(:,2) = 260.0_jprb
  thermo%temperature_hl(:,3) = 285.0_jprb
  call gas%allocate(ncol,nlev)
  call cloud%allocate(ncol,nlev)
  ! Keep atmospheric transmission measurable in the fixed-shape oracle.
  cloud%q_liq = 0.000001_jprb
  cloud%q_ice = 0.0_jprb
  cloud%re_liq = 10.0e-6_jprb
  cloud%re_ice = 30.0e-6_jprb
  cloud%fractional_std = 0.0_jprb
  cloud%overlap_param = 0.5_jprb
  call flux%allocate(config,1,ncol,nlev)

  do jsolver=1,size(solvers)
    config%i_solver_lw = solvers(jsolver)
    config%do_clouds = config%i_solver_lw /= ISolverCloudless
    cloud%q_liq = 0.000001_jprb
    do jcol=1,ncol
      cloud%fraction(jcol,1) = 0.15_jprb + 0.01_jprb*real(jcol,jprb)
      cloud%fraction(jcol,2) = 0.45_jprb + 0.01_jprb*real(jcol,jprb)
    end do
    if (config%i_solver_lw == ISolverHomogeneous) cloud%fraction = 1.0_jprb
    if (config%i_solver_lw == ISolverCloudless) then
      cloud%fraction = 0.0_jprb
      cloud%q_liq = 0.0_jprb
    end if
    if (config%i_solver_lw == ISolverMcICA .or. config%i_solver_lw == ISolverTripleclouds &
         & .or. config%i_solver_lw == ISolverSpartacus) then
      cloud%fraction(8,:) = 0.0_jprb
      cloud%q_liq(8,:) = 0.0_jprb
    end if
    print *, 'LW solver', config%i_solver_lw

    ! Global storage: full run, individual-column reference, then disjoint blocks.
    call seed_global()
    call run(1,ncol)
    reference = flux%lw_derivatives
    call check_finite(reference,'full')
    call check_finite(flux%lw_up,'LW up')
    call check_finite(flux%lw_dn,'LW down')
    call seed_global()
    do jcol=1,ncol
      call run(jcol,jcol)
    end do
    call compare(flux%lw_derivatives,reference,'individual columns')
    call seed_global()
    old_values = flux%lw_derivatives
    call run(first,last)
    call compare(flux%lw_derivatives(first:last,:),reference(first:last,:),'global middle')
    call compare(flux%lw_derivatives(1:first-1,:),old_values(1:first-1,:),'global prefix')
    call compare(flux%lw_derivatives(last+1:ncol,:),old_values(last+1:ncol,:),'global suffix')
    call run(1,first-1)
    call run(last+1,ncol)
    call compare(flux%lw_derivatives,reference,'disjoint blocks')

    call reverse_inputs()
    call seed_global()
    call run(1,ncol)
    call compare(flux%lw_derivatives,reference(:,nlev+1:1:-1),'reverse full')
    call seed_global()
    old_values = flux%lw_derivatives
    call run(first,last)
    call compare(flux%lw_derivatives(first:last,:),reference(first:last,nlev+1:1:-1),'reverse global middle')
    call compare(flux%lw_derivatives(1:first-1,:),old_values(1:first-1,:),'reverse global prefix')
    call compare(flux%lw_derivatives(last+1:ncol,:),old_values(last+1:ncol,:),'reverse global suffix')
    call reverse_inputs()

    ! Fixed spectral shape: this is a single-g-point, no-scattering,
    ! unit-emissivity experiment, NOT a generic temperature derivative.
    if (any(reference <= tiny(1.0_jprb))) error stop 'nonpositive fixed-shape reference'
    do jstep=1,size(perturbations)
      single%skin_temperature = 290.0_jprb + perturbations(jstep)
      call run(1,ncol)
      plus = flux%lw_up
      single%skin_temperature = 290.0_jprb - perturbations(jstep)
      call run(1,ncol)
      minus = flux%lw_up
      single%skin_temperature = 290.0_jprb
      call check_finite(plus,'positive perturbation LW up')
      call check_finite(minus,'negative perturbation LW up')
      min_relative_gap = huge(1.0_jprb)
      do jcol=1,ncol
        denominator = plus(jcol,nlev+1)-minus(jcol,nlev+1)
        scale = max(abs(plus(jcol,nlev+1)),abs(minus(jcol,nlev+1)))
        if (denominator <= 32.0_jprb*epsilon(1.0_jprb)*scale) &
             & error stop 'nonpositive or unresolved surface flux change'
        min_relative_gap = min(min_relative_gap,denominator/scale)
        fd(jcol,:) = (plus(jcol,:)-minus(jcol,:))/denominator
      end do
      call check_finite(fd,'finite difference')
      abs_error = maxval(abs(fd-reference))
      rel_error = maxval(abs(fd-reference)/abs(reference))
      print '(a,i0,a,f6.2,a,es14.6,a,es14.6,a,es14.6)', &
           & 'FD solver=',config%i_solver_lw,' deltaK=',perturbations(jstep), &
           & ' max_abs=',abs_error,' max_rel=',rel_error,' min_gap=',min_relative_gap
      if (abs_error>fd_tol) error stop 'finite-difference derivative'
    end do

    ! Only this pointer is block-sized; every other flux pointer remains 1:ncol.
    deallocate(flux%lw_derivatives)
    allocate(flux%lw_derivatives(first:last,nlev+1))
    ! Its active values are undefined: the calculation must not read them.
    call run(first,last)
    call check_finite(flux%lw_derivatives,'block pointer')
    call compare(flux%lw_derivatives,reference(first:last,:),'block pointer')

    ! Reverse output must match native output from the valid block pointer.
    call reverse_inputs()
    flux%lw_derivatives = -48.0_jprb
    call run(first,last)
    call compare(flux%lw_derivatives,reference(first:last,nlev+1:1:-1),'reverse block pointer')
    call reverse_inputs()
    deallocate(flux%lw_derivatives)
    allocate(flux%lw_derivatives(1:ncol,nlev+1))

    ! Disabled derivatives and disabled LW preserve the associated pointer in
    ! both orders. An absent pointer is tolerated here only on reverse input.
    do iorder=1,2
      call seed_global()
      old_values = flux%lw_derivatives
      config%do_lw_derivatives = .false.
      call run(first,last)
      call compare(flux%lw_derivatives,old_values,'disabled derivatives')
      config%do_lw_derivatives = .true.
      config%do_lw = .false.
      call run(first,last)
      call compare(flux%lw_derivatives,old_values,'disabled LW')
      config%do_lw = .true.
      call reverse_inputs()
    end do
    call reverse_inputs()
    deallocate(flux%lw_derivatives)
    call run(first,last)
    if (associated(flux%lw_derivatives)) error stop 'reverse unexpectedly associated pointer'
    call reverse_inputs()
    allocate(flux%lw_derivatives(1:ncol,nlev+1))
  end do

contains
  subroutine run(istart,iend)
    integer, intent(in) :: istart,iend
    single%iseed = 42
    call radiation(ncol,nlev,istart,iend,config,single,thermo,gas,cloud,aerosol,flux)
  end subroutine run

  subroutine seed_global()
    integer :: jc
    do jc=1,ncol
      flux%lw_derivatives(jc,:) = -real(jc+50,jprb)
    end do
  end subroutine seed_global

  subroutine reverse_inputs()
    thermo%pressure_hl = thermo%pressure_hl(:,nlev+1:1:-1)
    thermo%temperature_hl = thermo%temperature_hl(:,nlev+1:1:-1)
    cloud%fraction = cloud%fraction(:,nlev:1:-1)
  end subroutine reverse_inputs

  subroutine check_finite(value,label)
    real(jprb), intent(in) :: value(:,:)
    character(*), intent(in) :: label
    if (.not. all(ieee_is_finite(value))) then
      print *, 'nonfinite', label
      error stop 'nonfinite derivative'
    end if
  end subroutine check_finite

  subroutine compare(value,expected,label)
    real(jprb), intent(in) :: value(:,:),expected(:,:)
    character(*), intent(in) :: label
    call check_finite(value,label)
    call check_finite(expected,'comparison reference')
    if (maxval(abs(value-expected))>tol) then
      print *, label, 'max difference',maxval(abs(value-expected))
      error stop 'derivative comparison'
    end if
  end subroutine compare
end program lw_derivative_blocks
