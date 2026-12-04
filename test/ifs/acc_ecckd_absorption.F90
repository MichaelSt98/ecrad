! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_ecckd_absorption
#if defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_host
#elif defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#endif
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_ecckd_gas, only : IConcDependenceNone, IConcDependenceLinear, &
       & IConcDependenceRelativeLinear, IConcDependenceLUT
  implicit none
  integer, parameter :: ncol=4, nlev=3, ng=3, ngas=4, first=2, last=4
  type(ckd_model_type) :: model
  real(jprb) :: pressure(ncol,nlev+1), temperature(first:last,nlev)
  real(jprb) :: mixing(ncol,nlev,ngas), scaling(ngas)
  real(jprb) :: host_od(ng,nlev,first:last), device_od(ng,nlev,first:last)
  real(jprb) :: host_rayleigh(ng,nlev,first:last), device_rayleigh(ng,nlev,first:last)
  real(jprb) :: err, tol
  integer :: jcol, jlev, jgas, jg, jp, jt, jc, ipass, on_host

  model%ng = ng
  model%ngas = ngas
  model%npress = 2
  model%ntemp = 2
  model%log_pressure1 = log(20000.0_jprb)
  model%d_log_pressure = log(5.0_jprb)
  model%d_temperature = 100.0_jprb
  model%is_sw = .true.
  allocate(model%temperature1(2), model%rayleigh_molar_scat(ng), model%single_gas(ngas))
  model%temperature1 = [180.0_jprb, 220.0_jprb]
  model%rayleigh_molar_scat = 1.0e-7_jprb
  do jgas = 1,ngas
    model%single_gas(jgas)%i_gas_code = jgas
    if (jgas < ngas) then
      allocate(model%single_gas(jgas)%molar_abs(ng,2,2))
      do jt=1,2
        do jp=1,2
          do jg=1,ng
            model%single_gas(jgas)%molar_abs(jg,jp,jt) = &
                 & real(jgas+jg+2*jp+3*jt,jprb)*1.0e-6_jprb
          end do
        end do
      end do
    else
      allocate(model%single_gas(jgas)%molar_abs_conc(ng,2,2,2))
      do jc=1,2
        do jt=1,2
          do jp=1,2
            do jg=1,ng
              model%single_gas(jgas)%molar_abs_conc(jg,jp,jt,jc) = &
                   & real(jg+2*jp+3*jt+4*jc,jprb)*1.0e-6_jprb
            end do
          end do
        end do
      end do
      model%single_gas(jgas)%n_mole_frac = 2
      model%single_gas(jgas)%log_mole_frac1 = log(0.01_jprb)
      model%single_gas(jgas)%d_log_mole_frac = log(10.0_jprb)
    end if
  end do
  model%single_gas(1)%i_conc_dependence = IConcDependenceNone
  model%single_gas(2)%i_conc_dependence = IConcDependenceLinear
  model%single_gas(3)%i_conc_dependence = IConcDependenceRelativeLinear
  model%single_gas(3)%reference_mole_frac = 0.01_jprb
  model%single_gas(4)%i_conc_dependence = IConcDependenceLUT
  do jlev=1,nlev+1
    do jcol=1,ncol
      pressure(jcol,jlev) = real(10000 + 20000*jlev + 100*jcol,jprb)
    end do
  end do
  temperature = 245.0_jprb
  mixing = 0.03_jprb
  mixing(2,2,4) = 0.0_jprb
  scaling = [1.0_jprb, 0.75_jprb, 1.25_jprb, 0.5_jprb]
  tol = 100.0_jprb*epsilon(1.0_jprb)
  !$acc enter data copyin(model,pressure,temperature,mixing,scaling) create(device_od,device_rayleigh)
  call model%create_device()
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
  do ipass=1,2
    if (ipass == 1) then
      call model%calc_optical_depth(ncol,nlev,first,last,ngas,pressure,temperature,mixing,host_od, &
           & rayleigh_od_fl=host_rayleigh, concentration_scaling=scaling)
      call model%calc_optical_depth_acc(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od, &
           & rayleigh_od_fl=device_rayleigh, concentration_scaling=scaling)
    else
      call model%calc_optical_depth(ncol,nlev,first,last,ngas,pressure,temperature,mixing,host_od, &
           & rayleigh_od_fl=host_rayleigh)
      call model%calc_optical_depth_acc(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od, &
           & rayleigh_od_fl=device_rayleigh)
    end if
    !$acc update host(device_od,device_rayleigh) async(1)
    !$acc wait(1)
    err = maxval(abs(device_od-host_od))
    if (err > tol*maxval(abs(host_od))) error stop 'absorption mismatch'
    err = maxval(abs(device_rayleigh-host_rayleigh))
    if (err > tol*maxval(abs(host_rayleigh))) error stop 'Rayleigh mismatch'
  end do
  call model%delete_device()
  !$acc wait(1)
  !$acc exit data delete(model,pressure,temperature,mixing,scaling,device_od,device_rayleigh)
end program acc_ecckd_absorption
