! Helpers for copying active columns between IFS blocked fields and a tile.
!
! (C) Copyright 2026 ECMWF.
! Licensed under the Apache Licence Version 2.0.
module ifs_blocked_tiles
  use parkind1, only : jprb
  implicit none
  private
  public :: ifs_gather_blocked_tile, ifs_scatter_blocked_tile, ifs_gather_blocked_seeds

contains

  ! blocked is (original NPROMA, field, block), including tail padding.
  ! tile is (tile capacity, field); its first lane represents itile_first.
  ! Only the intersection of the tile and the inclusive active range is
  ! touched. The field range selects inputs or outputs without copying the
  ! intervening or unrelated fields. Callers must provide valid bounds.
  subroutine ifs_gather_blocked_tile(blocked, tile, itile_first, i_first, i_last, i_field_first, i_field_last)
    real(jprb), intent(in) :: blocked(:,:,:)
    real(jprb), intent(inout) :: tile(:,:)
    integer, intent(in) :: itile_first, i_first, i_last, i_field_first, i_field_last
    integer :: jcol, jfield, iblock, ilane, itile_lane

    do jfield = i_field_first, i_field_last
      do jcol = max(itile_first, i_first), min(itile_first + size(tile, 1) - 1, i_last)
        iblock = (jcol - 1) / size(blocked, 1) + 1
        ilane = mod(jcol - 1, size(blocked, 1)) + 1
        itile_lane = jcol - itile_first + 1
        tile(itile_lane, jfield) = blocked(ilane, jfield, iblock)
      end do
    end do
  end subroutine ifs_gather_blocked_tile

  ! Scatter only the active output lanes, preserving inactive and padded
  ! blocked storage and retaining the original NPROMA stride.
  subroutine ifs_scatter_blocked_tile(tile, blocked, itile_first, i_first, i_last, i_field_first, i_field_last)
    real(jprb), intent(in) :: tile(:,:)
    real(jprb), intent(inout) :: blocked(:,:,:)
    integer, intent(in) :: itile_first, i_first, i_last, i_field_first, i_field_last
    integer :: jcol, jfield, iblock, ilane, itile_lane

    do jfield = i_field_first, i_field_last
      do jcol = max(itile_first, i_first), min(itile_first + size(tile, 1) - 1, i_last)
        iblock = (jcol - 1) / size(blocked, 1) + 1
        ilane = mod(jcol - 1, size(blocked, 1)) + 1
        itile_lane = jcol - itile_first + 1
        blocked(ilane, jfield, iblock) = tile(itile_lane, jfield)
      end do
    end do
  end subroutine ifs_scatter_blocked_tile

  ! Integer seeds follow the original blocked column layout, independently
  ! of tile width. Leave inactive tile lanes untouched.
  subroutine ifs_gather_blocked_seeds(blocked, tile, itile_first, i_first, i_last)
    integer, intent(in) :: blocked(:,:)
    integer, intent(inout) :: tile(:)
    integer, intent(in) :: itile_first, i_first, i_last
    integer :: jcol, iblock, ilane

    do jcol = max(itile_first, i_first), min(itile_first + size(tile) - 1, i_last)
      iblock = (jcol - 1) / size(blocked, 1) + 1
      ilane = mod(jcol - 1, size(blocked, 1)) + 1
      tile(jcol - itile_first + 1) = blocked(ilane, iblock)
    end do
  end subroutine ifs_gather_blocked_seeds

end module ifs_blocked_tiles
