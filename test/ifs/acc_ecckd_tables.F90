! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_ecckd_tables
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  implicit none
  type(ckd_model_type) :: model
  integer :: errors, ipass
  real(jprb) :: temperature(4), host_planck(2,4), device_planck(2,4)
  real(jprb) :: host_solar(2,3),device_solar(2,3)

  model%ngas = 2
  model%ng = 2
  model%nplanck = 2
  model%temperature1_planck = 200.0_jprb
  model%d_temperature_planck = 50.0_jprb
  allocate(model%temperature1(2), model%planck_function(2,2))
  allocate(model%norm_solar_irradiance(2), model%norm_amplitude_solar_irradiance(2))
  allocate(model%rayleigh_molar_scat(2), model%single_gas(2))
  allocate(model%single_gas(1)%molar_abs(2,2,2))
  allocate(model%single_gas(2)%molar_abs_conc(2,2,2,2))
  model%temperature1 = 210.0_jprb
  model%planck_function = 2.0_jprb
  model%planck_function(:,2) = 4.0_jprb
  model%norm_solar_irradiance = 3.0_jprb
  model%norm_amplitude_solar_irradiance = 4.0_jprb
  model%rayleigh_molar_scat = 5.0_jprb
  model%single_gas(1)%molar_abs = 6.0_jprb
  model%single_gas(2)%molar_abs_conc = 7.0_jprb
  temperature = [100.0_jprb, 200.0_jprb, 225.0_jprb, 300.0_jprb]
  call model%calc_planck_function(size(temperature), temperature, host_planck)

  ! Repeat to test cleanup and reattachment, including optional tables.
  do ipass = 1,2
    !$acc enter data copyin(model,temperature) create(device_planck,device_solar)
    call model%create_device()
    !$acc wait(1)
    call model%calc_planck_function_acc(size(temperature), temperature, device_planck)
    !$acc update host(device_planck) async(1)
    !$acc wait(1)
    if (any(device_planck /= host_planck)) error stop 'ecCKD device Planck mismatch'
    call model%calc_incoming_sw(1200.0_jprb,host_solar)
    call model%calc_incoming_sw_acc(1200.0_jprb,device_solar,0.0_jprb)
    !$acc update host(device_solar) async(1)
    !$acc wait(1)
    if (any(device_solar /= host_solar)) error stop 'ecCKD device solar mismatch'
    call model%calc_incoming_sw(1200.0_jprb,host_solar,0.5_jprb)
    call model%calc_incoming_sw_acc(1200.0_jprb,device_solar,0.5_jprb)
    !$acc update host(device_solar) async(1)
    !$acc wait(1)
    if (any(device_solar /= host_solar)) error stop 'ecCKD device solar cycle mismatch'
    !$acc serial default(present) copyout(errors)
    errors = 0
    if (acc_on_device(acc_device_host)) errors = errors + 1
    if (model%temperature1(2) /= 210.0_jprb) errors = errors + 1
    if (model%planck_function(2,2) /= 4.0_jprb) errors = errors + 1
    if (model%norm_solar_irradiance(2) /= 3.0_jprb) errors = errors + 1
    if (model%norm_amplitude_solar_irradiance(2) /= 4.0_jprb) errors = errors + 1
    if (model%rayleigh_molar_scat(2) /= 5.0_jprb) errors = errors + 1
    if (model%single_gas(1)%molar_abs(2,2,2) /= 6.0_jprb) errors = errors + 1
    if (model%single_gas(2)%molar_abs_conc(2,2,2,2) /= 7.0_jprb) errors = errors + 1
    !$acc end serial
    if (errors /= 0) error stop 'ecCKD device table mismatch'
    call model%delete_device()
    !$acc wait(1)
    !$acc exit data delete(model,temperature,device_planck,device_solar)
  end do
end program acc_ecckd_tables
