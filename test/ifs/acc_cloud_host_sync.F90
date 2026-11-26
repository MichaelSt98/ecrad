! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
program acc_cloud_host_sync
  use parkind1, only : jprb
  use radiation_cloud, only : cloud_type
  implicit none
  type(cloud_type) :: cloud

  allocate(cloud%inv_cloud_effective_size(2,2), cloud%inv_inhom_effective_size(2,2))
  cloud%inv_cloud_effective_size = 2.0_jprb
  cloud%inv_inhom_effective_size = 3.0_jprb

  ! Host-created fields must not be overwritten or require a mapping.
  call cloud%update_host()
  !$acc wait(1)
  if (any(cloud%inv_cloud_effective_size /= 2.0_jprb)) error stop 'host cloud scale changed'
  if (any(cloud%inv_inhom_effective_size /= 3.0_jprb)) error stop 'host inhomogeneity scale changed'

  !$acc enter data copyin(cloud)
  !$acc enter data copyin(cloud%inv_cloud_effective_size, cloud%inv_inhom_effective_size)
  !$acc parallel present(cloud%inv_cloud_effective_size, cloud%inv_inhom_effective_size)
  cloud%inv_cloud_effective_size(:,:) = 4.0_jprb
  cloud%inv_inhom_effective_size(:,:) = 5.0_jprb
  !$acc end parallel
  call cloud%update_host()
  !$acc wait(1)
  if (any(cloud%inv_cloud_effective_size /= 4.0_jprb)) error stop 'device cloud scale not synchronized'
  if (any(cloud%inv_inhom_effective_size /= 5.0_jprb)) error stop 'device inhomogeneity scale not synchronized'
  !$acc exit data delete(cloud%inv_cloud_effective_size, cloud%inv_inhom_effective_size)
  !$acc exit data delete(cloud)
  deallocate(cloud%inv_cloud_effective_size, cloud%inv_inhom_effective_size)
end program acc_cloud_host_sync
