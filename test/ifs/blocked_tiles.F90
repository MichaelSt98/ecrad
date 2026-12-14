! Validate independent tile and original blocked strides, including padding.
program blocked_tiles
  use parkind1, only : jprb
  use ifs_blocked_tiles, only : ifs_gather_blocked_tile, ifs_scatter_blocked_tile, ifs_gather_blocked_seeds
  implicit none
  integer, parameter :: ncol=65, nfield=5
  real(jprb), parameter :: sentinel=-9999._jprb
  real(jprb), allocatable :: source(:,:,:), output(:,:,:)
  real(jprb) :: tile(128,nfield), expected
  integer, allocatable :: seeds(:,:)
  integer :: tile_seeds(128), expected_seed
  integer :: jblock, jlane, jfield, jcol, jtile, ifirst, ilast, jsize, jproma, nproma, nblock, itile_first, jorigin
  integer :: jpass, jbatch, ibatch_end
  integer, parameter :: tile_sizes(5) = [1, 17, 32, 64, 128], block_sizes(2) = [32, 64]

  do jproma=1,size(block_sizes)
    nproma=block_sizes(jproma)
    nblock=(ncol+nproma-1)/nproma
    allocate(source(nproma,nfield,nblock), output(nproma,nfield,nblock), seeds(nproma,nblock))
    do jblock=1,nblock
      do jlane=1,nproma
        jcol=(jblock-1)*nproma+jlane
        seeds(jlane,jblock)=10*jcol+7
        do jfield=1,nfield
          source(jlane,jfield,jblock)=real(1000*jfield+jcol,jprb)
        end do
      end do
    end do
    do jsize=1,size(tile_sizes)
      do ifirst=1,5,4
        if (ifirst == 1) then
          ilast=ncol
        else
          ilast=60
        end if
        do jorigin=1,2
          output=sentinel
          ! Exercise both a block-aligned origin and a non-one-based origin.
          itile_first=1
          if (jorigin == 2) itile_first=ifirst
          do jtile=itile_first,ilast,tile_sizes(jsize)
            itile_first=jtile
            tile=sentinel
            tile_seeds=-1
            call ifs_gather_blocked_tile(source, tile(1:tile_sizes(jsize),:), itile_first, ifirst, ilast, 2, 4)
            call ifs_gather_blocked_seeds(seeds, tile_seeds(1:tile_sizes(jsize)), itile_first, ifirst, ilast)
            do jlane=1,tile_sizes(jsize)
              jcol=itile_first+jlane-1
              expected_seed=-1
              if (jcol >= ifirst .and. jcol <= ilast) expected_seed=10*jcol+7
              if (tile_seeds(jlane) /= expected_seed) error stop 'seed gather or inactive lane'
              do jfield=1,nfield
                expected=sentinel
                if (jcol >= ifirst .and. jcol <= ilast .and. jfield >= 2 .and. jfield <= 4) then
                  expected=real(1000*jfield+jcol,jprb)
                end if
                if (tile(jlane,jfield) /= expected) error stop 'gather or inactive tile lane'
              end do
            end do
            call ifs_scatter_blocked_tile(tile(1:tile_sizes(jsize),:), output, itile_first, ifirst, ilast, 2, 4)
          end do
          do jblock=1,nblock
            do jfield=1,nfield
              do jlane=1,nproma
                jcol=(jblock-1)*nproma+jlane
                expected=sentinel
                if (jcol >= ifirst .and. jcol <= ilast .and. jfield >= 2 .and. jfield <= 4) then
                  expected=real(1000*jfield+jcol,jprb)
                end if
                if (output(jlane,jfield,jblock) /= expected) error stop 'scatter or blocked padding'
              end do
            end do
          end do
        end do
      end do
    end do
    ! Exercise independent seven-column batches inside a 64-column tile.
    ! Change a source field on the middle pass and restore it for A-B-A.
    do jpass=1,3
      if (jpass == 2) source(:,2,:)=source(:,2,:)+100._jprb
      if (jpass == 3) source(:,2,:)=source(:,2,:)-100._jprb
      output=sentinel
      do jtile=1,ncol,64
        tile=sentinel
        do jbatch=1,64,7
          ibatch_end=min(jbatch+6,64)
          call ifs_gather_blocked_tile(source, tile(jbatch:ibatch_end,:), jtile+jbatch-1, 5, 60, 2, 4)
        end do
        do jbatch=1,64,7
          ibatch_end=min(jbatch+6,64)
          call ifs_scatter_blocked_tile(tile(jbatch:ibatch_end,:), output, jtile+jbatch-1, 5, 60, 2, 4)
        end do
      end do
      do jblock=1,nblock
        do jfield=1,nfield
          do jlane=1,nproma
            jcol=(jblock-1)*nproma+jlane
            expected=sentinel
            if (jcol >= 5 .and. jcol <= 60 .and. jfield >= 2 .and. jfield <= 4) then
              expected=real(1000*jfield+jcol,jprb)
              if (jpass == 2 .and. jfield == 2) expected=expected+100._jprb
            end if
            if (output(jlane,jfield,jblock) /= expected) error stop 'batched A-B-A copy'
          end do
        end do
      end do
    end do
    deallocate(source, output, seeds)
  end do
end program blocked_tiles
