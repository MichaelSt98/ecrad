! Device gather/scatter test against the independent host copies.
program blocked_tiles_acc
  use parkind1, only : jprb
  use openacc, only : acc_on_device, acc_device_not_host
  use ifs_blocked_tiles, only : ifs_gather_blocked_tile, ifs_scatter_blocked_tile, ifs_gather_blocked_seeds
  use ifs_blocked_tiles_acc, only : ifs_gather_blocked_tile_acc, ifs_scatter_blocked_tile_acc, &
       & ifs_gather_blocked_seeds_acc
  implicit none
  integer, parameter :: nproma=32, nfield=5, nblock=3, ntile=64
  real(jprb), parameter :: sentinel=-9999._jprb
  real(jprb) :: source(nproma,nfield,nblock), output(nproma,nfield,nblock)
  real(jprb) :: tile(ntile,nfield), ref_tile(ntile,nfield), ref_output(nproma,nfield,nblock)
  integer :: seed(nproma,nblock), tile_seed(ntile), ref_seed(ntile)
  integer :: jblock, jfield, jlane, jcol, jpass, jtile
  logical :: on_device

  on_device=.false.
  !$acc parallel copyout(on_device)
  on_device=acc_on_device(acc_device_not_host)
  !$acc end parallel
  if (.not. on_device) error stop 'No accelerator execution'
  do jblock=1,nblock
    do jlane=1,nproma
      jcol=(jblock-1)*nproma+jlane
      seed(jlane,jblock)=10*jcol+7
      do jfield=1,nfield
        source(jlane,jfield,jblock)=real(1000*jfield+jcol,jprb)
      end do
    end do
  end do
  output=sentinel
  !$acc data copyin(source,seed) copy(output) create(tile,tile_seed)
  do jpass=1,3
    if (jpass == 2) source(:,2,:)=source(:,2,:)+100._jprb
    if (jpass == 3) source(:,2,:)=source(:,2,:)-100._jprb
    !$acc update device(source)
    output=sentinel
    ref_output=sentinel
    !$acc update device(output)
    do jtile=1,65,ntile
      tile=sentinel
      tile_seed=-1
      ref_tile=sentinel
      ref_seed=-1
      !$acc update device(tile,tile_seed)
      call ifs_gather_blocked_tile(source,ref_tile,jtile,5,60,2,4)
      call ifs_gather_blocked_seeds(seed,ref_seed,jtile,5,60)
      call ifs_gather_blocked_tile_acc(source,tile,jtile,5,60,2,4)
      call ifs_gather_blocked_seeds_acc(seed,tile_seed,jtile,5,60)
      !$acc update self(tile,tile_seed)
      if (any(tile /= ref_tile)) error stop 'Device gather differs from host'
      if (any(tile_seed /= ref_seed)) error stop 'Device seed gather differs from host'
      call ifs_scatter_blocked_tile(ref_tile,ref_output,jtile,5,60,2,4)
      call ifs_scatter_blocked_tile_acc(tile,output,jtile,5,60,2,4)
    end do
    !$acc update self(output)
    if (any(output /= ref_output)) error stop 'Device scatter or blocked padding differs from host'
  end do
  !$acc end data
end program blocked_tiles_acc
