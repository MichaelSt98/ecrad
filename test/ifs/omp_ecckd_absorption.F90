! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program omp_ecckd_absorption
  use omp_lib, only : omp_is_initial_device
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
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
  integer :: jcol, jlev, jgas, jg, jp, jt, jc, ipass
  logical :: on_host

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
  on_host = .true.
  !$omp target map(from:on_host)
  on_host = omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'device execution required'
  ! The first gas is a composite and may have gas code zero.
  model%single_gas(1)%i_gas_code = 0
  do ipass=1,2
    if (ipass == 1) then
      call model%calc_optical_depth(ncol,nlev,first,last,ngas,pressure,temperature,mixing,host_od, &
           & rayleigh_od_fl=host_rayleigh, concentration_scaling=scaling)
      call model%calc_optical_depth_omp(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od, &
           & rayleigh_od_fl=device_rayleigh, concentration_scaling=scaling)
    else
      call model%calc_optical_depth(ncol,nlev,first,last,ngas,pressure,temperature,mixing,host_od)
      call model%calc_optical_depth_omp(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od)
    end if
    call check_od()
    if (ipass == 1) then
      if (.not. all(ieee_is_finite(device_rayleigh))) error stop 'nonfinite Rayleigh output'
      err = maxval(abs(device_rayleigh-host_rayleigh))
      if (err > tol*maxval(abs(host_rayleigh))) error stop 'Rayleigh mismatch'
    end if
  end do
  ! Explicitly own each table and the atmospheric inputs over multiple calls.
  associate(t1 => model%single_gas(1)%molar_abs, t2 => model%single_gas(2)%molar_abs, &
       & t3 => model%single_gas(3)%molar_abs, t4 => model%single_gas(4)%molar_abs_conc, &
       & tt => model%temperature1, ray => model%rayleigh_molar_scat)
    !$omp target data map(to:pressure,temperature,mixing,t1,t2,t3,t4,tt,ray) map(alloc:device_od,device_rayleigh)
    do ipass=1,2
      if (ipass == 2) then
        mixing = mixing*1.1_jprb
        !$omp target update to(mixing)
      end if
      call model%calc_optical_depth(ncol,nlev,first,last,ngas,pressure,temperature,mixing,host_od, &
           & rayleigh_od_fl=host_rayleigh,concentration_scaling=scaling)
      device_od = -999.0_jprb
      call model%calc_optical_depth_omp(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od, &
           & rayleigh_od_fl=device_rayleigh,concentration_scaling=scaling)
      if (any(device_od /= -999.0_jprb)) error stop 'output copied prematurely'
      !$omp target update from(device_od,device_rayleigh)
      call check_od()
      if (maxval(abs(device_rayleigh-host_rayleigh)) > tol*maxval(abs(host_rayleigh))) &
           & error stop 'resident Rayleigh mismatch'
    end do
    ! A host-only table edit must be invisible until the explicit update.
    t2 = 2.0_jprb*t2
    call model%calc_optical_depth_omp(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od, &
         & concentration_scaling=scaling)
    !$omp target update from(device_od)
    call check_od()
    !$omp target update to(t2)
    call model%calc_optical_depth(ncol,nlev,first,last,ngas,pressure,temperature,mixing,host_od, &
         & concentration_scaling=scaling)
    call model%calc_optical_depth_omp(ncol,nlev,first,last,ngas,pressure,temperature,mixing,device_od, &
         & concentration_scaling=scaling)
    !$omp target update from(device_od)
    call check_od()
    !$omp end target data
  end associate
contains
  subroutine check_od()
    if (.not. all(ieee_is_finite(device_od))) error stop 'nonfinite absorption output'
    err = maxval(abs(device_od-host_od))
    if (err > tol*maxval(abs(host_od))) error stop 'absorption mismatch'
  end subroutine check_od
end program omp_ecckd_absorption
