! Check the GPU cloud-crop algorithm on unmapped host arrays.
program cloud_crop_host
  use parkind1, only : jprb
  use radiation_cloud, only : cloud_type, crop_cloud_fraction_host
  use radiation_cloud_gpu_host, only : crop_cloud_fraction_gpu_host
  implicit none
  integer, parameter :: ncol=8, nlev=4, first=3, last=6
  type(cloud_type) :: cloud
  real(jprb) :: original(ncol,nlev), expected(ncol,nlev)

  allocate(cloud%fraction(ncol,nlev), cloud%mixing_ratio(ncol,nlev,2))
  cloud%ntype = 2
  cloud%fraction = 0.5_jprb
  cloud%fraction(3,2) = 0.01_jprb
  cloud%mixing_ratio = 0.1_jprb
  cloud%mixing_ratio(4,:,:) = 0.0_jprb
  original = cloud%fraction
  call crop_cloud_fraction_host(cloud,first,last,0.1_jprb,0.05_jprb)
  expected = cloud%fraction
  cloud%fraction = original
  call crop_cloud_fraction_gpu_host(cloud,first,last,0.1_jprb,0.05_jprb)
  if (any(cloud%fraction /= expected)) error stop 'GPU algorithm host crop differs'
  if (cloud%fraction(3,2) /= 0.0_jprb .or. any(cloud%fraction(4,:) /= 0.0_jprb) .or. &
       & any(cloud%fraction(1:first-1,:) /= 0.5_jprb) .or. &
       & any(cloud%fraction(last+1:ncol,:) /= 0.5_jprb)) error stop 'incorrect crop'
  deallocate(cloud%mixing_ratio)
  cloud%ntype = 0
  cloud%fraction = 0.5_jprb
  call crop_cloud_fraction_gpu_host(cloud,first,last,0.1_jprb,0.05_jprb)
  if (any(cloud%fraction(first:last,:) /= 0.0_jprb)) error stop 'empty cloud crop differs'
end program cloud_crop_host
