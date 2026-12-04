! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_general_cloud_interface
  use parkind1, only : jprb
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use ieee_arithmetic, only : ieee_is_finite
  use radiation_config, only : config_type
  use radiation_cloud, only : cloud_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_general_cloud_optics, only : general_cloud_optics
  use radiation_general_cloud_optics_data, only : general_cloud_optics_type
  implicit none
  integer, parameter :: ng=3, nlev=3, ncol=9, first=3, last=7, ntype=2
  type(config_type) :: config
  type(cloud_type) :: cloud
  type(thermodynamics_type) :: thermodynamics
  real(jprb) :: od_lw(ng,nlev,first:last), ssa_lw(ng,nlev,first:last), g_lw(ng,nlev,first:last)
  real(jprb) :: od_sw(ng,nlev,first:last), ssa_sw(ng,nlev,first:last), g_sw(ng,nlev,first:last)
  real(jprb) :: expected(ng,nlev,first:last,6)
  integer :: jcol,jlev,jtype,mode,on_host

  config%do_lw=.true.
  config%do_sw=.true.
  config%n_cloud_types=ntype
  config%n_bands_lw=ng
  config%n_bands_sw=ng
  ! Padded scattering outputs let the same mappings cover both LW modes.
  config%n_bands_lw_if_scattering=ng
  config%cloud_fraction_threshold=0.01_jprb
  allocate(config%cloud_optics_lw(ntype),config%cloud_optics_sw(ntype))
  do jtype=1,ntype
    call setup_table(config%cloud_optics_lw(jtype),jtype)
    call setup_table(config%cloud_optics_sw(jtype),jtype)
  end do
  allocate(cloud%fraction(ncol,nlev),cloud%mixing_ratio(ncol,nlev,ntype),cloud%effective_radius(ncol,nlev,ntype))
  allocate(thermodynamics%pressure_hl(ncol,nlev+1))
  do jcol=1,ncol
    do jlev=1,nlev+1
      thermodynamics%pressure_hl(jcol,jlev)=real(1000+22000*jlev+7*jcol,jprb)
    end do
    do jlev=1,nlev
      cloud%fraction(jcol,jlev)=0.1_jprb*mod(jcol+jlev,6)
      do jtype=1,ntype
        cloud%mixing_ratio(jcol,jlev,jtype)=1.0e-5_jprb*mod(jcol+jlev+jtype,4)
        cloud%effective_radius(jcol,jlev,jtype)=real(mod(jcol+2*jlev+jtype,8),jprb)*1.0e-6_jprb
      end do
    end do
  end do
  cloud%fraction(first,2)=1.0e-6_jprb
  !$acc enter data copyin(config,cloud,thermodynamics)
  !$acc enter data copyin(config%cloud_optics_lw,config%cloud_optics_sw,cloud%fraction, &
  !$acc cloud%mixing_ratio,cloud%effective_radius,thermodynamics%pressure_hl) &
  !$acc create(od_lw,ssa_lw,g_lw,od_sw,ssa_sw,g_sw)
  do jtype=1,ntype
    call config%cloud_optics_lw(jtype)%create_device()
    call config%cloud_optics_sw(jtype)%create_device()
  end do
#if defined(_OPENACC)
  !$acc serial copyout(on_host)
  on_host = 0
  if (acc_on_device(acc_device_host)) on_host = 1
  !$acc end serial
#elif defined(OMPGPU)
  on_host = 0
  !$omp target map(tofrom: on_host)
  if (omp_is_initial_device()) on_host = 1
  !$omp end target
#endif
#if defined(_OPENACC)
  if (on_host /= 0) error stop 'device execution required'
#endif
  do mode=0,7
    config%is_homogeneous=btest(mode,0)
    config%do_lw_cloud_scattering=btest(mode,1)
    config%do_sw_delta_scaling_with_gases=btest(mode,2)
    !$acc update device(config%is_homogeneous,config%do_lw_cloud_scattering,config%do_sw_delta_scaling_with_gases)
    ssa_lw=0.0_jprb
    g_lw=0.0_jprb
    call general_cloud_optics(nlev,first,last,config,thermodynamics,cloud,od_lw,ssa_lw,g_lw,od_sw,ssa_sw,g_sw)
    expected(:,:,:,1)=od_lw
    expected(:,:,:,2)=ssa_lw
    expected(:,:,:,3)=g_lw
    expected(:,:,:,4)=od_sw
    expected(:,:,:,5)=ssa_sw
    expected(:,:,:,6)=g_sw
    od_lw=-777.0_jprb
    ssa_lw=-777.0_jprb
    g_lw=-777.0_jprb
    od_sw=-777.0_jprb
    ssa_sw=-777.0_jprb
    g_sw=-777.0_jprb
    call general_cloud_optics(nlev,first,last,config,thermodynamics,cloud, &
         & od_lw,ssa_lw,g_lw,od_sw,ssa_sw,g_sw,do_device_outputs=.true.)
    if (any(od_lw /= -777.0_jprb) .or. any(ssa_lw /= -777.0_jprb) .or. any(g_lw /= -777.0_jprb) &
         & .or. any(od_sw /= -777.0_jprb) .or. any(ssa_sw /= -777.0_jprb) .or. any(g_sw /= -777.0_jprb)) then
      error stop 'resident cloud outputs unexpectedly downloaded'
    end if
    !$acc update host(od_lw,ssa_lw,g_lw,od_sw,ssa_sw,g_sw) async(1)
    !$acc wait(1)
    call check(od_lw,expected(:,:,:,1))
    if (config%do_lw_cloud_scattering) then
      call check(ssa_lw,expected(:,:,:,2))
      call check(g_lw,expected(:,:,:,3))
    end if
    call check(od_sw,expected(:,:,:,4))
    call check(ssa_sw,expected(:,:,:,5))
    call check(g_sw,expected(:,:,:,6))
    print *, 'general cloud interface mode ',mode,' passed'
  end do
  ! Real absorption-only configurations pass zero-extent scattering arrays.
  ! Keep this separate from the padded outputs used by the mode sweep above.
  config%do_lw_cloud_scattering=.false.
  config%n_bands_lw_if_scattering=0
  !$acc update device(config%do_lw_cloud_scattering,config%n_bands_lw_if_scattering)
  call general_cloud_optics(nlev,first,last,config,thermodynamics,cloud, &
       & od_lw,ssa_lw(1:0,:,:),g_lw(1:0,:,:),od_sw,ssa_sw,g_sw)
  expected(:,:,:,1)=od_lw
  expected(:,:,:,4)=od_sw
  expected(:,:,:,5)=ssa_sw
  expected(:,:,:,6)=g_sw
  call general_cloud_optics(nlev,first,last,config,thermodynamics,cloud, &
       & od_lw,ssa_lw(1:0,:,:),g_lw(1:0,:,:),od_sw,ssa_sw,g_sw,do_device_outputs=.true.)
  !$acc update host(od_lw,od_sw,ssa_sw,g_sw) async(1)
  !$acc wait(1)
  call check(od_lw,expected(:,:,:,1))
  call check(od_sw,expected(:,:,:,4))
  call check(ssa_sw,expected(:,:,:,5))
  call check(g_sw,expected(:,:,:,6))
  print *, 'general cloud zero-extent scattering outputs passed'
  do jtype=1,ntype
    call config%cloud_optics_lw(jtype)%delete_device()
    call config%cloud_optics_sw(jtype)%delete_device()
  end do
  !$acc wait(1)
  !$acc exit data delete(config%cloud_optics_lw,config%cloud_optics_sw,cloud%fraction, &
  !$acc cloud%mixing_ratio,cloud%effective_radius,thermodynamics%pressure_hl,od_lw,ssa_lw,g_lw,od_sw,ssa_sw,g_sw)
  !$acc exit data delete(config,cloud,thermodynamics)
  deallocate(cloud%fraction,cloud%mixing_ratio,cloud%effective_radius,thermodynamics%pressure_hl)
contains
  subroutine setup_table(optics,itype)
    type(general_cloud_optics_type), intent(inout) :: optics
    integer, intent(in) :: itype
    integer :: jg,jre
    optics%n_effective_radius=3
    optics%effective_radius_0=1.0e-6_jprb
    optics%d_effective_radius=2.0e-6_jprb
    allocate(optics%mass_ext(ng,3),optics%ssa(ng,3),optics%asymmetry(ng,3))
    do jre=1,3
      do jg=1,ng
        optics%mass_ext(jg,jre)=real(jg+2*jre+itype,jprb)
        optics%ssa(jg,jre)=0.08_jprb*real(jg+jre,jprb)
        optics%asymmetry(jg,jre)=0.05_jprb*real(jg+jre,jprb)
      end do
    end do
  end subroutine setup_table

  subroutine check(actual,reference)
    real(jprb), intent(in) :: actual(:,:,:),reference(:,:,:)
    if (.not. all(ieee_is_finite(actual))) error stop 'nonfinite cloud optics'
    if (maxval(abs(actual-reference)) > 100.0_jprb*epsilon(1.0_jprb)*max(1.0_jprb,maxval(abs(reference)))) then
      error stop 'cloud interface mismatch'
    end if
  end subroutine check
end program acc_general_cloud_interface
