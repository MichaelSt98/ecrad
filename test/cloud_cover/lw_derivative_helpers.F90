! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
program lw_derivative_helpers
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan, ieee_positive_inf
  use parkind1, only : jprb
  use radiation_lw_derivatives, only : calc_lw_derivatives_ica, modify_lw_derivatives_ica, &
       & calc_lw_derivatives_matrix, calc_lw_derivatives_region
  implicit none
  integer, parameter :: ng=3, nlev=3, ncol=5
  real(jprb), parameter :: tol=100.0_jprb*epsilon(1.0_jprb)
  real(jprb) :: trans(ng,nlev), surface(ng), expected(nlev+1), actual(ncol,nlev+1)
  real(jprb) :: accum(ng), previous(nlev+1), ica_reference(nlev+1), invalid(nlev+1)
  real(jprb), allocatable :: uninitialized(:,:)
  integer :: jg, jlev, jcol, nreg

  surface = [1.0_jprb, 2.0_jprb, 4.0_jprb]
  do jlev=1,nlev
    do jg=1,ng
      trans(jg,jlev) = 0.4_jprb + 0.05_jprb*real(jg+jlev,jprb)
    end do
  end do
  accum = surface/sum(surface)
  expected(nlev+1) = 1.0_jprb
  do jlev=nlev,1,-1
    accum = accum*trans(:,jlev)
    expected(jlev) = sum(accum)
  end do
  ica_reference = expected
  ! Exercise the same predicate used by assert_close, on both operands.
  ! Do not compare or subtract a nonfinite value under enabled FP traps.
  invalid = ica_reference
  invalid(1) = ieee_value(0.0_jprb,ieee_quiet_nan)
  if (rows_close(invalid,ica_reference)) error stop 'checker accepted NaN value'
  if (rows_close(ica_reference,invalid)) error stop 'checker accepted NaN reference'
  invalid(1) = ieee_value(0.0_jprb,ieee_positive_inf)
  if (rows_close(invalid,ica_reference)) error stop 'checker accepted infinite value'
  if (rows_close(ica_reference,invalid)) error stop 'checker accepted infinite reference'
  do jcol=1,ncol
    actual(jcol,:) = -real(jcol,jprb)
  end do
  call calc_lw_derivatives_ica(ng,nlev,2,trans,surface,actual)
  call assert_close(actual(2,:),expected,'ica')
  call calc_lw_derivatives_ica(ng,nlev,4,trans,surface,actual)
  call assert_close(actual(2,:),expected,'ica previous row')
  call assert_close(actual(4,:),expected,'ica second row')
  call assert_finite(actual,'ica rows')
  do jcol=1,ncol,2
    if (any(actual(jcol,:)/=-real(jcol,jprb))) error stop 'ica inactive row'
  end do
  previous = actual(2,:)
  call modify_lw_derivatives_ica(ng,nlev,1,trans*0.8_jprb,surface,0.3_jprb,actual(2:2,:))
  accum = surface/sum(surface)
  expected(nlev+1) = 1.0_jprb
  do jlev=nlev,1,-1
    accum = accum*trans(:,jlev)*0.8_jprb
    expected(jlev) = 0.7_jprb*previous(jlev) + 0.3_jprb*sum(accum)
  end do
  call assert_close(actual(2,:),expected,'strided modifier')
  call assert_finite(actual,'modifier rows')
  if (any(actual(1,:)/=-1.0_jprb) .or. any(actual(3,:)/=-3.0_jprb)) error stop 'strided neighbours'

  ! Active input is intentionally undefined; none of the calc helpers may read it.
  allocate(uninitialized(1,nlev+1))
  call calc_lw_derivatives_ica(ng,nlev,1,trans,surface,uninitialized)
  call assert_close(uninitialized(1,:),ica_reference,'uninitialized ica')
  deallocate(uninitialized)
  allocate(uninitialized(ncol,nlev+1))
  uninitialized(1,:) = -1.0_jprb
  uninitialized(3:,:) = -3.0_jprb
  call calc_lw_derivatives_ica(ng,nlev,1,trans,surface,uninitialized(2:2,:))
  call assert_close(uninitialized(2,:),ica_reference,'uninitialized strided ica')
  call assert_finite(uninitialized,'uninitialized ica neighbours')
  if (any(uninitialized(1,:)/=-1.0_jprb) .or. any(uninitialized(3:,:)/=-3.0_jprb)) &
       & error stop 'uninitialized strided neighbours'
  deallocate(uninitialized)
  do nreg=2,3
    call check_regions(nreg)
  end do

contains
  logical function rows_close(value, reference)
    real(jprb), intent(in) :: value(:), reference(:)
    rows_close = .false.
    if (.not. all(ieee_is_finite(value))) return
    if (.not. all(ieee_is_finite(reference))) return
    rows_close = maxval(abs(value-reference)) <= tol
  end function rows_close

  subroutine assert_close(value, reference, label)
    real(jprb), intent(in) :: value(:), reference(:)
    character(*), intent(in) :: label
    if (.not. rows_close(value,reference)) then
      print *, label, value, reference
      error stop 'derivative mismatch'
    end if
  end subroutine assert_close

  subroutine assert_finite(value,label)
    real(jprb), intent(in) :: value(:,:)
    character(*), intent(in) :: label
    if (.not. all(ieee_is_finite(value))) then
      print *, 'nonfinite ',label
      error stop 'nonfinite derivative field'
    end if
  end subroutine assert_finite

  subroutine check_regions(nreg)
    integer, intent(in) :: nreg
    real(jprb) :: region_trans(ng,nreg,nlev), matrix_trans(ng,nreg,nreg,nlev)
    real(jprb) :: overlap(nreg,nreg,nlev+1), before(ng,nreg), after(ng,nreg)
    real(jprb) :: region_reference(nlev+1), matrix_reference(nlev+1)
    integer :: jr, js, jl, jg

    do jl=1,nlev+1
      do js=1,nreg
        do jr=1,nreg
          overlap(jr,js,jl) = real(jr+js,jprb)/real(nreg*js+nreg*(nreg+1)/2,jprb)
        end do
      end do
    end do
    do jl=1,nlev
      do js=1,nreg
        do jg=1,ng
          region_trans(jg,js,jl) = 0.3_jprb+0.03_jprb*real(jg+js+jl,jprb)
          do jr=1,nreg
            matrix_trans(jg,jr,js,jl) = 0.02_jprb*real(jr+js,jprb)
            if (jr==js) matrix_trans(jg,jr,js,jl) = region_trans(jg,js,jl)
          end do
        end do
      end do
    end do
    before = 0.0_jprb
    before(:,1) = surface/sum(surface)
    region_reference(nlev+1) = 1.0_jprb
    do jl=nlev,1,-1
      after = 0.0_jprb
      do js=1,nreg
        do jr=1,nreg
          after(:,jr) = after(:,jr) + overlap(jr,js,jl+1)*before(:,js)
        end do
      end do
      before = after*region_trans(:,:,jl)
      region_reference(jl) = sum(before)
    end do
    before = 0.0_jprb
    before(:,1) = surface/sum(surface)
    matrix_reference(nlev+1) = 1.0_jprb
    do jl=nlev,1,-1
      after = 0.0_jprb
      do js=1,nreg
        do jr=1,nreg
          after(:,jr) = after(:,jr) + overlap(jr,js,jl+1)*before(:,js)
        end do
      end do
      before = 0.0_jprb
      do js=1,nreg
        do jr=1,nreg
          before(:,jr) = before(:,jr) + matrix_trans(:,jr,js,jl)*after(:,js)
        end do
      end do
      matrix_reference(jl) = sum(before)
    end do
    do jcol=1,ncol
      actual(jcol,:) = -real(jcol,jprb)
    end do
    call calc_lw_derivatives_region(ng,nlev,nreg,2,region_trans,overlap,surface,actual)
    call calc_lw_derivatives_region(ng,nlev,nreg,1,region_trans,overlap,surface,actual(4:4,:))
    call assert_close(actual(2,:),region_reference,'region previous')
    call assert_close(actual(4,:),region_reference,'region strided')
    call assert_finite(actual,'region rows')
    if (any(actual(1,:)/=-1.0_jprb) .or. any(actual(3,:)/=-3.0_jprb) &
         & .or. any(actual(5,:)/=-5.0_jprb)) error stop 'region inactive'
    allocate(uninitialized(1,nlev+1))
    call calc_lw_derivatives_region(ng,nlev,nreg,1,region_trans,overlap,surface,uninitialized)
    call assert_close(uninitialized(1,:),region_reference,'region undefined input')
    deallocate(uninitialized)
    allocate(uninitialized(ncol,nlev+1))
    uninitialized(1,:) = -1.0_jprb
    uninitialized(3:,:) = -3.0_jprb
    call calc_lw_derivatives_region(ng,nlev,nreg,1,region_trans,overlap,surface,uninitialized(2:2,:))
    call assert_close(uninitialized(2,:),region_reference,'region strided undefined input')
    call assert_finite(uninitialized,'region undefined neighbours')
    if (any(uninitialized(1,:)/=-1.0_jprb) .or. any(uninitialized(3:,:)/=-3.0_jprb)) &
         & error stop 'region undefined neighbours'
    deallocate(uninitialized)
    actual = -5.0_jprb
    call calc_lw_derivatives_matrix(ng,nlev,nreg,2,matrix_trans,overlap,surface,actual)
    call calc_lw_derivatives_matrix(ng,nlev,nreg,1,matrix_trans,overlap,surface,actual(4:4,:))
    call assert_close(actual(2,:),matrix_reference,'matrix previous')
    call assert_close(actual(4,:),matrix_reference,'matrix strided')
    call assert_finite(actual,'matrix rows')
    if (any(actual(1,:)/=-5.0_jprb) .or. any(actual(3,:)/=-5.0_jprb) &
         & .or. any(actual(5,:)/=-5.0_jprb)) error stop 'matrix inactive'
    allocate(uninitialized(1,nlev+1))
    call calc_lw_derivatives_matrix(ng,nlev,nreg,1,matrix_trans,overlap,surface,uninitialized)
    call assert_close(uninitialized(1,:),matrix_reference,'matrix undefined input')
    deallocate(uninitialized)
    allocate(uninitialized(ncol,nlev+1))
    uninitialized(1,:) = -1.0_jprb
    uninitialized(3:,:) = -3.0_jprb
    call calc_lw_derivatives_matrix(ng,nlev,nreg,1,matrix_trans,overlap,surface,uninitialized(2:2,:))
    call assert_close(uninitialized(2,:),matrix_reference,'matrix strided undefined input')
    call assert_finite(uninitialized,'matrix undefined neighbours')
    if (any(uninitialized(1,:)/=-1.0_jprb) .or. any(uninitialized(3:,:)/=-3.0_jprb)) &
         & error stop 'matrix undefined neighbours'
    deallocate(uninitialized)
  end subroutine check_regions
end program lw_derivative_helpers
