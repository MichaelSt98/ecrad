! Device-resident copies between the original IFS block layout and tiles.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
module ifs_blocked_tiles_acc
  use parkind1, only : jprb
  implicit none
  private
  public :: ifs_gather_blocked_tile_acc, ifs_scatter_blocked_tile_acc, ifs_gather_blocked_seeds_acc
contains
  ! Both arrays must already be present. The caller owns transfers and
  ! synchronisation, and supplies valid inclusive column and field bounds.
  subroutine ifs_gather_blocked_tile_acc(blocked, tile, itile_first, i_first, i_last, i_field_first, i_field_last)
    real(jprb), intent(in) :: blocked(:,:,:)
    real(jprb), intent(inout) :: tile(:,:)
    integer, intent(in) :: itile_first, i_first, i_last, i_field_first, i_field_last
    integer :: jcol, jfield, iblock, ilane, itile_lane

    if (i_field_first > i_field_last .or. &
         & max(itile_first,i_first) > min(itile_first+size(tile,1)-1,i_last)) then
      return
    end if
    !$acc parallel loop collapse(2) present(blocked,tile) private(iblock,ilane,itile_lane)
    do jfield=i_field_first,i_field_last
      do jcol=max(itile_first,i_first),min(itile_first+size(tile,1)-1,i_last)
        iblock=(jcol-1)/size(blocked,1)+1
        ilane=mod(jcol-1,size(blocked,1))+1
        itile_lane=jcol-itile_first+1
        tile(itile_lane,jfield)=blocked(ilane,jfield,iblock)
      end do
    end do
    !$acc end parallel loop
  end subroutine ifs_gather_blocked_tile_acc

  subroutine ifs_scatter_blocked_tile_acc(tile, blocked, itile_first, i_first, i_last, i_field_first, i_field_last)
    real(jprb), intent(in) :: tile(:,:)
    real(jprb), intent(inout) :: blocked(:,:,:)
    integer, intent(in) :: itile_first, i_first, i_last, i_field_first, i_field_last
    integer :: jcol, jfield, iblock, ilane, itile_lane

    if (i_field_first > i_field_last .or. &
         & max(itile_first,i_first) > min(itile_first+size(tile,1)-1,i_last)) then
      return
    end if
    !$acc parallel loop collapse(2) present(blocked,tile) private(iblock,ilane,itile_lane)
    do jfield=i_field_first,i_field_last
      do jcol=max(itile_first,i_first),min(itile_first+size(tile,1)-1,i_last)
        iblock=(jcol-1)/size(blocked,1)+1
        ilane=mod(jcol-1,size(blocked,1))+1
        itile_lane=jcol-itile_first+1
        blocked(ilane,jfield,iblock)=tile(itile_lane,jfield)
      end do
    end do
    !$acc end parallel loop
  end subroutine ifs_scatter_blocked_tile_acc

  subroutine ifs_gather_blocked_seeds_acc(blocked, tile, itile_first, i_first, i_last)
    integer, intent(in) :: blocked(:,:)
    integer, intent(inout) :: tile(:)
    integer, intent(in) :: itile_first, i_first, i_last
    integer :: jcol, iblock, ilane

    if (max(itile_first,i_first) > min(itile_first+size(tile)-1,i_last)) then
      return
    end if
    !$acc parallel loop present(blocked,tile) private(iblock,ilane)
    do jcol=max(itile_first,i_first),min(itile_first+size(tile)-1,i_last)
      iblock=(jcol-1)/size(blocked,1)+1
      ilane=mod(jcol-1,size(blocked,1))+1
      tile(jcol-itile_first+1)=blocked(ilane,iblock)
    end do
    !$acc end parallel loop
  end subroutine ifs_gather_blocked_seeds_acc
end module ifs_blocked_tiles_acc
