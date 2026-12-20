! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
program native_cover_solver_blocks
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use parkind1, only : jprb
  use radiation_interface, only : setup_radiation, radiation
  use radiation_config, only : config_type, IGasModelECCKD, ISolverTripleclouds, ISolverSpartacus
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_gas, only : gas_type, IVolumeMixingRatio
  use radiation_gas_constants, only : IH2O, ICO2, IO3, ICH4, IN2O
  use radiation_cloud, only : cloud_type
  use radiation_aerosol, only : aerosol_type
  use radiation_flux, only : flux_type
  use radiation_tripleclouds_sw, only : solver_tripleclouds_sw
  use radiation_tripleclouds_lw, only : solver_tripleclouds_lw
  use radiation_spartacus_sw, only : solver_spartacus_sw
  use radiation_spartacus_lw, only : solver_spartacus_lw
  implicit none
  integer, parameter :: ncol=15,nlev=2,first=5,last=11
  integer, parameter :: solvers(2)=[ISolverTripleclouds,ISolverSpartacus]
  real(jprb), parameter :: sentinel=-999.0_jprb, tol=100.0_jprb*epsilon(1.0_jprb)
  type(config_type) :: config
  type(single_level_type) :: single
  type(thermodynamics_type) :: thermo
  type(gas_type) :: gas
  type(cloud_type) :: cloud
  type(aerosol_type) :: aerosol
  type(flux_type) :: ref, global, block
  real(jprb) :: water(ncol,nlev), ozone(ncol,nlev)
  real(jprb), target :: sw_back(2*ncol+2), lw_back(2*ncol+2)
  integer :: jc, js, jb

  config%i_gas_model_sw = IGasModelECCKD
  config%i_gas_model_lw = IGasModelECCKD
  config%directory_name = 'data'
  config%use_general_cloud_optics = .true.
  config%do_lw_cloud_scattering = .false.
  config%do_lw_aerosol_scattering = .false.
  config%do_lw_derivatives = .true.
  config%do_3d_effects = .false.
  config%do_lw_side_emissivity = .false.
  config%do_clear = .true.
  config%do_sw_direct = .true.
  config%iverbose = 0
  config%iverbosesetup = 0
  call setup_radiation(config)
  if (config%n_g_sw<=0 .or. config%n_g_lw<=0) error stop 'ecCKD g-point counts must be positive'
  call single%allocate(ncol,1,1,use_sw_albedo_direct=.true.)
  single%sw_albedo = 0.15_jprb
  single%sw_albedo_direct = 0.15_jprb
  single%lw_emissivity = 0.98_jprb
  single%iseed = 42
  call thermo%allocate(ncol,nlev)
  call gas%allocate(ncol,nlev)
  call cloud%allocate(ncol,nlev)
  do jc=1,ncol
    single%cos_sza(jc) = 0.4_jprb+0.02_jprb*real(jc,jprb)
    single%skin_temperature(jc) = 280.0_jprb+real(jc,jprb)
    thermo%pressure_hl(jc,:) = [20000.0_jprb,60000.0_jprb,100000.0_jprb]-10.0_jprb*real(jc,jprb)
    thermo%temperature_hl(jc,:) = [235.0_jprb,260.0_jprb,285.0_jprb]+0.1_jprb*real(jc,jprb)
    water(jc,:) = [0.001_jprb,0.01_jprb]*(1.0_jprb+0.01_jprb*real(jc,jprb))
    ozone(jc,:) = [1.0e-6_jprb,0.1e-6_jprb]*(1.0_jprb+0.01_jprb*real(jc,jprb))
    cloud%fraction(jc,:) = [0.4_jprb,0.1_jprb]+0.01_jprb*real(jc,jprb)
    cloud%q_liq(jc,:) = [0.00004_jprb,0.0001_jprb]*(1.0_jprb+0.01_jprb*real(jc,jprb))
    cloud%re_liq(jc,:) = [12.0e-6_jprb,10.0e-6_jprb]
  end do
  cloud%fraction(8,:) = 0.0_jprb
  call gas%put(IH2O,IVolumeMixingRatio,water)
  call gas%put(IO3,IVolumeMixingRatio,ozone)
  call gas%put_well_mixed(ICO2,IVolumeMixingRatio,420.0e-6_jprb)
  call gas%put_well_mixed(ICH4,IVolumeMixingRatio,1.8e-6_jprb)
  call gas%put_well_mixed(IN2O,IVolumeMixingRatio,0.33e-6_jprb)
  cloud%q_ice = 0.0_jprb
  cloud%re_ice = 30.0e-6_jprb
  cloud%fractional_std = 0.0_jprb
  cloud%overlap_param = 0.5_jprb
  call ref%allocate(config,1,ncol,nlev)
  call global%allocate(config,1,ncol,nlev)
  call check_empty_solver()

  do js=1,size(solvers)
    config%i_solver_sw = solvers(js)
    config%i_solver_lw = solvers(js)
    do jb=0,1
      config%use_beta_overlap = jb == 1
      print *, 'native solver, beta:',solvers(js),config%use_beta_overlap
      call seed_profiles(ref)
      ref%cloud_cover_sw = sentinel
      ref%cloud_cover_lw = sentinel
      call radiation(ncol,nlev,1,ncol,config,single,thermo,gas,cloud,aerosol,ref)
      call check_flux(ref,1,ncol)
      if (abs(ref%cloud_cover_lw(5)-ref%cloud_cover_lw(11)) < 100.0_jprb*epsilon(1.0_jprb)) &
           & error stop 'cover reference does not distinguish columns'
      global%cloud_cover_sw = sentinel
      global%cloud_cover_lw = sentinel
      call seed_profiles(global)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
      call check_flux(global,first,last)
      if (any(global%cloud_cover_sw(1:first-1)/=sentinel) .or. &
           & any(global%cloud_cover_sw(last+1:ncol)/=sentinel) .or. &
           & any(global%cloud_cover_lw(1:first-1)/=sentinel) .or. &
           & any(global%cloud_cover_lw(last+1:ncol)/=sentinel)) error stop 'cover outside block'
      if (any(global%sw_up(1:first-1,:)/=sentinel) .or. any(global%sw_up(last+1:ncol,:)/=sentinel) .or. &
           & any(global%sw_dn(1:first-1,:)/=sentinel) .or. any(global%sw_dn(last+1:ncol,:)/=sentinel) .or. &
           & any(global%lw_up(1:first-1,:)/=sentinel) .or. any(global%lw_up(last+1:ncol,:)/=sentinel) .or. &
           & any(global%lw_dn(1:first-1,:)/=sentinel) .or. any(global%lw_dn(last+1:ncol,:)/=sentinel) .or. &
           & any(global%lw_derivatives(1:first-1,:)/=sentinel) .or. &
           & any(global%lw_derivatives(last+1:ncol,:)/=sentinel)) error stop 'profile outside block'

      ! A wider non-one-based cover tests that scratch copy-back does not
      ! read or overwrite inactive elements of the caller's target.
      deallocate(global%cloud_cover_sw,global%cloud_cover_lw)
      allocate(global%cloud_cover_sw(3:13),global%cloud_cover_lw(3:13))
      global%cloud_cover_sw = sentinel
      global%cloud_cover_lw = sentinel
      call seed_profiles(global)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
      call check_flux(global,first,last)
      if (any(global%cloud_cover_sw(3:4)/=sentinel) .or. any(global%cloud_cover_sw(12:13)/=sentinel) .or. &
           & any(global%cloud_cover_lw(3:4)/=sentinel) .or. any(global%cloud_cover_lw(12:13)/=sentinel)) &
           & error stop 'non-one-based cover outside block'

      ! Only two inactive elements are defined. Neither the active values nor
      ! the other inactive values may be read before they are defined.
      deallocate(global%cloud_cover_sw,global%cloud_cover_lw)
      allocate(global%cloud_cover_sw(3:13),global%cloud_cover_lw(3:13))
      global%cloud_cover_sw(3) = sentinel
      global%cloud_cover_sw(13) = sentinel
      global%cloud_cover_lw(3) = sentinel
      global%cloud_cover_lw(13) = sentinel
      call seed_profiles(global)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
      call check_flux(global,first,last)
      if (global%cloud_cover_sw(3)/=sentinel .or. global%cloud_cover_sw(13)/=sentinel .or. &
           & global%cloud_cover_lw(3)/=sentinel .or. global%cloud_cover_lw(13)/=sentinel) &
           & error stop 'partially defined inactive cover changed'

      call block%allocate(config,first,last,nlev)
      if (lbound(block%cloud_cover_lw,1)/=first .or. lbound(block%cloud_cover_sw,1)/=first) &
           & error stop 'wrong block cover bounds'
      ! flux%allocate initializes cover; replace it with undefined storage.
      deallocate(block%cloud_cover_sw,block%cloud_cover_lw)
      allocate(block%cloud_cover_sw(first:last),block%cloud_cover_lw(first:last))
      call seed_profiles(block)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,block)
      call check_flux(block,first,last)
      call block%deallocate()

      deallocate(global%cloud_cover_sw,global%cloud_cover_lw)
      call check_strided(.true.)
      call check_strided(.false.)

      ! Check each optional cover independently, then both absent.
      allocate(global%cloud_cover_lw(ncol))
      global%cloud_cover_lw = sentinel
      call seed_profiles(global)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
      if (associated(global%cloud_cover_sw)) error stop 'absent SW cover associated'
      call compare(global%cloud_cover_lw(first:last),ref%cloud_cover_lw(first:last),'LW with absent SW')
      call check_absent_profiles()
      deallocate(global%cloud_cover_lw)
      allocate(global%cloud_cover_sw(ncol))
      global%cloud_cover_sw = sentinel
      call seed_profiles(global)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
      if (associated(global%cloud_cover_lw)) error stop 'absent LW cover associated'
      call compare(global%cloud_cover_sw(first:last),ref%cloud_cover_sw(first:last),'SW with absent LW')
      call check_absent_profiles()
      deallocate(global%cloud_cover_sw)
      call seed_profiles(global)
      call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
      if (associated(global%cloud_cover_sw) .or. associated(global%cloud_cover_lw)) &
           & error stop 'absent cover unexpectedly associated'
      call check_absent_profiles()
      allocate(global%cloud_cover_sw(ncol),global%cloud_cover_lw(ncol))
    end do
  end do
  call check_night_cover_integration()
 contains
  ! Exercise the two changes together with real ecCKD optics and a single
  ! block-allocated flux object reused across mixed day, night, and day.
  subroutine check_night_cover_integration()
    type(flux_type) :: full, partial
    real(jprb) :: day_angles(ncol)
    real(jprb), allocatable :: saved_dn(:,:), saved_up(:,:), saved_clear(:,:)
    real(jprb), allocatable :: saved_dn_band(:,:), saved_up_band(:,:), saved_clear_band(:,:)
    integer :: clear_mode, phase, col

    config%i_solver_sw=ISolverTripleclouds
    config%i_solver_lw=ISolverTripleclouds
    config%do_toa_spectral_flux=.true.
    config%use_beta_overlap=.false.
    if (config%n_g_sw<=0 .or. config%n_g_lw<=0 .or. config%n_bands_sw<=0) &
         & error stop 'integration requires positive spectral counts'
    do col=1,ncol
      day_angles(col)=0.3_jprb+0.02_jprb*real(col,jprb)
    end do
    day_angles(6)=0.0_jprb
    day_angles(9)=0.5e-10_jprb
    allocate(saved_dn(config%n_g_sw,first:last),saved_up(config%n_g_sw,first:last), &
         & saved_clear(config%n_g_sw,first:last))
    allocate(saved_dn_band(config%n_bands_sw,first:last),saved_up_band(config%n_bands_sw,first:last), &
         & saved_clear_band(config%n_bands_sw,first:last))

    do clear_mode=0,1
      config%do_clear=clear_mode==1
      call full%allocate(config,1,ncol,nlev)
      call partial%allocate(config,first,last,nlev)
      if (lbound(partial%sw_up,1)/=first .or. ubound(partial%sw_up,1)/=last) &
           & error stop 'integration flux bounds'
      deallocate(partial%cloud_cover_sw,partial%cloud_cover_lw)
      allocate(partial%cloud_cover_sw(3:13),partial%cloud_cover_lw(3:13))
      call initialise_integration(full)
      call initialise_integration(partial)
      do phase=1,3
        single%cos_sza=day_angles
        if (phase==2) single%cos_sza=0.0_jprb
        call radiation(ncol,nlev,1,ncol,config,single,thermo,gas,cloud,aerosol,full)
        call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,partial)
        if (phase==1) then
          saved_dn=partial%sw_dn_toa_g
          saved_up=partial%sw_up_toa_g
          saved_dn_band=partial%sw_dn_toa_band
          saved_up_band=partial%sw_up_toa_band
          if (config%do_clear) then
            saved_clear=partial%sw_up_toa_clear_g
            saved_clear_band=partial%sw_up_toa_clear_band
          end if
        else if (phase==3) then
          if (any(partial%sw_dn_toa_g/=saved_dn) .or. any(partial%sw_up_toa_g/=saved_up) .or. &
               & any(partial%sw_dn_toa_band/=saved_dn_band) .or. &
               & any(partial%sw_up_toa_band/=saved_up_band)) error stop 'integrated A restoration'
          if (config%do_clear) then
            if (any(partial%sw_up_toa_clear_g/=saved_clear) .or. &
                 & any(partial%sw_up_toa_clear_band/=saved_clear_band)) error stop 'integrated clear A restoration'
          end if
        end if
        if (any(partial%cloud_cover_sw(3:4)/=sentinel) .or. &
             & any(partial%cloud_cover_sw(12:13)/=sentinel) .or. &
             & any(partial%cloud_cover_lw(3:4)/=sentinel) .or. &
             & any(partial%cloud_cover_lw(12:13)/=sentinel)) error stop 'integration cover guard'
        call compare(partial%cloud_cover_sw(first:last),full%cloud_cover_sw(first:last),'integrated SW cover')
        call compare(partial%cloud_cover_lw(first:last),full%cloud_cover_lw(first:last),'integrated LW cover')
        do col=first,last
          call compare(partial%lw_up(col,:),full%lw_up(col,:),'integrated LW up')
          call compare(partial%lw_dn(col,:),full%lw_dn(col,:),'integrated LW down')
          call compare(partial%lw_dn_surf_g(:,col),full%lw_dn_surf_g(:,col),'integrated LW surface g')
          call compare(partial%lw_up_toa_g(:,col),full%lw_up_toa_g(:,col),'integrated LW TOA g')
          call compare(partial%lw_up_toa_band(:,col),full%lw_up_toa_band(:,col),'integrated LW TOA bands')
          call compare(partial%sw_up(col,:),full%sw_up(col,:),'integrated SW up')
          call compare(partial%sw_dn(col,:),full%sw_dn(col,:),'integrated SW down')
          call compare(partial%sw_dn_direct_surf_g(:,col),full%sw_dn_direct_surf_g(:,col),'integrated SW direct g')
          call compare(partial%sw_dn_diffuse_surf_g(:,col),full%sw_dn_diffuse_surf_g(:,col),'integrated SW diffuse g')
          call compare(partial%sw_dn_toa_g(:,col),full%sw_dn_toa_g(:,col),'integrated SW TOA down g')
          call compare(partial%sw_up_toa_g(:,col),full%sw_up_toa_g(:,col),'integrated SW TOA up g')
          call compare(partial%sw_dn_toa_band(:,col),full%sw_dn_toa_band(:,col),'integrated SW TOA down bands')
          call compare(partial%sw_up_toa_band(:,col),full%sw_up_toa_band(:,col),'integrated SW TOA up bands')
          if (config%do_clear) then
            call compare(partial%sw_up_toa_clear_g(:,col),full%sw_up_toa_clear_g(:,col),'integrated clear TOA g')
            call compare(partial%sw_up_toa_clear_band(:,col),full%sw_up_toa_clear_band(:,col), &
                 & 'integrated clear TOA bands')
          end if
          if (single%cos_sza(col)<1.0e-10_jprb) then
            if (any(partial%sw_dn_toa_g(:,col)/=0.0_jprb) .or. &
                 & any(partial%sw_up_toa_g(:,col)/=0.0_jprb) .or. &
                 & any(partial%sw_dn_toa_band(:,col)/=0.0_jprb) .or. &
                 & any(partial%sw_up_toa_band(:,col)/=0.0_jprb)) error stop 'integrated night TOA'
            if (config%do_clear) then
              if (any(partial%sw_up_toa_clear_g(:,col)/=0.0_jprb) .or. &
                   & any(partial%sw_up_toa_clear_band(:,col)/=0.0_jprb)) error stop 'integrated clear night TOA'
            end if
          else
            if (maxval(partial%sw_dn_toa_g(:,col))<=0.0_jprb) error stop 'integrated day has no SW flux'
          end if
        end do
      end do
      call release_integration(full)
      call release_integration(partial)
    end do
    config%do_clear=.true.
    config%do_toa_spectral_flux=.false.
  end subroutine check_night_cover_integration

  subroutine initialise_integration(f)
    type(flux_type), intent(inout) :: f
    call seed_profiles(f)
    f%cloud_cover_sw=sentinel
    f%cloud_cover_lw=sentinel
    f%sw_dn_diffuse_surf_g=sentinel
    f%sw_dn_toa_g=sentinel
    f%sw_up_toa_g=sentinel
    f%sw_dn_toa_band=sentinel
    f%sw_up_toa_band=sentinel
    f%lw_up_toa_g=sentinel
    f%lw_up_toa_band=sentinel
    if (config%do_clear) then
      f%sw_up_clear=sentinel
      f%sw_dn_clear=sentinel
      f%sw_dn_direct_clear=sentinel
      f%sw_dn_diffuse_surf_clear_g=sentinel
      f%sw_dn_direct_surf_clear_g=sentinel
      f%sw_up_toa_clear_g=sentinel
      f%sw_up_toa_clear_band=sentinel
      f%lw_up_clear=sentinel
      f%lw_dn_clear=sentinel
      f%lw_dn_surf_clear_g=sentinel
      f%lw_up_toa_clear_g=sentinel
      f%lw_up_toa_clear_band=sentinel
    end if
  end subroutine initialise_integration

  subroutine release_integration(f)
    type(flux_type), intent(inout) :: f
    ! The production deallocator currently omits TOA band pointers.
    deallocate(f%sw_dn_toa_band,f%sw_up_toa_band,f%lw_up_toa_band)
    if (config%do_clear) deallocate(f%sw_up_toa_clear_band,f%lw_up_toa_clear_band)
    call f%deallocate()
  end subroutine release_integration

  subroutine check_absent_profiles()
    call check_profiles(global,first,last)
  end subroutine check_absent_profiles

  subroutine check_strided(one_based)
    logical, intent(in) :: one_based
    integer :: lb, ub, j, k
    sw_back = sentinel
    lw_back = sentinel
    if (one_based) then
      lb=1; ub=ncol
      global%cloud_cover_sw => sw_back(1:2*ncol-1:2)
      global%cloud_cover_lw => lw_back(1:2*ncol-1:2)
    else
      lb=3; ub=13
      global%cloud_cover_sw(3:) => sw_back(1:21:2)
      global%cloud_cover_lw(3:) => lw_back(1:21:2)
    end if
    if (lbound(global%cloud_cover_sw,1)/=lb .or. ubound(global%cloud_cover_sw,1)/=ub .or. &
         & lbound(global%cloud_cover_lw,1)/=lb .or. ubound(global%cloud_cover_lw,1)/=ub) &
         & error stop 'strided pointer bounds'
    if (.not. associated(global%cloud_cover_sw,sw_back(1:2*(ub-lb)+1:2)) .or. &
         & .not. associated(global%cloud_cover_lw,lw_back(1:2*(ub-lb)+1:2))) &
         & error stop 'strided pointer target'
    if (is_contiguous(global%cloud_cover_sw) .or. is_contiguous(global%cloud_cover_lw) .or. &
         & associated(global%cloud_cover_sw,global%cloud_cover_lw)) error stop 'strided target layout'
    call seed_profiles(global)
    call radiation(ncol,nlev,first,last,config,single,thermo,gas,cloud,aerosol,global)
    call check_flux(global,first,last)
    do j=first,last
      k=2*(j-lb)+1
      call compare(sw_back(k:k),ref%cloud_cover_sw(j:j),'strided SW backing target')
      call compare(lw_back(k:k),ref%cloud_cover_lw(j:j),'strided LW backing target')
    end do
    do k=1,size(sw_back)
      if (k>=2*(first-lb)+1 .and. k<=2*(last-lb)+1 .and. mod(k,2)==1) cycle
      if (sw_back(k)/=sentinel .or. lw_back(k)/=sentinel) error stop 'strided target guard changed'
    end do
    nullify(global%cloud_cover_sw,global%cloud_cover_lw)
  end subroutine check_strided

  subroutine check_empty_solver()
    real(jprb), allocatable :: gsw(:,:,:), bsw(:,:,:), glw(:,:,:), gslw(:,:,:)
    real(jprb), allocatable :: blw(:,:,:), bslw(:,:,:), planck(:,:,:), ssw(:,:), slw(:,:)
    integer :: mode
    logical :: has_sw, has_lw
    allocate(gsw(config%n_g_sw,nlev,0),bsw(config%n_bands_sw,nlev,0))
    allocate(glw(config%n_g_lw,nlev,0),gslw(config%n_g_lw_if_scattering,nlev,0))
    allocate(blw(config%n_bands_lw,nlev,0),bslw(config%n_bands_lw_if_scattering,nlev,0))
    allocate(planck(config%n_g_lw,nlev+1,0),ssw(config%n_g_sw,0),slw(config%n_g_lw,0))
    deallocate(global%cloud_cover_sw,global%cloud_cover_lw)
    ! Exercise each direct solver with both covers, either cover, and neither.
    ! Never pass an empty range through radiation's pressure-order check.
    do mode=0,3
      has_sw=btest(mode,0)
      has_lw=btest(mode,1)
      if (has_sw) allocate(global%cloud_cover_sw(3:13))
      if (has_lw) allocate(global%cloud_cover_lw(3:13))
      call seed_empty()
      call solver_tripleclouds_sw(nlev,5,4,config,single,cloud,gsw,gsw,gsw,bsw,bsw,bsw,ssw,ssw,ssw,global)
      call check_empty_unchanged('Tripleclouds SW',has_sw,has_lw)
      call seed_empty()
      call solver_tripleclouds_lw(nlev,5,4,config,cloud,glw,gslw,gslw,blw,bslw,bslw,planck,slw,slw,global)
      call check_empty_unchanged('Tripleclouds LW',has_sw,has_lw)
      call seed_empty()
      call solver_spartacus_sw(nlev,5,4,config,single,thermo,cloud,gsw,gsw,gsw,bsw,bsw,bsw,ssw,ssw,ssw,global)
      call check_empty_unchanged('SPARTACUS SW',has_sw,has_lw)
      call seed_empty()
      call solver_spartacus_lw(nlev,5,4,config,thermo,cloud,glw,gslw,gslw,blw,bslw,bslw,planck,slw,slw,global)
      call check_empty_unchanged('SPARTACUS LW',has_sw,has_lw)
      if (has_sw) deallocate(global%cloud_cover_sw)
      if (has_lw) deallocate(global%cloud_cover_lw)
    end do
    allocate(global%cloud_cover_sw(ncol),global%cloud_cover_lw(ncol))
  end subroutine check_empty_solver

  subroutine seed_empty()
    call seed_profiles(global)
    if (associated(global%cloud_cover_sw)) global%cloud_cover_sw=sentinel
    if (associated(global%cloud_cover_lw)) global%cloud_cover_lw=sentinel
  end subroutine seed_empty

  subroutine check_empty_unchanged(label,has_sw,has_lw)
    character(*), intent(in) :: label
    logical, intent(in) :: has_sw,has_lw
    if (associated(global%cloud_cover_sw) .neqv. has_sw) error stop 'empty SW association changed'
    if (associated(global%cloud_cover_lw) .neqv. has_lw) error stop 'empty LW association changed'
    if (has_sw) then
      if (any(global%cloud_cover_sw/=sentinel)) error stop 'empty SW cover changed'
    end if
    if (has_lw) then
      if (any(global%cloud_cover_lw/=sentinel)) error stop 'empty LW cover changed'
    end if
    if (any(global%sw_up/=sentinel) .or. any(global%sw_dn/=sentinel) .or. &
         & any(global%sw_dn_direct/=sentinel) .or. any(global%lw_up/=sentinel) .or. &
         & any(global%lw_dn/=sentinel) .or. any(global%lw_derivatives/=sentinel) .or. &
         & any(global%sw_dn_direct_surf_g/=sentinel) .or. any(global%lw_dn_surf_g/=sentinel)) then
      print *, 'empty solver modified flux:',label
      error stop 1
    end if
  end subroutine check_empty_unchanged

  subroutine seed_profiles(f)
    type(flux_type), intent(inout) :: f
    f%sw_up=sentinel
    f%sw_dn=sentinel
    f%sw_dn_direct=sentinel
    f%lw_up=sentinel
    f%lw_dn=sentinel
    f%lw_derivatives=sentinel
    f%sw_dn_direct_surf_g=sentinel
    f%lw_dn_surf_g=sentinel
  end subroutine seed_profiles

  subroutine compare(actual,expected,label)
    real(jprb), intent(in) :: actual(:),expected(:)
    character(*), intent(in) :: label
    if (size(actual)==0 .or. size(actual)/=size(expected)) error stop 'empty or mismatched comparison'
    if (.not. all(ieee_is_finite(actual)) .or. .not. all(ieee_is_finite(expected))) then
      print *, 'nonfinite ',label
      error stop 1
    end if
    if (any(actual==sentinel) .or. any(expected==sentinel)) then
      print *, 'unwritten output ',label
      error stop 1
    end if
    if (maxval(abs(actual-expected)) > tol*max(1.0_jprb,maxval(abs(expected)))) then
      print *, 'mismatch ',label,maxval(abs(actual-expected))
      error stop 1
    end if
  end subroutine compare
  subroutine check_flux(f,a,b)
    type(flux_type), intent(in) :: f
    integer, intent(in) :: a,b
    call compare(f%cloud_cover_sw(a:b),ref%cloud_cover_sw(a:b),'SW cover')
    call compare(f%cloud_cover_lw(a:b),ref%cloud_cover_lw(a:b),'LW cover')
    call check_profiles(f,a,b)
  end subroutine check_flux

  subroutine check_profiles(f,a,b)
    type(flux_type), intent(in) :: f
    integer, intent(in) :: a,b
    call compare(reshape(f%sw_up(a:b,:),[(b-a+1)*(nlev+1)]), &
         & reshape(ref%sw_up(a:b,:),[(b-a+1)*(nlev+1)]),'SW up')
    call compare(reshape(f%sw_dn(a:b,:),[(b-a+1)*(nlev+1)]), &
         & reshape(ref%sw_dn(a:b,:),[(b-a+1)*(nlev+1)]),'SW down')
    call compare(reshape(f%sw_dn_direct(a:b,:),[(b-a+1)*(nlev+1)]), &
         & reshape(ref%sw_dn_direct(a:b,:),[(b-a+1)*(nlev+1)]),'SW direct')
    call compare(reshape(f%lw_up(a:b,:),[(b-a+1)*(nlev+1)]), &
         & reshape(ref%lw_up(a:b,:),[(b-a+1)*(nlev+1)]),'LW up')
    call compare(reshape(f%lw_dn(a:b,:),[(b-a+1)*(nlev+1)]), &
         & reshape(ref%lw_dn(a:b,:),[(b-a+1)*(nlev+1)]),'LW down')
    call compare(reshape(f%lw_derivatives(a:b,:),[(b-a+1)*(nlev+1)]), &
         & reshape(ref%lw_derivatives(a:b,:),[(b-a+1)*(nlev+1)]),'LW derivatives')
    call compare(reshape(f%lw_dn_surf_g(:,a:b),[config%n_g_lw*(b-a+1)]), &
         & reshape(ref%lw_dn_surf_g(:,a:b),[config%n_g_lw*(b-a+1)]),'LW surface g points')
    call compare(reshape(f%sw_dn_direct_surf_g(:,a:b),[config%n_g_sw*(b-a+1)]), &
         & reshape(ref%sw_dn_direct_surf_g(:,a:b),[config%n_g_sw*(b-a+1)]),'SW direct surface g points')
    if (lbound(f%sw_up,1)==1 .and. ubound(f%sw_up,1)==ncol .and. (a>1 .or. b<ncol)) then
      if (any(f%sw_up(1:a-1,:)/=sentinel) .or. any(f%sw_up(b+1:ncol,:)/=sentinel) .or. &
           & any(f%sw_dn(1:a-1,:)/=sentinel) .or. any(f%sw_dn(b+1:ncol,:)/=sentinel) .or. &
           & any(f%sw_dn_direct(1:a-1,:)/=sentinel) .or. any(f%sw_dn_direct(b+1:ncol,:)/=sentinel) .or. &
           & any(f%lw_up(1:a-1,:)/=sentinel) .or. any(f%lw_up(b+1:ncol,:)/=sentinel) .or. &
           & any(f%lw_dn(1:a-1,:)/=sentinel) .or. any(f%lw_dn(b+1:ncol,:)/=sentinel) .or. &
           & any(f%lw_derivatives(1:a-1,:)/=sentinel) .or. any(f%lw_derivatives(b+1:ncol,:)/=sentinel) .or. &
           & any(f%lw_dn_surf_g(:,1:a-1)/=sentinel) .or. any(f%lw_dn_surf_g(:,b+1:ncol)/=sentinel) .or. &
           & any(f%sw_dn_direct_surf_g(:,1:a-1)/=sentinel) .or. &
           & any(f%sw_dn_direct_surf_g(:,b+1:ncol)/=sentinel)) error stop 'profile outside active block'
    end if
  end subroutine check_profiles
end program native_cover_solver_blocks
