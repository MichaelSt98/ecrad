! Check the blocked GPU sampling algorithm on host arrays, without a device
! mapping. Its per-g-point counterpart is the reference, not native McICA.
program cloud_generator_host
  use parkind1, only : jprb
  use radiation_cloud_generator_acc, only : device_block => cloud_generator_block_omp, cloud_generator_omp
  use radiation_cloud_generator_acc_gpu_host, only : host_block => cloud_generator_block_omp
#if defined(OMPGPU)
  use omp_lib, only : omp_is_initial_device
#elif defined(_OPENACC)
  use openacc, only : acc_on_device, acc_device_nvidia
#endif
  implicit none

  integer, parameter :: ncol=9, first=3, last=7, ng=9, nlev=5, ncdf=3, nfsd=3
  integer :: seed(ncol), ibegin(first:last), iend(first:last), jcol, jg, jlev
  real(jprb) :: frac(nlev,first:last), overlap(nlev-1,first:last)
  real(jprb) :: fsd(nlev,first:last), cumulative(nlev,first:last)
  real(jprb) :: pair(nlev-1,first:last), cover(ncol), samples(ncdf,nfsd)
  real(jprb) :: actual(ng,nlev,first:last), expected(ng,nlev,first:last)
  real(jprb), parameter :: threshold=0.01_jprb, sentinel=-42.0_jprb
  real(jprb), parameter :: tolerance=32.0_jprb*epsilon(1.0_jprb)
  character(len=16) :: argument
  logical :: on_device

  seed = [(1000+17*jcol, jcol=1,ncol)]
  ibegin = 1
  iend = nlev
  frac = 0.45_jprb
  overlap = 0.6_jprb
  fsd = 0.35_jprb
  pair = 0.3_jprb
  cover = 0.85_jprb
  cover(5) = 0.0_jprb
  do jlev=1,nlev
    cumulative(jlev,:) = 0.15_jprb + 0.14_jprb*jlev
  end do
  do jg=1,nfsd
    do jlev=1,ncdf
      samples(jlev,jg) = 0.2_jprb*jlev + 0.1_jprb*jg
    end do
  end do

  actual = sentinel
  expected = sentinel
  do jcol=first,last
    if (cover(jcol) < threshold) cycle
    do jg=1,ng
      call cloud_generator_omp(jg, ng, nlev, seed(jcol)+23, threshold, &
           & frac(:,jcol), overlap(:,jcol), 1.5_jprb, fsd(:,jcol), &
           & ncdf, nfsd, 0.0_jprb, 1.0_jprb, samples, expected(:,:,jcol), &
           & cover(jcol), ibegin(jcol), iend(jcol), cumulative(:,jcol), pair(:,jcol))
    end do
  end do
  call host_block(ncol, first, last, ng, nlev, seed, 23, threshold, &
       & frac, overlap, 1.5_jprb, fsd, ncdf, nfsd, 0.0_jprb, 1.0_jprb, samples, &
       & actual, cover, ibegin, iend, cumulative, pair, 128)

  if (any(actual(:,:,5) /= sentinel)) error stop 'clear column was modified'
  if (maxval(abs(actual-expected)) > tolerance) error stop 'host sampling differs from GPU algorithm'
  if (.not. any(actual(:,:,first) > 0.0_jprb)) error stop 'no cloud samples generated'

  ! Optional GPU-node check: the same inputs and samples must be processed by
  ! a real accelerator. The normal CTest invocation needs no accelerator.
  call get_command_argument(1, argument)
  if (trim(argument) == 'device') then
    on_device = .false.
#if defined(OMPGPU)
    !$omp target map(from:on_device)
    on_device = .not. omp_is_initial_device()
    !$omp end target
#elif defined(_OPENACC)
    !$acc parallel copyout(on_device)
    on_device = acc_on_device(acc_device_nvidia)
    !$acc end parallel
#endif
    if (.not. on_device) error stop 'device check did not offload'
    actual = sentinel
    !$acc data copyin(seed, frac, overlap, fsd, samples, cover, ibegin, iend, cumulative, pair) copy(actual)
    !$omp target data map(to:seed, frac, overlap, fsd, samples, cover, ibegin, iend, cumulative, pair) map(tofrom:actual)
    call device_block(ncol, first, last, ng, nlev, seed, 23, threshold, &
         & frac, overlap, 1.5_jprb, fsd, ncdf, nfsd, 0.0_jprb, 1.0_jprb, samples, &
         & actual, cover, ibegin, iend, cumulative, pair, 128)
    !$acc wait(1)
    !$omp end target data
    !$acc end data
    print *, 'max host/device sampling difference:', maxval(abs(actual-expected))
    if (maxval(abs(actual-expected)) > tolerance) error stop 'device sampling differs from host'
  end if
end program cloud_generator_host
