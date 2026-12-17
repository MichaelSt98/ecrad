! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
program private_tripleclouds_regions_aba
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_regions, only : calc_region_properties
  use radiation_tripleclouds_regions_acc, only : calc_tripleclouds_regions_acc, calc_tripleclouds_cloud_flags_acc
  implicit none
  integer, parameter :: ncol=8, nlev=4, first=3, last=6
  real(jprb), parameter :: sentinel=-98765.0_jprb, threshold=0.001_jprb
  real(jprb) :: fraction(ncol,nlev), fsd(ncol,nlev), fraction_a(ncol,nlev), fsd_a(ncol,nlev)
  real(jprb) :: regions(3,nlev,ncol), scales(2:3,nlev,ncol)
  real(jprb) :: expected_regions(3,nlev,first:last), expected_scales(2:3,nlev,first:last)
  real(jprb) :: saved_regions(3,nlev,first:last), saved_scales(2:3,nlev,first:last), tol
  logical :: clear(0:nlev+1,ncol), expected_clear(0:nlev+1,first:last), saved_clear(0:nlev+1,first:last)
  integer :: top(ncol), expected_top(first:last), saved_top(first:last)
  integer :: mode, phase, i, j, on_host
  logical :: gamma
  character(len=32) :: control

  control='pass'
  if (command_argument_count() > 1) error stop 'Too many control arguments'
  if (command_argument_count() == 1) call get_command_argument(1,control)
  select case (control)
  case ('pass','stale-region','stale-mask','region-padding','scale-padding','mask-padding','top-padding','nonfinite')
  case default
    error stop 'Unknown control'
  end select
  !$acc serial copyout(on_host)
  on_host=0
  if (acc_on_device(acc_device_host)) on_host=1
  !$acc end serial
  if (on_host /= 0) error stop 'device execution required'

  do j=1,nlev
    do i=1,ncol
      fraction_a(i,j)=0.2_jprb+0.05_jprb*real(mod(i+j,7),jprb)
      fsd_a(i,j)=0.3_jprb+0.2_jprb*real(mod(2*i+j,8),jprb)
    end do
  end do
  fraction_a(first,1)=0.0_jprb
  fraction_a(last,nlev)=0.0005_jprb
  tol=100.0_jprb*epsilon(1.0_jprb)
  do mode=1,2
    gamma=mode == 2
    fraction=fraction_a
    fsd=fsd_a
    regions=sentinel
    scales=sentinel
    clear=.false.
    top=-123456
    !$acc enter data copyin(fraction,fsd,regions,scales,clear,top)
    do phase=1,3
      fraction=fraction_a
      fsd=fsd_a
      if (phase == 2) then
        fraction(first,1)=0.8_jprb
        fraction(first+1,2)=0.0_jprb
        fraction(last,nlev)=0.6_jprb
        fsd(first:last,:)=fsd(first:last,:)+0.7_jprb
      end if
      call calc_region_properties(nlev,3,first,last,gamma,fraction,fsd, &
           & expected_regions,expected_scales,threshold)
      expected_clear=.true.
      expected_top=nlev+1
      do i=first,last
        do j=nlev,1,-1
          expected_clear(j,i)=fraction(i,j) <= 0.0_jprb
          if (.not. expected_clear(j,i)) expected_top(i)=j
        end do
      end do

      ! Negative controls call one routine before refreshing B on queue 1.
      if (phase == 2 .and. control == 'stale-region') then
        call run_regions()
        !$acc update device(fraction,fsd) async(1)
        call run_mask()
      else if (phase == 2 .and. control == 'stale-mask') then
        call run_mask()
        !$acc update device(fraction,fsd) async(1)
        call run_regions()
      else
        !$acc update device(fraction,fsd) async(1)
        call run_regions()
        call run_mask()
      end if
      if (phase == 2 .and. control == 'region-padding') then
        !$acc serial present(regions) async(1)
        regions(1,1,1)=0.0_jprb
        !$acc end serial
      end if
      if (phase == 2 .and. control == 'scale-padding') then
        !$acc serial present(scales) async(1)
        scales(2,1,ncol)=0.0_jprb
        !$acc end serial
      end if
      if (phase == 2 .and. control == 'mask-padding') then
        !$acc serial present(clear) async(1)
        clear(0,1)=.true.
        !$acc end serial
      end if
      if (phase == 2 .and. control == 'top-padding') then
        !$acc serial present(top) async(1)
        top(ncol)=0
        !$acc end serial
      end if
      !$acc update host(regions,scales,clear,top) async(1)
      !$acc wait(1)
      if (phase == 2 .and. control == 'nonfinite') &
           & regions(1,1,first)=ieee_value(0.0_jprb,ieee_quiet_nan)
      if (.not. all(ieee_is_finite(regions(:,:,first:last))) .or. &
           & .not. all(ieee_is_finite(scales(:,:,first:last))) .or. &
           & .not. all(ieee_is_finite(expected_regions)) .or. &
           & .not. all(ieee_is_finite(expected_scales))) error stop 'A-B-A nonfinite values'
      if (maxval(abs(regions(:,:,first:last)-expected_regions)) > tol .or. &
           & maxval(abs(scales(:,:,first:last)-expected_scales)) > tol*maxval(abs(expected_scales))) &
           & error stop 'A-B-A region mismatch'
      if (any(clear(:,first:last) .neqv. expected_clear) .or. any(top(first:last) /= expected_top)) &
           & error stop 'A-B-A mask mismatch'
      if (any(regions(:,:,1:first-1) /= sentinel) .or. any(regions(:,:,last+1:ncol) /= sentinel) .or. &
           & any(scales(:,:,1:first-1) /= sentinel) .or. any(scales(:,:,last+1:ncol) /= sentinel)) &
           & error stop 'A-B-A region padding overwritten'
      if (any(clear(:,1:first-1)) .or. any(clear(:,last+1:ncol)) .or. &
           & any(top(1:first-1) /= -123456) .or. any(top(last+1:ncol) /= -123456)) &
           & error stop 'A-B-A mask padding overwritten'

      if (phase == 1) then
        saved_regions=regions(:,:,first:last)
        saved_scales=scales(:,:,first:last)
        saved_clear=clear(:,first:last)
        saved_top=top(first:last)
      else if (phase == 2) then
        if (all(regions(:,:,first:last) == saved_regions) .or. all(scales(:,:,first:last) == saved_scales)) &
             & error stop 'A-B-A region B did not change'
        if (all(clear(:,first:last) .eqv. saved_clear)) error stop 'A-B-A mask B did not change'
      else
        if (any(regions(:,:,first:last) /= saved_regions) .or. any(scales(:,:,first:last) /= saved_scales)) &
             & error stop 'A-B-A region A did not return'
        if (any(clear(:,first:last) .neqv. saved_clear) .or. any(top(first:last) /= saved_top)) &
             & error stop 'A-B-A mask A did not return'
      end if
    end do
    !$acc exit data delete(fraction,fsd,regions,scales,clear,top)
  end do
  write(*,'(a)') 'PASS region and mask A-B-A, gamma/lognormal, inactive padding'
contains
  subroutine run_regions()
    call calc_tripleclouds_regions_acc(nlev,first,last,gamma,fraction,fsd, &
         & regions(:,:,first:last),scales(:,:,first:last),threshold)
  end subroutine run_regions
  subroutine run_mask()
    call calc_tripleclouds_cloud_flags_acc(nlev,first,last,fraction,clear(:,first:last),top(first:last))
  end subroutine run_mask
end program private_tripleclouds_regions_aba
