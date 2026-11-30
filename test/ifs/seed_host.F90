! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Check that explicit host seed initialization respects the active range.
program seed_host
  use radiation_single_level, only : single_level_type
  implicit none

  type(single_level_type) :: single_level

  allocate(single_level%iseed(7))
  single_level%iseed = -1
  call single_level%init_seed_simple(3, 5, lacc=.false.)

  if (any(single_level%iseed /= [-1, -1, 3, 4, 5, -1, -1])) then
    error stop 'Host seed initialization modified the wrong columns'
  end if

  deallocate(single_level%iseed)
end program seed_host
