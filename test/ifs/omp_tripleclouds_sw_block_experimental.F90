! (C) Copyright 2026 ECMWF. Licensed under Apache 2.0.
! Compile against modules built with ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW
! and OpenMP offload, but without OpenACC. This is intentionally not wired
! into CMake. The existing ACC block runs serially as the host reference.
#ifdef _OPENACC
#error "This test requires an OpenMP-only build for its host reference"
#endif
#ifndef _OPENMP
#error "This test requires OpenMP target offload"
#endif
program omp_tripleclouds_sw_block_experimental
  use parkind1, only : jprb
  use omp_lib, only : omp_is_initial_device
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  use radiation_config, only : config_type
  use radiation_flux, only : flux_type
  use radiation_tripleclouds_sw, only : solver_tripleclouds_sw_block_acc, solver_tripleclouds_sw_block_omp
  implicit none
  integer, parameter :: ng=4, nb=2, ns=2, nl=3, nc=7, first=3, last=5
  real(jprb), parameter :: sentinel=-9999.0_jprb, tol=1000.0_jprb*epsilon(1.0_jprb)
  type(config_type) :: config
  type(flux_type) :: host, device
  real(jprb) :: mu(nc), fraction(nc,nl), od(ng,nl,nc), ssa(ng,nl,nc), asym(ng,nl,nc)
  real(jprb) :: oc(nb,nl,nc), sc(nb,nl,nc), gc(nb,nl,nc)
  real(jprb) :: scale(2:3,nl,nc), frac(3,nl,nc), v(3,3,nl+1,nc)
  real(jprb) :: ads(ng,nc), albedo(ng,nc), incoming(ng,nc)
  integer :: col, lev, g, i, j, mode
  logical :: on_host

  !$omp target map(from:on_host)
  on_host=omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'test requires a real OpenMP target device'

  config%do_lw=.false.
  config%do_sw=.true.
  config%do_surface_sw_spectral_flux=.false.
  config%do_toa_spectral_flux=.false.
  config%do_canopy_fluxes_sw=.false.
  config%n_g_sw=ng
  config%n_bands_sw=nb
  config%n_spec_sw=ns
  allocate(config%i_band_from_reordered_g_sw(ng),config%i_spec_from_reordered_g_sw(ng))
  config%i_band_from_reordered_g_sw=[1,2,1,2]
  config%i_spec_from_reordered_g_sw=[2,1,2,1]
  mu=0.6_jprb
  mu(4)=0.0_jprb
  mu(5)=0.35_jprb
  fraction=0.45_jprb
  fraction(3,2)=0.0_jprb
  fraction(5,1:2)=0.0_jprb
  do col=1,nc
    do lev=1,nl
      do g=1,ng
        od(g,lev,col)=0.1_jprb+0.02_jprb*real(g+lev+col,jprb)
        ssa(g,lev,col)=0.4_jprb
        asym(g,lev,col)=0.2_jprb
      end do
      oc(:,lev,col)=0.7_jprb+0.03_jprb*real(lev,jprb)
      sc(:,lev,col)=0.8_jprb
      gc(:,lev,col)=0.65_jprb
      scale(2,lev,col)=0.6_jprb
      scale(3,lev,col)=1.4_jprb
      if (fraction(col,lev)>0.0_jprb) then
        frac(:,lev,col)=[0.55_jprb,0.3_jprb,0.15_jprb]
      else
        frac(:,lev,col)=[1.0_jprb,0.0_jprb,0.0_jprb]
      end if
    end do
    do lev=1,nl+1
      do j=1,3
        do i=1,3
          v(i,j,lev,col)=0.1_jprb
          if (i==j) v(i,j,lev,col)=0.8_jprb
        end do
      end do
    end do
  end do
  ads=0.15_jprb
  albedo=0.2_jprb
  do col=1,nc
    do g=1,ng
      incoming(g,col)=100.0_jprb+real(3*g+col,jprb)
    end do
  end do

  ! Mode 1 exercises all optional outputs; mode 2 omits clear, direct and
  ! spectral outputs and changes inputs to catch stale mapping reuse.
  do mode=1,2
    config%do_clear=mode==1
    config%do_sw_direct=mode==1
    config%do_save_spectral_flux=mode==1
    config%do_sw_delta_scaling_with_gases=mode==2
    if (mode==2) od=od*1.3_jprb
    call host%allocate(config,1,nc,nl)
    call device%allocate(config,1,nc,nl)
    call initialise(host)
    call initialise(device)
    call solver_tripleclouds_sw_block_acc(nl,first,last,config,mu,fraction, &
         & od(:,:,first:last),ssa(:,:,first:last),asym(:,:,first:last), &
         & oc(:,:,first:last),sc(:,:,first:last),gc(:,:,first:last), &
         & scale(:,:,first:last),frac(:,:,first:last),v(:,:,:,first:last), &
         & ads(:,first:last),albedo(:,first:last),incoming(:,first:last),host,.false.)
    call device%create_device()
    call device%update_device()
    call solver_tripleclouds_sw_block_omp(nl,first,last,config,mu,fraction, &
         & od(:,:,first:last),ssa(:,:,first:last),asym(:,:,first:last), &
         & oc(:,:,first:last),sc(:,:,first:last),gc(:,:,first:last), &
         & scale(:,:,first:last),frac(:,:,first:last),v(:,:,:,first:last), &
         & ads(:,first:last),albedo(:,first:last),incoming(:,first:last),device,.true.)
    if (any(device%sw_up /= sentinel)) error stop 'device SW path wrote host flux'
    call device%update_host()
    call compare(host,device)
    if (any(device%sw_dn(first:last,1)<0.0_jprb)) error stop 'negative TOA down flux'
    if (any(device%sw_dn(4,:)/=0.0_jprb)) error stop 'night column is not dark'
    if (device%sw_dn(3,1)<=0.0_jprb) error stop 'day column is dark'
    call device%delete_device()
    call host%deallocate()
    call device%deallocate()
  end do
  print *, 'experimental Tripleclouds SW block: PASS'
contains
  subroutine initialise(f)
    type(flux_type), intent(inout) :: f
    f%sw_up=sentinel; f%sw_dn=sentinel
    f%sw_up_toa_g=sentinel; f%sw_dn_toa_g=sentinel
    f%sw_dn_diffuse_surf_g=sentinel; f%sw_dn_direct_surf_g=sentinel
    f%cloud_cover_sw=sentinel
    if (associated(f%sw_dn_direct)) f%sw_dn_direct=sentinel
    if (associated(f%sw_up_clear)) then
      f%sw_up_clear=sentinel; f%sw_dn_clear=sentinel
      f%sw_up_toa_clear_g=sentinel
      f%sw_dn_diffuse_surf_clear_g=sentinel; f%sw_dn_direct_surf_clear_g=sentinel
      if (associated(f%sw_dn_direct_clear)) f%sw_dn_direct_clear=sentinel
    end if
    if (associated(f%sw_up_band)) then
      f%sw_up_band=sentinel; f%sw_dn_band=sentinel
      if (associated(f%sw_dn_direct_band)) f%sw_dn_direct_band=sentinel
      if (associated(f%sw_up_clear_band)) then
        f%sw_up_clear_band=sentinel; f%sw_dn_clear_band=sentinel
        if (associated(f%sw_dn_direct_clear_band)) f%sw_dn_direct_clear_band=sentinel
      end if
    end if
  end subroutine initialise

  subroutine check2(name,h,d,column_first)
    character(*), intent(in) :: name
    real(jprb), intent(in) :: h(:,:),d(:,:)
    logical, intent(in) :: column_first
    if (.not. all(ieee_is_finite(h)) .or. .not. all(ieee_is_finite(d))) then
      print *, 'nonfinite ',name
      error stop 1
    end if
    if (any(abs(h-d)>tol*max(1.0_jprb,abs(h)))) then
      print *, 'mismatch ',name, ' max difference ',maxval(abs(h-d))
      error stop 1
    end if
    if (column_first) then
      if (any(d(:first-1,:)/=sentinel) .or. any(d(last+1:,:)/=sentinel)) error stop 'column guard 2d'
    else
      if (any(d(:,:first-1)/=sentinel) .or. any(d(:,last+1:)/=sentinel)) error stop 'column guard g-point'
    end if
  end subroutine check2

  subroutine check3(name,h,d)
    character(*), intent(in) :: name
    real(jprb), intent(in) :: h(:,:,:),d(:,:,:)
    if (.not. all(ieee_is_finite(h)) .or. .not. all(ieee_is_finite(d))) error stop 'nonfinite spectral flux'
    if (any(abs(h-d)>tol*max(1.0_jprb,abs(h)))) then
      print *, 'mismatch ',name, ' max difference ',maxval(abs(h-d))
      error stop 1
    end if
    if (any(d(:,:first-1,:)/=sentinel) .or. any(d(:,last+1:,:)/=sentinel)) error stop 'column guard spectral'
  end subroutine check3

  subroutine compare(h,d)
    type(flux_type), intent(in) :: h,d
    call check2('sw_up',h%sw_up,d%sw_up,.true.)
    call check2('sw_dn',h%sw_dn,d%sw_dn,.true.)
    call check2('sw_up_toa_g',h%sw_up_toa_g,d%sw_up_toa_g,.false.)
    call check2('sw_dn_toa_g',h%sw_dn_toa_g,d%sw_dn_toa_g,.false.)
    call check2('sw_dn_diffuse_surf_g',h%sw_dn_diffuse_surf_g,d%sw_dn_diffuse_surf_g,.false.)
    call check2('sw_dn_direct_surf_g',h%sw_dn_direct_surf_g,d%sw_dn_direct_surf_g,.false.)
    if (associated(h%sw_dn_direct)) call check2('sw_dn_direct',h%sw_dn_direct,d%sw_dn_direct,.true.)
    if (associated(h%sw_up_clear)) then
      call check2('sw_up_clear',h%sw_up_clear,d%sw_up_clear,.true.)
      call check2('sw_dn_clear',h%sw_dn_clear,d%sw_dn_clear,.true.)
      call check2('sw_up_toa_clear_g',h%sw_up_toa_clear_g,d%sw_up_toa_clear_g,.false.)
      call check2('sw_dn_diffuse_surf_clear_g',h%sw_dn_diffuse_surf_clear_g,d%sw_dn_diffuse_surf_clear_g,.false.)
      call check2('sw_dn_direct_surf_clear_g',h%sw_dn_direct_surf_clear_g,d%sw_dn_direct_surf_clear_g,.false.)
      if (associated(h%sw_dn_direct_clear)) &
           & call check2('sw_dn_direct_clear',h%sw_dn_direct_clear,d%sw_dn_direct_clear,.true.)
    end if
    if (associated(h%sw_up_band)) then
      call check3('sw_up_band',h%sw_up_band,d%sw_up_band)
      call check3('sw_dn_band',h%sw_dn_band,d%sw_dn_band)
      if (associated(h%sw_dn_direct_band)) call check3('sw_dn_direct_band',h%sw_dn_direct_band,d%sw_dn_direct_band)
      if (associated(h%sw_up_clear_band)) then
        call check3('sw_up_clear_band',h%sw_up_clear_band,d%sw_up_clear_band)
        call check3('sw_dn_clear_band',h%sw_dn_clear_band,d%sw_dn_clear_band)
        if (associated(h%sw_dn_direct_clear_band)) &
             & call check3('sw_dn_direct_clear_band',h%sw_dn_direct_clear_band,d%sw_dn_direct_clear_band)
      end if
    end if
  end subroutine compare
end program omp_tripleclouds_sw_block_experimental
