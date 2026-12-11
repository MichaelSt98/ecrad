! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Standalone runtime check: no ecRad or NetCDF dependency.
program amd_openmp_preflight
  use omp_lib, only : omp_get_num_devices, omp_is_initial_device
  implicit none
  integer, parameter :: IFirst = 5, ILast = 29
  integer :: input(IFirst:ILast), output(IFirst:ILast), jcol
  logical :: is_initial_device

  if (omp_get_num_devices() < 1) error stop 'No OpenMP target device'
  input = [(jcol, jcol=IFirst,ILast)]
  output = -1
  is_initial_device = .true.

  !$omp target data map(to:input) map(alloc:output)
  !$omp target map(from:is_initial_device)
  is_initial_device = omp_is_initial_device()
  !$omp end target
  if (is_initial_device) error stop 'OpenMP target ran on the host'

  !$omp target teams distribute parallel do map(alloc:input,output)
  do jcol = IFirst, ILast
    output(jcol) = 2 * input(jcol)
  end do
  !$omp end target teams distribute parallel do
  !$omp target update from(output)
  if (any(output /= 2 * input)) error stop 'Initial target result is wrong'

  ! Refresh a partial range without remapping; keep the two end columns.
  input(IFirst+1:ILast-1) = input(IFirst+1:ILast-1) + 100
  !$omp target update to(input(IFirst+1:ILast-1))
  !$omp target teams distribute parallel do map(alloc:input,output)
  do jcol = IFirst+1, ILast-1
    output(jcol) = 2 * input(jcol)
  end do
  !$omp end target teams distribute parallel do
  !$omp target update from(output)
  if (any(output /= 2 * input)) error stop 'Refreshed target result is wrong'
  !$omp end target data

  print *, 'OpenMP device and partial mapped update passed'
end program amd_openmp_preflight
