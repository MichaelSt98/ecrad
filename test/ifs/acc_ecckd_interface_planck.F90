! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_ecckd_interface_planck
  use parkind1, only : jprb
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use radiation_config, only : config_type, IGasModelECCKD
  use radiation_ecckd_interface, only : gas_optics
  use radiation_gas, only : gas_type, IVolumeMixingRatio
  use radiation_gas_constants, only : NMaxGases
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  implicit none
  ! Non-unit start, partial 32/1024-column batches, and unused input edges.
  integer, parameter :: ncol=1041, nlev=4, first=7, last=1035
  type(config_type) :: config
  type(gas_type) :: gas
  type(single_level_type) :: single_level
  type(thermodynamics_type) :: thermodynamics
  real(jprb), allocatable :: od_lw(:,:,:), od_sw(:,:,:), ssa_sw(:,:,:), incoming(:,:)
  real(jprb), allocatable :: albedo(:,:), planck(:,:,:), emission(:,:)
  real(jprb), allocatable :: expected_planck(:,:,:), expected_emission(:,:)
  real(jprb), allocatable :: expected_od_lw(:,:,:), expected_od_sw(:,:,:), expected_ssa(:,:,:), expected_incoming(:,:)
  real(jprb) :: relative_error
  integer :: jcol, jlev, on_host

  config%do_lw=.true.
  config%do_sw=.true.
  config%i_gas_model_lw=IGasModelECCKD
  config%i_gas_model_sw=IGasModelECCKD
  call config%gas_optics_lw%read('data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc',0)
  call config%gas_optics_sw%read('data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc',0)
  config%n_g_lw=config%gas_optics_lw%ng
  config%n_g_sw=config%gas_optics_sw%ng
  allocate(thermodynamics%pressure_hl(ncol,nlev+1),thermodynamics%temperature_hl(ncol,nlev+1))
  allocate(single_level%skin_temperature(ncol),gas%mixing_ratio(ncol,nlev,NMaxGases))
  gas%iunits=IVolumeMixingRatio
  gas%scale_factor=1.0_jprb
  gas%mixing_ratio=1.0e-5_jprb
  do jcol=1,ncol
    single_level%skin_temperature(jcol)=270.0_jprb+0.01_jprb*jcol
    do jlev=1,nlev+1
      thermodynamics%pressure_hl(jcol,jlev)=real(5000+17000*jlev+3*jcol,jprb)
      thermodynamics%temperature_hl(jcol,jlev)=real(200+12*jlev,jprb)+0.01_jprb*jcol
    end do
  end do
  allocate(od_lw(config%n_g_lw,nlev,first:last),od_sw(config%n_g_sw,nlev,first:last))
  allocate(ssa_sw(config%n_g_sw,nlev,first:last),incoming(config%n_g_sw,first:last))
  allocate(albedo(config%n_g_lw,first:last),planck(config%n_g_lw,nlev+1,first:last))
  allocate(emission(config%n_g_lw,first:last),expected_planck(config%n_g_lw,nlev+1,first:last))
  allocate(expected_emission(config%n_g_lw,first:last))
  do jcol=first,last
    albedo(:,jcol)=0.02_jprb+0.00001_jprb*jcol
    call config%gas_optics_lw%calc_planck_function(nlev+1, &
         & thermodynamics%temperature_hl(jcol,:),expected_planck(:,:,jcol))
  end do
  call config%gas_optics_lw%calc_planck_function(last-first+1, &
       & single_level%skin_temperature(first:last),expected_emission)
  expected_emission=expected_emission*(1.0_jprb-albedo)

  !$acc enter data copyin(config,thermodynamics,single_level,gas)
  call config%gas_optics_lw%create_device()
  call config%gas_optics_sw%create_device()
  !$acc enter data copyin(thermodynamics%pressure_hl,thermodynamics%temperature_hl, &
  !$acc single_level%skin_temperature,gas%mixing_ratio,albedo) create(od_lw,od_sw,ssa_sw,incoming,planck,emission)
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

  ! Default caller receives host outputs; compare integrated Planck packing
  ! against the CPU table calculation, not merely another GPU packing path.
  call gas_optics(ncol,nlev,first,last,config,single_level,thermodynamics,gas, &
       & od_lw,od_sw,ssa_sw,albedo,planck,emission,incoming)
  relative_error=maxval(abs(planck-expected_planck))/maxval(abs(expected_planck))
  print *, 'default integrated Planck relative error: ',relative_error
  if (.not. (relative_error <= 100.0_jprb*epsilon(1.0_jprb))) error stop 'integrated Planck mismatch'
  relative_error=maxval(abs(emission-expected_emission))/maxval(abs(expected_emission))
  if (.not. (relative_error <= 100.0_jprb*epsilon(1.0_jprb))) error stop 'integrated emission mismatch'
  expected_od_lw=od_lw
  expected_od_sw=od_sw
  expected_ssa=ssa_sw
  expected_incoming=incoming
  od_lw=-777.0_jprb
  od_sw=-777.0_jprb
  ssa_sw=-777.0_jprb
  incoming=-777.0_jprb
  planck=-777.0_jprb
  emission=-777.0_jprb
  ! Resident absorption must not depend on the host mixing-ratio copy.
  ! Device values remain at their original physical values.
  gas%mixing_ratio=-777.0_jprb
  thermodynamics%pressure_hl=-777.0_jprb
  thermodynamics%temperature_hl=-777.0_jprb
  single_level%skin_temperature=-777.0_jprb
  albedo=-777.0_jprb
  call gas_optics(ncol,nlev,first,last,config,single_level,thermodynamics,gas, &
       & od_lw,od_sw,ssa_sw,albedo,planck,emission,incoming, &
       & do_resident_optics=.true.,do_resident_planck=.true.)
  if (any(od_lw /= -777.0_jprb) .or. any(od_sw /= -777.0_jprb) &
       & .or. any(ssa_sw /= -777.0_jprb) .or. any(incoming /= -777.0_jprb)) then
    error stop 'resident optics unexpectedly downloaded'
  end if
  if (any(planck /= -777.0_jprb) .or. any(emission /= -777.0_jprb)) then
    error stop 'resident Planck unexpectedly downloaded'
  end if
  !$acc update host(od_lw,od_sw,ssa_sw,incoming,planck,emission) async(1)
  !$acc wait(1)
  if (any(od_lw /= expected_od_lw) .or. any(od_sw /= expected_od_sw) &
       & .or. any(ssa_sw /= expected_ssa) .or. any(incoming /= expected_incoming)) then
    error stop 'resident optics mismatch'
  end if
  relative_error=maxval(abs(planck-expected_planck))/maxval(abs(expected_planck))
  print *, 'resident integrated Planck relative error: ',relative_error
  if (.not. (relative_error <= 100.0_jprb*epsilon(1.0_jprb))) error stop 'resident Planck mismatch'
  relative_error=maxval(abs(emission-expected_emission))/maxval(abs(expected_emission))
  if (.not. (relative_error <= 100.0_jprb*epsilon(1.0_jprb))) error stop 'resident emission mismatch'
  call config%gas_optics_lw%delete_device()
  call config%gas_optics_sw%delete_device()
  !$acc wait(1)
  !$acc exit data delete(od_lw,od_sw,ssa_sw,incoming,planck,emission,albedo, &
  !$acc thermodynamics%pressure_hl,thermodynamics%temperature_hl,single_level%skin_temperature,gas%mixing_ratio)
  !$acc exit data delete(config,thermodynamics,single_level,gas)
  deallocate(thermodynamics%pressure_hl,thermodynamics%temperature_hl,single_level%skin_temperature,gas%mixing_ratio)
end program acc_ecckd_interface_planck
