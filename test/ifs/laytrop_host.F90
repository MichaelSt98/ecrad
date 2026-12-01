! The GPU RRTMG reduction must also work on unmapped host arrays and blocks.
program laytrop_host
  use parkind1, only : jpim
  implicit none
#include "rrtm_utils.intfb.h"
  integer(jpim) :: trop(8), low, high

  trop = [1, 2, 9, 4, 7, 3, 10, 11]
  call compute_laytrop_min_max(3, 6, trop(3:6), low, high, lacc=.false.)
  if (low /= 3 .or. high /= 9) error stop 'incorrect active-block reduction'
  call compute_laytrop_min_max(5, 5, trop(5:5), low, high, lacc=.false.)
  if (low /= 7 .or. high /= 7) error stop 'incorrect single-column reduction'
end program laytrop_host
