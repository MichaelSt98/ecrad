! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
program reverse_gas_test
  use parkind1, only : jprb
  use radiation_gas, only : gas_type, IMassMixingRatio, IVolumeMixingRatio
  use radiation_gas_constants, only : NMaxGases, IH2O, IO3, ICO2, ICH4
  implicit none
  integer, parameter :: ncol=15, nlev=4
  type(gas_type) :: source, reversed, empty, original_metadata
  real(jprb) :: water(ncol,nlev), ozone(ncol,nlev), snapshot(ncol,nlev,NMaxGases)
  real(jprb), pointer :: old_target(:,:,:)
  integer :: jcol,jlev

  call source%allocate(ncol,nlev)
  do jlev=1,nlev
    do jcol=1,ncol
      water(jcol,jlev) = real(100*jlev+jcol,jprb)*1.0e-6_jprb
      ozone(jcol,jlev) = real(10*jlev+jcol,jprb)*0.1_jprb
    end do
  end do
  call source%put(IH2O,IMassMixingRatio,water)
  call source%put(IO3,IVolumeMixingRatio,ozone,scale_factor=1.0e-6_jprb)
  call source%put_well_mixed(ICO2,IVolumeMixingRatio,420.0_jprb,scale_factor=1.0e-6_jprb)
  snapshot = source%mixing_ratio
  original_metadata = source

  call check_range(1,ncol)
  call check_range(1,4)
  call check_range(5,11)
  call check_range(12,ncol)
  call check_range(8,8)

  ! INTENT(OUT) loses an existing pointer association on entry. Retain
  ! an alias so that this test can reclaim the otherwise leaked target.
  call source%reverse(5,11,reversed)
  old_target => reversed%mixing_ratio
  call source%reverse(1,4,reversed)
  if (.not. associated(old_target)) error stop 'old target unexpectedly disassociated'
  if (any(old_target(5:11,:,:) /= snapshot(5:11,nlev:1:-1,:))) error stop 'old target changed'
  deallocate(old_target)
  call reversed%deallocate()

  ! An unassociated input remains unassociated, including when a prior
  ! output allocation exists. Retain and reclaim that prior allocation.
  call source%reverse(5,11,reversed)
  old_target => reversed%mixing_ratio
  empty%ncol = ncol
  empty%nlev = nlev
  call empty%reverse(5,11,reversed)
  if (associated(reversed%mixing_ratio)) error stop 'unassociated source'
  if (reversed%ncol /= ncol .or. reversed%nlev /= nlev) error stop 'empty metadata'
  deallocate(old_target)
  call source%deallocate()

contains
  subroutine check_range(first,last)
    integer, intent(in) :: first,last
    type(gas_type) :: result
    real(jprb) :: native(last-first+1,nlev), actual(last-first+1,nlev)
    real(jprb) :: before(last-first+1,nlev,3)
    logical :: matches
    integer :: igas, j

    call source%reverse(first,last,result)
    if (.not. associated(result%mixing_ratio)) error stop 'missing array'
    if (any(shape(result%mixing_ratio) /= [ncol,nlev,NMaxGases])) error stop 'extent'
    if (any(lbound(result%mixing_ratio) /= [1,1,1])) error stop 'lower bounds'
    if (any(result%mixing_ratio(first:last,:,:) /= snapshot(first:last,nlev:1:-1,:))) error stop 'active values'
    if (any(result%mixing_ratio(1:first-1,:,:) /= 0.0_jprb)) error stop 'leading padding'
    if (any(result%mixing_ratio(last+1:ncol,:,:) /= 0.0_jprb)) error stop 'trailing padding'
    if (result%ncol /= source%ncol .or. result%nlev /= source%nlev .or. &
         & result%ntype /= source%ntype) error stop 'scalar metadata'
    if (any(result%iunits /= source%iunits) .or. any(result%scale_factor /= source%scale_factor) .or. &
         & any(result%is_present .neqv. source%is_present) .or. &
         & any(result%is_well_mixed .neqv. source%is_well_mixed) .or. &
         & any(result%icode /= source%icode)) error stop 'array metadata'
    if (.not. result%is_well_mixed(ICO2) .or. result%is_present(ICH4)) error stop 'gas flags'
    do j=1,3
      select case(j)
      case(1)
        igas=IH2O
      case(2)
        igas=IO3
      case(3)
        igas=ICO2
      end select
      call source%get(igas,IVolumeMixingRatio,native,istartcol=first)
      call result%get(igas,IVolumeMixingRatio,actual,istartcol=first)
      if (any(actual /= native(:,nlev:1:-1))) error stop 'get reversed'
      before(:,:,j) = actual
    end do
    call result%get(ICH4,IVolumeMixingRatio,actual,istartcol=first)
    if (any(actual /= 0.0_jprb)) error stop 'absent gas get'
    call result%assert_units(IVolumeMixingRatio,igas=IH2O,istatus=matches)
    if (matches) error stop 'individual mixed unit status'
    call result%set_units(IVolumeMixingRatio)
    do j=1,3
      igas = source%icode(j)
      call result%assert_units(IVolumeMixingRatio,igas=igas,istatus=matches)
      if (.not. matches) error stop 'individual unit status'
      call result%get(igas,IVolumeMixingRatio,actual,istartcol=first)
      if (any(actual /= before(:,:,j))) error stop 'unit conversion'
    end do
    if (any(result%mixing_ratio(1:first-1,:,:) /= 0.0_jprb) .or. &
         & any(result%mixing_ratio(last+1:ncol,:,:) /= 0.0_jprb)) error stop 'padding after conversion'
    if (any(source%mixing_ratio /= snapshot)) error stop 'source modified'
    if (source%ncol /= original_metadata%ncol .or. source%nlev /= original_metadata%nlev .or. &
         & source%ntype /= original_metadata%ntype .or. &
         & any(source%iunits /= original_metadata%iunits) .or. &
         & any(source%scale_factor /= original_metadata%scale_factor) .or. &
         & any(source%is_present .neqv. original_metadata%is_present) .or. &
         & any(source%is_well_mixed .neqv. original_metadata%is_well_mixed) .or. &
         & any(source%icode /= original_metadata%icode)) error stop 'source metadata modified'
    call result%deallocate()
  end subroutine check_range
end program reverse_gas_test
