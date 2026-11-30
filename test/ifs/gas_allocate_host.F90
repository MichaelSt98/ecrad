! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Explicit host allocation must initialize missing gases even in GPU builds.
program gas_allocate_host
  use parkind1, only : jprb
  use radiation_gas, only : gas_type, allocate_gas_host
  implicit none
  type(gas_type) :: gas
  integer :: iteration

  do iteration=1,2
    call allocate_gas_host(gas,7,4)
    if (any(gas%mixing_ratio /= 0.0_jprb)) error stop 'Host gas allocation was not initialized'
    gas%mixing_ratio = 1.0_jprb
    call gas%deallocate()
  end do
end program gas_allocate_host
