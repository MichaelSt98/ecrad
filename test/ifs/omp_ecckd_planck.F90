! (C) Copyright 2026 ECMWF. Licensed under Apache 2.0.
program omp_ecckd_planck
  use parkind1, only : jprb
  use omp_lib, only : omp_is_initial_device
  use radiation_ecckd, only : ckd_model_type
  implicit none
  type(ckd_model_type) :: model
  real(jprb) :: temperatures(6), host(3,6), device(3,6)
  integer :: ig, it, pass
  logical :: on_host

  on_host = .true.
  !$omp target map(from:on_host)
  on_host = omp_is_initial_device()
  !$omp end target
  if (on_host) error stop 'GPU execution required'
  model%ng = 3
  model%nplanck = 4
  model%temperature1_planck = 200.0_jprb
  model%d_temperature_planck = 20.0_jprb
  allocate(model%planck_function(model%ng,model%nplanck))
  do it=1,model%nplanck
    do ig=1,model%ng
      model%planck_function(ig,it) = real(ig*it*it,jprb)
    enddo
  enddo
  temperatures = [190.0_jprb,200.0_jprb,210.0_jprb,220.0_jprb,260.0_jprb,290.0_jprb]
  do pass=1,2
    if (pass == 2) then
      temperatures = temperatures + 3.0_jprb
      model%planck_function = model%planck_function * 2.0_jprb
    endif
    call model%calc_planck_function(6,temperatures,host)
    call model%calc_planck_function_omp(6,temperatures,device)
    if (maxval(abs(host-device)) > 20.0_jprb*epsilon(1.0_jprb)*maxval(abs(host))) &
         & error stop 'Planck host/device mismatch'
  enddo

  ! The caller owns these mappings across invocations. Verify that fresh
  ! atmospheric input is explicitly updated and that the mapped output is
  ! not copied back to the host until requested.
  associate(table => model%planck_function)
    !$omp target data map(to:temperatures,table) map(alloc:device)
    do pass=1,2
      if (pass == 2) then
        temperatures = temperatures + 7.0_jprb
        !$omp target update to(temperatures)
      endif
      call model%calc_planck_function(6,temperatures,host)
      device = -999.0_jprb
      call model%calc_planck_function_omp(6,temperatures,device)
      if (any(device /= -999.0_jprb)) error stop 'resident output copied prematurely'
      !$omp target update from(device)
      if (maxval(abs(host-device)) > 20.0_jprb*epsilon(1.0_jprb)*maxval(abs(host))) &
           & error stop 'resident Planck host/device mismatch'
    enddo
    ! A host-only table edit must not change the resident table; after an
    ! explicit update the next invocation must see the new coefficients.
    call model%calc_planck_function(6,temperatures,host)
    table = table * 3.0_jprb
    call model%calc_planck_function_omp(6,temperatures,device)
    !$omp target update from(device)
    if (maxval(abs(host-device)) > 20.0_jprb*epsilon(1.0_jprb)*maxval(abs(host))) &
         & error stop 'resident Planck table unexpectedly refreshed'
    !$omp target update to(table)
    call model%calc_planck_function(6,temperatures,host)
    call model%calc_planck_function_omp(6,temperatures,device)
    !$omp target update from(device)
    if (maxval(abs(host-device)) > 20.0_jprb*epsilon(1.0_jprb)*maxval(abs(host))) &
         & error stop 'resident Planck table update not observed'
    !$omp end target data
  end associate
end program omp_ecckd_planck
