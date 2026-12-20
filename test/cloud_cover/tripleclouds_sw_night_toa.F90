! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0.
program tripleclouds_sw_night_toa
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_cloud, only : cloud_type
  use radiation_single_level, only : single_level_type
  use radiation_flux, only : flux_type
  use radiation_tripleclouds_sw, only : solver_tripleclouds_sw
  implicit none

  integer, parameter :: Ng=4, Nb=2, Nlev=2, Ncol=4
  real(jprb), parameter :: Sentinel=-999.0_jprb, Threshold=1.0e-10_jprb
  type(config_type) :: config
  type(cloud_type) :: cloud
  type(single_level_type) :: single
  type(flux_type), allocatable :: flux
  real(jprb) :: od(Ng,Nlev,Ncol), ssa(Ng,Nlev,Ncol), asym(Ng,Nlev,Ncol)
  real(jprb) :: odc(Nb,Nlev,Ncol), ssac(Nb,Nlev,Ncol), asymc(Nb,Nlev,Ncol)
  real(jprb) :: alb(Ng,Ncol), incoming(Ng,Ncol), angles(6)
  real(jprb) :: dn(Ng), up(Ng), mu, expected_dn, expected_up
  real(jprb) :: saved_dn(Ng,2), saved_up(Ng,2), saved_clear(Ng,2)
  real(jprb) :: saved_dn_band(Nb,2), saved_up_band(Nb,2), saved_clear_band(Nb,2)
  integer :: jclear, jband, jdirect, jsave, jangle, jphase, jcol, jg, jb, jl, failures
  character(len=16) :: mode

  failures=0
  jangle=0
  jphase=0
  config%do_sw=.true.
  config%do_lw=.false.
  mode='all'
  call get_command_argument(1,mode)
  if (len_trim(mode)==0) mode='all'
  if (trim(mode)/='all' .and. trim(mode)/='aba') error stop 'invalid test mode'
  config%n_g_sw=Ng
  config%n_bands_sw=Nb
  config%n_spec_sw=Nb
  allocate(config%i_band_from_reordered_g_sw(Ng),config%i_spec_from_reordered_g_sw(Ng))
  config%i_band_from_reordered_g_sw=[1,1,2,2]
  config%i_spec_from_reordered_g_sw=[1,1,2,2]
  allocate(single%cos_sza(Ncol))
  call cloud%allocate(Ncol,Nlev)
  cloud%fraction=0.0_jprb
  cloud%fractional_std=0.0_jprb
  cloud%overlap_param=0.0_jprb
  od=0.0_jprb
  ssa=0.0_jprb
  asym=0.0_jprb
  odc=0.0_jprb
  ssac=0.0_jprb
  asymc=0.0_jprb
  do jcol=1,Ncol
    do jg=1,Ng
      incoming(jg,jcol)=real(8*jg+4*jcol,jprb)
      alb(jg,jcol)=real(jg,jprb)/8.0_jprb
    end do
  end do
  angles=[0.0_jprb,-0.25_jprb,Threshold*0.5_jprb, &
       & nearest(Threshold,-1.0_jprb),Threshold,nearest(Threshold,1.0_jprb)]

  do jclear=0,1
    config%do_clear=jclear==1
    do jband=0,1
      config%do_toa_spectral_flux=jband==1
      do jdirect=0,1
        config%do_sw_direct=jdirect==1
        do jsave=0,1
          config%do_save_spectral_flux=jsave==1
      jangle=0
      jphase=0
      if (trim(mode)=='all') then
        call first_night(.false.)
        call first_night(.true.)
      end if
      allocate(flux)
      call flux%allocate(config,1,Ncol,Nlev)
      call initialise_flux()
      call check_allocations()
      do jangle=1,size(angles)
        do jphase=1,4
          mu=0.25_jprb
          if (jphase==2) mu=angles(jangle)
          single%cos_sza=mu
          if (jphase==4) single%cos_sza(3)=angles(jangle)
          call solver_tripleclouds_sw(Nlev,2,3,config,single,cloud, &
               & od(:,:,2:3),ssa(:,:,2:3),asym(:,:,2:3),odc(:,:,2:3),ssac(:,:,2:3),asymc(:,:,2:3), &
               & alb(:,2:3),alb(:,2:3),incoming(:,2:3),flux)
          call flux%calc_toa_spectral(config,2,3)
          if (jphase==1) then
            saved_dn=flux%sw_dn_toa_g(:,2:3)
            saved_up=flux%sw_up_toa_g(:,2:3)
            if (config%do_clear) saved_clear=flux%sw_up_toa_clear_g(:,2:3)
            if (config%do_toa_spectral_flux) then
              saved_dn_band=flux%sw_dn_toa_band(:,2:3)
              saved_up_band=flux%sw_up_toa_band(:,2:3)
              if (config%do_clear) saved_clear_band=flux%sw_up_toa_clear_band(:,2:3)
            end if
          else if (jphase==3) then
            call check(all(flux%sw_dn_toa_g(:,2:3)==saved_dn),'A restored down g')
            call check(all(flux%sw_up_toa_g(:,2:3)==saved_up),'A restored up g')
            if (config%do_clear) call check(all(flux%sw_up_toa_clear_g(:,2:3)==saved_clear),'A restored clear g')
            if (config%do_toa_spectral_flux) then
              call check(all(flux%sw_dn_toa_band(:,2:3)==saved_dn_band),'A restored down band')
              call check(all(flux%sw_up_toa_band(:,2:3)==saved_up_band),'A restored up band')
              if (config%do_clear) &
                   & call check(all(flux%sw_up_toa_clear_band(:,2:3)==saved_clear_band),'A restored clear band')
            end if
          end if
          call check(all(ieee_is_finite(flux%sw_dn)) .and. all(ieee_is_finite(flux%sw_up)) &
               & .and. all(ieee_is_finite(flux%cloud_cover_sw)), &
               & 'finite broadband and cloud cover')
          if (config%do_sw_direct) call check(all(ieee_is_finite(flux%sw_dn_direct)), 'finite direct')
          if (config%do_save_spectral_flux) then
            call check(all(ieee_is_finite(flux%sw_dn_band)) .and. all(ieee_is_finite(flux%sw_up_band)), &
                 & 'finite spectral profiles')
            if (config%do_sw_direct) &
                 & call check(all(ieee_is_finite(flux%sw_dn_direct_band)), 'finite direct spectral profiles')
          end if
          call check(all(ieee_is_finite(flux%sw_dn_diffuse_surf_g)) &
               & .and. all(ieee_is_finite(flux%sw_dn_direct_surf_g)), 'finite surface g')
          if (config%do_clear) then
            call check(all(ieee_is_finite(flux%sw_dn_clear)) .and. all(ieee_is_finite(flux%sw_up_clear)), &
                 & 'finite clear broadband')
            if (config%do_sw_direct) call check(all(ieee_is_finite(flux%sw_dn_direct_clear)), 'finite clear direct')
            if (config%do_save_spectral_flux) then
              call check(all(ieee_is_finite(flux%sw_dn_clear_band)) .and. all(ieee_is_finite(flux%sw_up_clear_band)), &
                   & 'finite clear spectral profiles')
              if (config%do_sw_direct) &
                   & call check(all(ieee_is_finite(flux%sw_dn_direct_clear_band)), 'finite clear direct bands')
            end if
            call check(all(ieee_is_finite(flux%sw_dn_diffuse_surf_clear_g)) &
                 & .and. all(ieee_is_finite(flux%sw_dn_direct_surf_clear_g)), 'finite clear surface g')
          end if
          ! Save the unmodified outputs independently of the assertions for
          ! direct parent/fix comparison, excluding only the affected TOA fields.
          write(*,*) 'UNRELATED',jclear,jband,jdirect,jsave,jangle,jphase,flux%cloud_cover_sw, &
               & flux%sw_dn,flux%sw_up,flux%sw_dn_diffuse_surf_g,flux%sw_dn_direct_surf_g
          if (config%do_sw_direct) write(*,*) 'UNRELATED_DIRECT',flux%sw_dn_direct
          if (config%do_save_spectral_flux) then
            write(*,*) 'UNRELATED_PROFILE',flux%sw_dn_band,flux%sw_up_band
            if (config%do_sw_direct) write(*,*) 'UNRELATED_DIRECT_PROFILE',flux%sw_dn_direct_band
          end if
          if (config%do_clear) then
            write(*,*) 'UNRELATED_CLEAR',flux%sw_dn_clear,flux%sw_up_clear, &
                 & flux%sw_dn_diffuse_surf_clear_g,flux%sw_dn_direct_surf_clear_g
            if (config%do_sw_direct) write(*,*) 'UNRELATED_CLEAR_DIRECT',flux%sw_dn_direct_clear
            if (config%do_save_spectral_flux) then
              write(*,*) 'UNRELATED_CLEAR_PROFILE',flux%sw_dn_clear_band,flux%sw_up_clear_band
              if (config%do_sw_direct) write(*,*) 'UNRELATED_CLEAR_DIRECT_PROFILE',flux%sw_dn_direct_clear_band
            end if
          end if
          do jcol=2,3
            ! With no optical depth or scattering, direct radiation is
            ! unchanged and its reflected part is mu0*incoming*albedo.
            mu=single%cos_sza(jcol)
            dn=0.0_jprb
            up=0.0_jprb
            if (mu>=Threshold) then
              dn=incoming(:,jcol)*mu
              up=dn*alb(:,jcol)
            end if
            do jg=1,Ng
              call close(flux%sw_dn_toa_g(jg,jcol),dn(jg),'TOA down g')
              call close(flux%sw_up_toa_g(jg,jcol),up(jg),'TOA up g')
              call close(flux%sw_dn_direct_surf_g(jg,jcol),dn(jg),'surface direct g')
              call close(flux%sw_dn_diffuse_surf_g(jg,jcol),0.0_jprb,'surface diffuse g')
              if (config%do_clear) then
                call close(flux%sw_up_toa_clear_g(jg,jcol),up(jg),'clear TOA up g')
                call close(flux%sw_dn_direct_surf_clear_g(jg,jcol),dn(jg),'clear surface direct g')
              end if
            end do
            do jl=1,Nlev+1
              call close(flux%sw_dn(jcol,jl),sum(dn),'broadband down')
              call close(flux%sw_up(jcol,jl),sum(up),'broadband up')
            end do
            if (config%do_toa_spectral_flux) then
              do jb=1,Nb
                expected_dn=sum(dn(2*jb-1:2*jb))
                expected_up=sum(up(2*jb-1:2*jb))
                call close(flux%sw_dn_toa_band(jb,jcol),expected_dn,'TOA down band')
                call close(flux%sw_up_toa_band(jb,jcol),expected_up,'TOA up band')
                if (config%do_clear) call close(flux%sw_up_toa_clear_band(jb,jcol),expected_up,'clear TOA up band')
              end do
            end if
          end do
          call check(all(flux%sw_dn_toa_g(:,[1,4])==Sentinel),'outside TOA down g')
          call check(all(flux%sw_up_toa_g(:,[1,4])==Sentinel),'outside TOA up g')
          call check(all(flux%sw_dn([1,4],:)==Sentinel),'outside broadband')
          call check(all(flux%sw_dn_direct_surf_g(:,[1,4])==Sentinel),'outside surface')
          if (config%do_clear) call check(all(flux%sw_up_toa_clear_g(:,[1,4])==Sentinel),'outside clear TOA g')
          if (config%do_toa_spectral_flux) then
            call check(all(flux%sw_dn_toa_band(:,[1,4])==Sentinel),'outside TOA band')
            call check(all(flux%sw_up_toa_band(:,[1,4])==Sentinel),'outside up TOA band')
            if (config%do_clear) &
                 & call check(all(flux%sw_up_toa_clear_band(:,[1,4])==Sentinel),'outside clear TOA band')
          end if
        end do
      end do
      call release_flux()
        end do
      end do
    end do
  end do
  call cloud%deallocate()
  deallocate(single%cos_sza)
  deallocate(config%i_band_from_reordered_g_sw,config%i_spec_from_reordered_g_sw)
  if (failures/=0) then
    print *, 'FAILURES:',failures
    error stop 1
  end if
  print *, 'PASS tripleclouds_sw_night_toa'

contains
  subroutine close(actual,expected,name)
    real(jprb), intent(in) :: actual,expected
    character(len=*), intent(in) :: name
    if (ieee_is_finite(actual)) then
      call check(abs(actual-expected)<=32.0_jprb*epsilon(1.0_jprb)*abs(expected),name)
    else
      call check(.false.,name)
    end if
  end subroutine close

  subroutine check(ok,name)
    logical, intent(in) :: ok
    character(len=*), intent(in) :: name
    if (.not.ok) then
      failures=failures+1
      print *, 'FAIL: ',name,' clear/band/direct/save/angle/phase:',jclear,jband,jdirect,jsave,jangle,jphase
    end if
  end subroutine check

  subroutine initialise_flux(init_toa)
    logical, intent(in), optional :: init_toa
    logical :: do_init_toa
    do_init_toa=.true.
    if (present(init_toa)) do_init_toa=init_toa
    flux%cloud_cover_sw=Sentinel
    flux%sw_dn=Sentinel
    flux%sw_up=Sentinel
    if (config%do_sw_direct) flux%sw_dn_direct=Sentinel
    flux%sw_dn_diffuse_surf_g=Sentinel
    flux%sw_dn_direct_surf_g=Sentinel
    flux%sw_dn_toa_g(:,[1,4])=Sentinel
    flux%sw_up_toa_g(:,[1,4])=Sentinel
    if (do_init_toa) then
      flux%sw_dn_toa_g(:,2:3)=Sentinel
      flux%sw_up_toa_g(:,2:3)=Sentinel
    end if
    if (config%do_save_spectral_flux) then
      flux%sw_dn_band=Sentinel
      flux%sw_up_band=Sentinel
      if (config%do_sw_direct) flux%sw_dn_direct_band=Sentinel
    end if
    if (config%do_clear) then
      flux%sw_dn_clear=Sentinel
      flux%sw_up_clear=Sentinel
      if (config%do_sw_direct) flux%sw_dn_direct_clear=Sentinel
      flux%sw_dn_diffuse_surf_clear_g=Sentinel
      flux%sw_dn_direct_surf_clear_g=Sentinel
      flux%sw_up_toa_clear_g(:,[1,4])=Sentinel
      if (do_init_toa) flux%sw_up_toa_clear_g(:,2:3)=Sentinel
      if (config%do_save_spectral_flux) then
        flux%sw_dn_clear_band=Sentinel
        flux%sw_up_clear_band=Sentinel
        if (config%do_sw_direct) flux%sw_dn_direct_clear_band=Sentinel
      end if
    end if
    if (config%do_toa_spectral_flux) then
      flux%sw_dn_toa_band=Sentinel
      flux%sw_up_toa_band=Sentinel
      if (config%do_clear) flux%sw_up_toa_clear_band=Sentinel
    end if
  end subroutine initialise_flux

  subroutine check_allocations()
    call check(associated(flux%sw_dn_toa_g) .and. associated(flux%sw_up_toa_g),'all-sky g allocation')
    call check(associated(flux%sw_up_toa_clear_g) .eqv. config%do_clear,'clear g allocation')
    call check(associated(flux%sw_dn_toa_band) .eqv. config%do_toa_spectral_flux,'down TOA band allocation')
    call check(associated(flux%sw_up_toa_band) .eqv. config%do_toa_spectral_flux,'up TOA band allocation')
    call check(associated(flux%sw_up_toa_clear_band) .eqv. &
         & (config%do_clear .and. config%do_toa_spectral_flux),'clear TOA band allocation')
    call check(associated(flux%sw_dn_clear) .eqv. config%do_clear,'clear down allocation')
    call check(associated(flux%sw_up_clear) .eqv. config%do_clear,'clear up allocation')
    call check(associated(flux%sw_dn_diffuse_surf_clear_g) .eqv. config%do_clear,'clear surface diffuse allocation')
    call check(associated(flux%sw_dn_direct_surf_clear_g) .eqv. config%do_clear,'clear surface direct allocation')
    call check(associated(flux%sw_dn_direct) .eqv. config%do_sw_direct,'direct allocation')
    call check(associated(flux%sw_dn_direct_clear) .eqv. &
         & (config%do_clear .and. config%do_sw_direct),'clear direct allocation')
    call check(associated(flux%sw_dn_band) .eqv. config%do_save_spectral_flux,'profile band allocation')
    call check(associated(flux%sw_up_band) .eqv. config%do_save_spectral_flux,'up profile band allocation')
    call check(associated(flux%sw_dn_direct_band) .eqv. &
         & (config%do_save_spectral_flux .and. config%do_sw_direct),'direct profile band allocation')
    call check(associated(flux%sw_dn_clear_band) .eqv. &
         & (config%do_save_spectral_flux .and. config%do_clear),'clear profile band allocation')
    call check(associated(flux%sw_up_clear_band) .eqv. &
         & (config%do_save_spectral_flux .and. config%do_clear),'clear up profile band allocation')
    call check(associated(flux%sw_dn_direct_clear_band) .eqv. &
         & (config%do_save_spectral_flux .and. config%do_clear .and. config%do_sw_direct), &
         & 'clear direct profile band allocation')
  end subroutine check_allocations

  subroutine first_night(seed_nan)
    logical, intent(in) :: seed_nan
    integer :: jc, jpoint, jband_local
    real(jprb) :: quiet_nan
    allocate(flux)
    call flux%allocate(config,1,Ncol,Nlev)
    call check_allocations()
    ! Only inactive TOA g-points are initialized in the first case.  In
    ! particular, no active g-point is read before the solver returns.
    call initialise_flux(.false.)
    if (seed_nan) then
      quiet_nan=ieee_value(0.0_jprb,ieee_quiet_nan)
      flux%sw_dn_toa_g(:,2:3)=quiet_nan
      flux%sw_up_toa_g(:,2:3)=quiet_nan
      if (config%do_clear) flux%sw_up_toa_clear_g(:,2:3)=quiet_nan
    end if
    single%cos_sza=0.0_jprb
    call solver_tripleclouds_sw(Nlev,2,3,config,single,cloud, &
         & od(:,:,2:3),ssa(:,:,2:3),asym(:,:,2:3),odc(:,:,2:3),ssac(:,:,2:3),asymc(:,:,2:3), &
         & alb(:,2:3),alb(:,2:3),incoming(:,2:3),flux)
    do jc=2,3
      do jpoint=1,Ng
        call close(flux%sw_dn_toa_g(jpoint,jc),0.0_jprb,'first-night down g')
        call close(flux%sw_up_toa_g(jpoint,jc),0.0_jprb,'first-night up g')
        if (config%do_clear) call close(flux%sw_up_toa_clear_g(jpoint,jc),0.0_jprb,'first-night clear g')
      end do
    end do
    call check(all(flux%sw_dn_toa_g(:,[1,4])==Sentinel),'first-night outside down g')
    call check(all(flux%sw_up_toa_g(:,[1,4])==Sentinel),'first-night outside up g')
    if (config%do_clear) call check(all(flux%sw_up_toa_clear_g(:,[1,4])==Sentinel),'first-night outside clear g')
    call flux%calc_toa_spectral(config,2,3)
    if (config%do_toa_spectral_flux) then
      do jc=2,3
        do jband_local=1,Nb
          call close(flux%sw_dn_toa_band(jband_local,jc),0.0_jprb,'first-night down band')
          call close(flux%sw_up_toa_band(jband_local,jc),0.0_jprb,'first-night up band')
          if (config%do_clear) call close(flux%sw_up_toa_clear_band(jband_local,jc),0.0_jprb,'first-night clear band')
        end do
      end do
      call check(all(flux%sw_dn_toa_band(:,[1,4])==Sentinel),'first-night outside down band')
      call check(all(flux%sw_up_toa_band(:,[1,4])==Sentinel),'first-night outside up band')
      if (config%do_clear) &
           & call check(all(flux%sw_up_toa_clear_band(:,[1,4])==Sentinel),'first-night outside clear band')
    end if
    call release_flux()
  end subroutine first_night

  subroutine release_flux()
    ! The production deallocator currently omits these TOA band pointers.
    if (associated(flux%sw_dn_toa_band)) deallocate(flux%sw_dn_toa_band)
    if (associated(flux%sw_up_toa_band)) deallocate(flux%sw_up_toa_band)
    if (associated(flux%sw_up_toa_clear_band)) deallocate(flux%sw_up_toa_clear_band)
    call flux%deallocate()
    deallocate(flux)
  end subroutine release_flux
end program tripleclouds_sw_night_toa
