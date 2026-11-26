! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_general_cloud_tables
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_general_cloud_optics_data, only : general_cloud_optics_type
  implicit none
  type(general_cloud_optics_type), allocatable :: optics(:)
  integer :: j, errors, ipass

  allocate(optics(2))
  do j=1,2
    allocate(optics(j)%mass_ext(2,2), optics(j)%ssa(2,2), optics(j)%asymmetry(2,2))
    optics(j)%mass_ext = real(j,jprb)
    optics(j)%ssa = real(j+2,jprb)
    optics(j)%asymmetry = real(j+4,jprb)
  end do
  do ipass=1,2
    !$acc enter data copyin(optics)
    do j=1,2
      call optics(j)%create_device()
    end do
    !$acc wait(1)
    !$acc serial default(present) copyout(errors)
    errors = 0
    if (acc_on_device(acc_device_host)) errors = errors + 1
    if (optics(1)%mass_ext(2,2) /= 1.0_jprb) errors = errors + 1
    if (optics(2)%mass_ext(2,2) /= 2.0_jprb) errors = errors + 1
    if (optics(1)%ssa(2,2) /= 3.0_jprb) errors = errors + 1
    if (optics(2)%asymmetry(2,2) /= 6.0_jprb) errors = errors + 1
    !$acc end serial
    if (errors /= 0) error stop 'general cloud device table mismatch'
    do j=1,2
      call optics(j)%delete_device()
    end do
    !$acc wait(1)
    !$acc exit data delete(optics)
  end do
end program acc_general_cloud_tables
