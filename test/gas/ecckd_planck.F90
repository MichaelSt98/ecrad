! (C) Copyright 2026- ECMWF. Licensed under the Apache Licence Version 2.0.
!
! Host regression for the native ecCKD Planck table lookup. Synthetic tables
! are not a physical model. In particular, negative temperatures test only
! the implemented arithmetic, not physical validity. This test makes no
! assertions about malformed tables, nonfinite temperatures, integer overflow
! in the lookup index, or overlapping input/output actual arguments.
program ecckd_planck
  use parkind1, only : jprb, jprd
  use radiation_ecckd, only : ckd_model_type
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite
  implicit none

  real(jprd), parameter :: TableA(2,4) = reshape([ &
       4.0_jprd, 7.0_jprd, 9.0_jprd, 11.0_jprd, &
       17.0_jprd, 23.0_jprd, 31.0_jprd, 37.0_jprd ], [2,4])
  real(jprd), parameter :: TableB(2,4) = reshape([ &
       6.0_jprd, 3.0_jprd, 14.0_jprd, 13.0_jprd, &
       26.0_jprd, 29.0_jprd, 46.0_jprd, 51.0_jprd ], [2,4])
  real(jprd), parameter :: TableC(3,3) = reshape([ &
       2.0_jprd, 5.0_jprd, 8.0_jprd, &
       6.0_jprd, 12.0_jprd, 20.0_jprd, &
       18.0_jprd, 25.0_jprd, 38.0_jprd ], [3,3])
  real(jprb), parameter :: Sentinel = -9999.0_jprb
  type(ckd_model_type) :: model
  character(len=32) :: mode
  integer :: failures
  real(jprd) :: max_abs_error, max_scaled_error, max_tolerance

  failures = 0
  max_abs_error = 0.0_jprd
  max_scaled_error = 0.0_jprd
  max_tolerance = 0.0_jprd
  call get_command_argument(1, mode)
  if (mode /= '' .and. mode /= 'corrupt_expected' .and. mode /= 'miss_refresh') then
    error stop 'unknown negative-control mode'
  end if

  call set_model(TableA, 128.0_jprb, 16.0_jprb)
  call check_model('A1', TableA, 128.0_jprd, 16.0_jprd)
  ! Negative control: skip the B perturbation, to check oracle sensitivity.
  ! This does not simulate or establish an actual stale-cache defect.
  if (mode /= 'miss_refresh') call set_model(TableB, 128.0_jprb, 16.0_jprb)
  call check_model('B', TableB, 128.0_jprd, 16.0_jprd)
  call set_model(TableA, 128.0_jprb, 16.0_jprb)
  call check_model('A2', TableA, 128.0_jprd, 16.0_jprd)
  call set_model(TableC, 160.0_jprb, 32.0_jprb)
  call check_model('C', TableC, 160.0_jprd, 32.0_jprd)
  call check_zero_gpoints()

  print '(a,es24.16e3)', 'max absolute error = ', max_abs_error
  print '(a,es24.16e3)', 'max error / (epsilon * scale) = ', max_scaled_error
  print '(a,es24.16e3)', 'max absolute tolerance = ', max_tolerance
  if (failures /= 0) then
    print '(a,i0)', 'ecckd_planck failures: ', failures
    error stop 1
  end if
  print '(a)', 'ecckd_planck: PASS'

contains

  subroutine set_model(table, first, step)
    real(jprd), intent(in) :: table(:,:)
    real(jprb), intent(in) :: first, step
    model%ng = size(table,1)
    model%nplanck = size(table,2)
    model%temperature1_planck = first
    model%d_temperature_planck = step
    ! Allocatable assignment changes shape for C, and updates the same object
    ! in place for A -> B -> A. Other model fields are not used by this API.
    model%planck_function = real(table, jprb)
  end subroutine set_model

  subroutine check_model(label, table, first, step)
    character(len=*), intent(in) :: label
    real(jprd), intent(in) :: table(:,:), first, step
    real(jprb), allocatable :: temperatures(:), output(:,:)
    real(jprd) :: expected, actual, error, scale, tolerance, x
    integer :: nt, jg, jt, row, col

    ! Odd elements are real inputs, even elements are guards. Include both
    ! nearest neighbours of the first and final knots, every subsequent knot,
    ! brackets, repeated inputs and a finite high extrapolation. Values around
    ! the final knot exercise that boundary but tolerance alone cannot prove
    ! branch selection: interpolation and extrapolation use the same segment.
    nt = 2*size(table,2) + 8
    allocate(temperatures(2*nt), output(size(table,1)+4,nt+4))
    temperatures = Sentinel
    temperatures(1) = -16.0_jprb
    temperatures(3) = 0.0_jprb
    temperatures(5) = real(first/2.0_jprd, jprb)
    temperatures(7) = nearest(real(first,jprb), -1.0_jprb)
    temperatures(9) = real(first,jprb)
    temperatures(11) = nearest(real(first,jprb), 1.0_jprb)
    do jt = 2,size(table,2)
      temperatures(2*(2*jt+3)-1) = real(first+(real(jt,jprd)-1.5_jprd)*step,jprb)
      temperatures(2*(2*jt+4)-1) = real(first+(real(jt,jprd)-1.0_jprd)*step,jprb)
    end do
    temperatures(2*(nt-3)-1) = nearest(real(first+real(size(table,2)-1,jprd)*step,jprb), -1.0_jprb)
    temperatures(2*(nt-2)-1) = nearest(real(first+real(size(table,2)-1,jprd)*step,jprb), 1.0_jprb)
    temperatures(2*(nt-1)-1) = real(first+(real(size(table,2),jprd)+1.0_jprd)*step,jprb)
    temperatures(2*nt-1) = temperatures(9)
    output = Sentinel

    ! Both actual arguments are sections, and temperature is strided. Input
    ! and output are distinct allocations, as required by Fortran alias rules.
    call model%calc_planck_function(nt, temperatures(1:2*nt:2), output(3:size(table,1)+2,3:nt+2))
    do col = 1,nt+4
      do row = 1,size(table,1)+4
        if (row >= 3 .and. row <= size(table,1)+2 .and. col >= 3 .and. col <= nt+2) then
          jg = row-2
          jt = col-2
          x = real(temperatures(2*jt-1),jprd)
          expected = reference(table(jg,:), first, step, x)
          if (mode == 'corrupt_expected' .and. label == 'A1' .and. jt == 5 .and. jg == 1) &
               expected = expected + 1.0_jprd
          actual = real(output(row,col),jprd)
          if (.not. ieee_is_finite(actual)) then
            print *, label, ': nonfinite output at ', jg, jt
            failures = failures + 1
          else
            error = abs(actual-expected)
            scale = max(1.0_jprd, abs(expected), maxval(abs(table(jg,:))))
            tolerance = 32.0_jprd * real(epsilon(1.0_jprb),jprd) * scale
            max_tolerance = max(max_tolerance,tolerance)
            max_abs_error = max(max_abs_error,error)
            max_scaled_error = max(max_scaled_error,error/(real(epsilon(1.0_jprb),jprd)*scale))
            if (error > tolerance) then
              print *, label, ': mismatch at ', jg, jt, ' actual, expected: ', actual, expected
              failures = failures + 1
            end if
          end if
        else if (output(row,col) /= Sentinel) then
          print *, label, ': overwritten output guard at ', row, col
          failures = failures + 1
        end if
      end do
    end do
    if (any(temperatures(2:2*nt:2) /= Sentinel)) then
      print *, label, ': overwritten temperature guard'
      failures = failures + 1
    end if

    ! A zero-sized output section is a valid explicit-shape actual for nt=0.
    output = Sentinel
    call model%calc_planck_function(0, temperatures(1:0:2), output(3:size(table,1)+2,3:2))
    if (any(output /= Sentinel)) then
      print *, label, ': nt=0 modified output guards'
      failures = failures + 1
    end if
  end subroutine check_model

  subroutine check_zero_gpoints()
    ! Zero g points give a valid zero-sized first dimension, while nt remains
    ! nonzero. All table indices and temperature coordinates are valid.
    real(jprd) :: empty_table(0,3)
    real(jprb) :: temperatures(3), output(4,5)
    call set_model(empty_table, 128.0_jprb, 16.0_jprb)
    temperatures = [64.0_jprb, 144.0_jprb, 192.0_jprb]
    output = Sentinel
    call model%calc_planck_function(3, temperatures, output(3:2,2:4))
    if (any(output /= Sentinel)) then
      print *, 'zero g points: overwritten output guard'
      failures = failures + 1
    end if
  end subroutine check_zero_gpoints

  ! Bracket by comparing temperatures to explicitly constructed knots, not by
  ! reproducing the production index/weight calculation. Use double precision
  ! even when the routine under test operates in single precision.
  function reference(values, first, step, temperature) result(value)
    real(jprd), intent(in) :: values(:), first, step, temperature
    real(jprd) :: value, left
    integer :: jk, lower
    if (temperature < first) then
      value = values(1)*temperature/first
      return
    end if
    lower = size(values)-1
    do jk = 2,size(values)-1
      if (temperature < first + real(jk-1,jprd)*step) then
        lower = jk-1
        exit
      end if
    end do
    left = first + real(lower-1,jprd)*step
    value = values(lower) + (temperature-left)*(values(lower+1)-values(lower))/step
  end function reference
end program ecckd_planck
