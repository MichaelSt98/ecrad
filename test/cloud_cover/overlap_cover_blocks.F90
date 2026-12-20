! (C) Copyright 2026- ECMWF.
!
! This software is licensed under the terms of the Apache Licence Version 2.0
! which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
!
! In applying this licence, ECMWF does not waive the privileges and immunities
! granted to it by virtue of its status as an intergovernmental organisation
! nor does it submit to any jurisdiction.

program overlap_cover_blocks
  use parkind1, only : jprb
  use radiation_overlap, only : calc_overlap_matrices
  implicit none

  integer, parameter :: Ncol=7, Nlev=3, Nreg=3
  real(jprb), parameter :: Sentinel=-1.0_jprb, Tol=100.0_jprb*epsilon(1.0_jprb)
  real(jprb) :: fractions(Nreg,Nlev,Ncol), overlap(Ncol,Nlev-1)
  real(jprb) :: up(Nreg,Nreg,Nlev+1,Ncol), down(Nreg,Nreg,Nlev+1,Ncol)
  real(jprb) :: up_no_cover(Nreg,Nreg,Nlev+1,Ncol), down_no_cover(Nreg,Nreg,Nlev+1,Ncol)
  real(jprb) :: cover(Ncol), expected(Ncol), empty_cover(0), cloud
  real(jprb), allocatable :: initially_undefined(:)
  real(jprb) :: one_fractions(Nreg,1,Ncol), one_overlap(Ncol,0)
  real(jprb) :: one_up(Nreg,Nreg,2,Ncol), one_down(Nreg,Nreg,2,Ncol)
  integer :: jcol, jlev, jbeta
  logical :: use_beta

  ! Zero overlap parameters give random overlap, with an independent
  ! cloud-cover expectation of one minus the product of clear fractions.
  overlap = 0.0_jprb
  do jcol=1,Ncol
    do jlev=1,Nlev
      cloud = real(mod(jcol+2*jlev,7),jprb)/8.0_jprb
      if (jcol == 2) cloud = 0.0_jprb
      fractions(:,jlev,jcol) = [1.0_jprb-cloud, cloud/2.0_jprb, cloud/2.0_jprb]
    end do
    expected(jcol) = 1.0_jprb-product(fractions(1,:,jcol))
  end do

  do jbeta=0,1
    use_beta = jbeta == 1
    cover = Sentinel
    call calc_overlap_matrices(Nlev,Nreg,2,3,fractions(:,:,2:3),overlap, &
         & up(:,:,:,2:3),down(:,:,:,2:3),cloud_cover=cover,use_beta_overlap=use_beta)
    call check(all(abs(cover(2:3)-expected(2:3)) < Tol), 'first block')
    call check(cover(1) == Sentinel .and. all(cover(4:Ncol) == Sentinel), 'first inactive columns')

    call calc_overlap_matrices(Nlev,Nreg,5,6,fractions(:,:,5:6),overlap, &
         & up(:,:,:,5:6),down(:,:,:,5:6),cloud_cover=cover,use_beta_overlap=use_beta)
    call check(all(abs(cover(2:3)-expected(2:3)) < Tol), 'preserved first block')
    call check(all(abs(cover(5:6)-expected(5:6)) < Tol), 'second block')
    call check(all(cover([1,4,7]) == Sentinel), 'second inactive columns')

    ! A zero-sized block must not touch the full cover, and a zero-sized
    ! cover is valid when there are no active columns.
    call calc_overlap_matrices(Nlev,Nreg,5,4,fractions(:,:,5:4),overlap, &
         & up(:,:,:,5:4),down(:,:,:,5:4),cloud_cover=cover,use_beta_overlap=use_beta)
    call check(all(abs(cover(2:3)-expected(2:3)) < Tol) .and. &
         & all(abs(cover(5:6)-expected(5:6)) < Tol) .and. &
         & all(cover([1,4,7]) == Sentinel), 'empty block')
    call calc_overlap_matrices(Nlev,Nreg,5,4,fractions(:,:,5:4),overlap, &
         & up(:,:,:,5:4),down(:,:,:,5:4),cloud_cover=empty_cover,use_beta_overlap=use_beta)

    ! An omitted cover must not alter either overlap matrix.
    call calc_overlap_matrices(Nlev,Nreg,2,3,fractions(:,:,2:3),overlap, &
         & up_no_cover(:,:,:,2:3),down_no_cover(:,:,:,2:3),use_beta_overlap=use_beta)
    call check(all(up_no_cover(:,:,:,2:3) == up(:,:,:,2:3)) .and. &
         & all(down_no_cover(:,:,:,2:3) == down(:,:,:,2:3)), 'absent cover matrices')

    ! The actual need not be initialized: only elements defined by calls
    ! are read. In particular, do not inspect the inactive elements.
    allocate(initially_undefined(Ncol))
    call calc_overlap_matrices(Nlev,Nreg,2,3,fractions(:,:,2:3),overlap, &
         & up(:,:,:,2:3),down(:,:,:,2:3),cloud_cover=initially_undefined,use_beta_overlap=use_beta)
    call check(all(abs(initially_undefined(2:3)-expected(2:3)) < Tol), 'undefined actual first block')
    call calc_overlap_matrices(Nlev,Nreg,5,6,fractions(:,:,5:6),overlap, &
         & up(:,:,:,5:6),down(:,:,:,5:6),cloud_cover=initially_undefined,use_beta_overlap=use_beta)
    call check(all(abs(initially_undefined(2:3)-expected(2:3)) < Tol) .and. &
         & all(abs(initially_undefined(5:6)-expected(5:6)) < Tol), 'undefined actual second block')
    deallocate(initially_undefined)

    ! One layer has no overlap parameters; cover equals its cloud fraction.
    one_fractions = fractions(:,1:1,:)
    cover = Sentinel
    call calc_overlap_matrices(1,Nreg,3,5,one_fractions(:,:,3:5),one_overlap, &
         & one_up(:,:,:,3:5),one_down(:,:,:,3:5),cloud_cover=cover,use_beta_overlap=use_beta)
    call check(all(abs(cover(3:5)-(1.0_jprb-one_fractions(1,1,3:5))) < Tol), 'one layer')
    call check(all(cover([1,2,6,7]) == Sentinel), 'one layer inactive columns')
  end do

contains
  subroutine check(condition, name)
    logical, intent(in) :: condition
    character(len=*), intent(in) :: name
    if (.not. condition) then
      print *, 'FAIL: ', name, ', beta overlap: ', use_beta
      error stop 1
    end if
  end subroutine check
end program overlap_cover_blocks
