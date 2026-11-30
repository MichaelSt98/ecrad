! Compare the GPU RRTMG adapter on host and device with identical input.
program gpu_host_gas_optics
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_gas, only : gas_type, allocate_gas_host, ih2o, ico2, ich4, in2o, io3
  use radiation_single_level, only : single_level_type
  use radiation_thermodynamics, only : thermodynamics_type
  use radiation_ifs_rrtm, only : setup_gas_optics, device_optics => gas_optics
  use radiation_ifs_rrtm_gpu_host, only : host_optics => gas_optics
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none
  integer, parameter :: ncol=7, first=3, last=6, nlev=12
  type(config_type) :: config
  type(gas_type) :: gas
  type(single_level_type) :: surface
  type(thermodynamics_type) :: thermo
  real(jprb), allocatable :: lw(:,:,:), sw(:,:,:), ssa(:,:,:), alb(:,:), planck(:,:,:), emission(:,:), incoming(:,:)
  real(jprb), allocatable :: lw_ref(:,:,:), sw_ref(:,:,:), ssa_ref(:,:,:), planck_ref(:,:,:), emission_ref(:,:), incoming_ref(:,:)
  real(jprb) :: max_error, relative_error
  real(jprb), parameter :: tolerance=500.0_jprb*epsilon(1.0_jprb)
  character(len=512) :: data_dir
  integer :: k

  call get_command_argument(1,data_dir)
  if (len_trim(data_dir) == 0) error stop 'Supply coefficient directory'
  call setup_gas_optics(config,trim(data_dir))
  call allocate_gas_host(gas,ncol,nlev)
  call thermo%allocate(ncol,nlev)
  call surface%allocate(ncol,1,1)
  gas%mixing_ratio(:,:,ih2o) = 0.002_jprb
  gas%mixing_ratio(:,:,ico2) = 0.0006_jprb
  gas%mixing_ratio(:,:,ich4) = 1.0e-6_jprb
  gas%mixing_ratio(:,:,in2o) = 1.0e-6_jprb
  gas%mixing_ratio(:,:,io3) = 1.0e-6_jprb
  surface%cos_sza = 0.7_jprb
  surface%skin_temperature = 280.0_jprb
  do k=1,nlev+1
    thermo%pressure_hl(:,k) = 100.0_jprb*exp(log(1000.0_jprb)*real(k-1,jprb)/real(nlev,jprb))
    thermo%temperature_hl(:,k) = 200.0_jprb + 7.0_jprb*real(k,jprb)
  end do
  allocate(lw(config%n_g_lw,nlev,first:last), sw(config%n_g_sw,nlev,first:last), &
       & ssa(config%n_g_sw,nlev,first:last), alb(config%n_g_lw,first:last), &
       & planck(config%n_g_lw,nlev+1,first:last), emission(config%n_g_lw,first:last), &
       & incoming(config%n_g_sw,first:last))
  allocate(lw_ref, mold=lw)
  allocate(sw_ref, mold=sw)
  allocate(ssa_ref, mold=ssa)
  allocate(planck_ref, mold=planck)
  allocate(emission_ref, mold=emission)
  allocate(incoming_ref, mold=incoming)
  alb = 0.04_jprb
  call host_optics(ncol,nlev,first,last,config,surface,thermo,gas,lw,sw,ssa,alb,planck,emission,incoming)
  if (.not. all(ieee_is_finite(lw)) .or. .not. all(ieee_is_finite(sw)) .or. &
       & .not. all(ieee_is_finite(planck))) error stop 'Non-finite host GPU gas optics'
  lw_ref=lw
  sw_ref=sw
  ssa_ref=ssa
  planck_ref=planck
  emission_ref=emission
  incoming_ref=incoming

  !$acc enter data copyin(config,surface,thermo,gas,alb)
  !$omp target enter data map(to:config,surface,thermo,gas,alb)
  call config%create_device()
  call surface%create_device()
  call surface%update_device()
  call thermo%create_device()
  call thermo%update_device()
  call gas%create_device()
  call gas%update_device()
  !$acc data create(lw,sw,ssa,planck,emission,incoming)
  !$omp target data map(alloc:lw,sw,ssa,planck,emission,incoming)
  call device_optics(ncol,nlev,first,last,config,surface,thermo,gas,lw,sw,ssa,alb,planck,emission,incoming)
  !$acc update host(lw,sw,ssa,planck,emission,incoming) wait(1)
  !$omp target update from(lw,sw,ssa,planck,emission,incoming)
  !$omp end target data
  !$acc end data
  call gas%delete_device()
  call thermo%delete_device()
  call surface%delete_device()
  call config%delete_device()
  !$acc exit data delete(config,surface,thermo,gas,alb)
  !$omp target exit data map(delete:config,surface,thermo,gas,alb)

  max_error=max(maxval(abs(lw-lw_ref)),maxval(abs(sw-sw_ref)),maxval(abs(ssa-ssa_ref)), &
       & maxval(abs(planck-planck_ref)),maxval(abs(emission-emission_ref)),maxval(abs(incoming-incoming_ref)))
  relative_error=max(maxval(abs(lw-lw_ref)/max(1.0_jprb,abs(lw_ref))), &
       & maxval(abs(sw-sw_ref)/max(1.0_jprb,abs(sw_ref))), &
       & maxval(abs(ssa-ssa_ref)/max(1.0_jprb,abs(ssa_ref))), &
       & maxval(abs(planck-planck_ref)/max(1.0_jprb,abs(planck_ref))), &
       & maxval(abs(emission-emission_ref)/max(1.0_jprb,abs(emission_ref))), &
       & maxval(abs(incoming-incoming_ref)/max(1.0_jprb,abs(incoming_ref))))
  print *, 'lw host/device/max error:',maxval(abs(lw_ref)),maxval(abs(lw)),maxval(abs(lw-lw_ref))
  print *, 'sw host/device/max error:',maxval(abs(sw_ref)),maxval(abs(sw)),maxval(abs(sw-sw_ref))
  print *, 'ssa host/device/max error:',maxval(abs(ssa_ref)),maxval(abs(ssa)),maxval(abs(ssa-ssa_ref))
  print *, 'planck host/device/max error:',maxval(abs(planck_ref)),maxval(abs(planck)),maxval(abs(planck-planck_ref))
  print *, 'emission host/device/max error:',maxval(abs(emission_ref)),maxval(abs(emission)),maxval(abs(emission-emission_ref))
  print *, 'incoming host/device/max error:',maxval(abs(incoming_ref)),maxval(abs(incoming)),maxval(abs(incoming-incoming_ref))
  do k=first,last
    print *, 'incoming sums, column',k, sum(incoming_ref(:,k)),sum(incoming(:,k))
  end do
  print *, 'max gas optics absolute/relative error:',max_error,relative_error
  if (.not. all(ieee_is_finite(lw)) .or. .not. all(ieee_is_finite(sw)) .or. &
       & .not. all(ieee_is_finite(ssa)) .or. .not. all(ieee_is_finite(planck)) .or. &
       & .not. all(ieee_is_finite(emission)) .or. .not. all(ieee_is_finite(incoming))) &
       & error stop 'Non-finite device optics'
  if (relative_error > tolerance) error stop 'GPU host/device optics differ'
end program gpu_host_gas_optics
