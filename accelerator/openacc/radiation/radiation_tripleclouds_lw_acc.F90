! (C) Copyright 2016- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
! Private component intake from radiation/radiation_tripleclouds_lw.F90 in
! donor 1bd375f989d292ad35f36ef691281a63e2b605af; native solver by
! Robin Hogan and OpenACC donor modifications by Michael Staneker.
! Caller owns all device mappings and must wait for async queue 1.
module radiation_tripleclouds_lw_acc
  implicit none
  private
  public :: tripleclouds_adding_up_lw_acc, tripleclouds_sweep_down_lw_acc
contains
  ! Bottom-up part of the three-region adding method. Each g-point and
  ! column is independent; layer interfaces must be traversed sequentially.
  ! The input layer sources already include the region area fractions.
  subroutine tripleclouds_adding_up_lw_acc(ng,nlev,istartcol,iendcol,cloud_top,clear_layer, &
       &  region_fracs,u_matrix,v_matrix,reflectance,transmittance,source_up,source_dn, &
       &  emission,albedo,total_albedo,total_source)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nlev,istartcol,iendcol
    integer, intent(in) :: cloud_top(istartcol:iendcol)
    logical, intent(in) :: clear_layer(0:nlev+1,istartcol:iendcol)
    real(jprb), intent(in) :: region_fracs(3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: u_matrix(3,3,nlev+1,istartcol:iendcol)
    real(jprb), intent(in) :: v_matrix(3,3,nlev+1,istartcol:iendcol)
    real(jprb), intent(in) :: reflectance(ng,3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: transmittance(ng,3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: source_up(ng,3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: source_dn(ng,3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: emission(ng,istartcol:iendcol),albedo(ng,istartcol:iendcol)
    real(jprb), intent(out) :: total_albedo(ng,3,nlev+1,istartcol:iendcol)
    real(jprb), intent(out) :: total_source(ng,3,nlev+1,istartcol:iendcol)
    real(jprb) :: below_albedo(3),below_source(3),inv_denom
    integer :: jcol,jg,jlev,jreg,jreg2,nreg

    ! A lane owns one column/g-point recurrence. Otherwise the small array
    ! assignments make NVHPC reserve a whole gang for each independent pair.
    !$acc parallel loop gang vector collapse(2) default(present) &
    !$acc private(below_albedo,below_source,inv_denom,nreg,jlev,jreg,jreg2) async(1)
    do jcol=istartcol,iendcol
      do jg=1,ng
        !$acc loop seq
        do jlev=1,nlev
          !$acc loop seq
          do jreg=1,3
            total_albedo(jg,jreg,jlev,jcol)=0.0_jprb
            total_source(jg,jreg,jlev,jcol)=0.0_jprb
          end do
        end do
        !$acc loop seq
        do jreg=1,3
          total_albedo(jg,jreg,nlev+1,jcol)=albedo(jg,jcol)
          total_source(jg,jreg,nlev+1,jcol)=region_fracs(jreg,nlev,jcol)*emission(jg,jcol)
        end do
        !$acc loop seq
        do jlev=nlev,cloud_top(jcol),-1
          !$acc loop seq
          do jreg=1,3
            below_albedo(jreg)=0.0_jprb
            below_source(jreg)=0.0_jprb
          end do
          nreg=3
          if (clear_layer(jlev,jcol)) nreg=1
          !$acc loop seq
          do jreg=1,nreg
            inv_denom=1.0_jprb/(1.0_jprb-total_albedo(jg,jreg,jlev+1,jcol)*reflectance(jg,jreg,jlev,jcol))
            below_albedo(jreg)=reflectance(jg,jreg,jlev,jcol) &
                 & +transmittance(jg,jreg,jlev,jcol)*transmittance(jg,jreg,jlev,jcol) &
                 & *total_albedo(jg,jreg,jlev+1,jcol)*inv_denom
            below_source(jreg)=source_up(jg,jreg,jlev,jcol) &
                 & +transmittance(jg,jreg,jlev,jcol)*(total_source(jg,jreg,jlev+1,jcol) &
                 & +total_albedo(jg,jreg,jlev+1,jcol)*source_dn(jg,jreg,jlev,jcol))*inv_denom
          end do
          !$acc loop seq
          do jreg=1,3
            total_albedo(jg,jreg,jlev,jcol)=0.0_jprb
            total_source(jg,jreg,jlev,jcol)=0.0_jprb
            if (clear_layer(jlev,jcol) .and. clear_layer(jlev-1,jcol)) then
              total_albedo(jg,jreg,jlev,jcol)=below_albedo(jreg)
              total_source(jg,jreg,jlev,jcol)=below_source(jreg)
            else
              !$acc loop seq
              do jreg2=1,3
                total_source(jg,jreg,jlev,jcol)=total_source(jg,jreg,jlev,jcol) &
                     & +u_matrix(jreg,jreg2,jlev,jcol)*below_source(jreg2)
                total_albedo(jg,jreg,jlev,jcol)=total_albedo(jg,jreg,jlev,jcol) &
                     & +below_albedo(jreg2)*v_matrix(jreg2,jreg,jlev,jcol)
              end do
            end if
          end do
        end do
      end do
    end do
    !$acc end parallel loop
  end subroutine tripleclouds_adding_up_lw_acc

  ! Downward multi-region flux sweep after the bottom-up adding recurrence.
  ! flux_up is before the interface overlap, flux_dn after it, as in the
  ! host solver. Only interfaces cloud_top+1:nlev+1 are written; all other
  ! elements retain the caller's prior values, including for an empty sweep.
  subroutine tripleclouds_sweep_down_lw_acc(ng,nlev,cloud_top,clear_layer,v_matrix, &
       &  reflectance,transmittance,source_dn,total_albedo,total_source,flux_dn_top,flux_up,flux_dn)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nlev,cloud_top
    logical, intent(in) :: clear_layer(0:nlev+1)
    real(jprb), intent(in) :: v_matrix(3,3,nlev+1)
    real(jprb), intent(in) :: reflectance(ng,3,nlev),transmittance(ng,3,nlev),source_dn(ng,3,nlev)
    real(jprb), intent(in) :: total_albedo(ng,3,nlev+1),total_source(ng,3,nlev+1)
    real(jprb), intent(in) :: flux_dn_top(ng)
    real(jprb), intent(inout) :: flux_up(ng,3,nlev+1),flux_dn(ng,3,nlev+1)
    real(jprb) :: down(3),up(3),down_below(3)
    integer :: jg,jlev,jreg,jreg2,nreg

    !$acc parallel loop default(present) private(down,up,down_below,nreg) async(1)
    do jg=1,ng
      do jreg=1,3
        down(jreg)=v_matrix(jreg,1,cloud_top)*flux_dn_top(jg)
      end do
      !$acc loop seq
      do jlev=cloud_top,nlev
        nreg=3
        if (clear_layer(jlev)) nreg=1
        up=0.0_jprb
        do jreg=1,nreg
          down(jreg)=(transmittance(jg,jreg,jlev)*down(jreg) &
               & +reflectance(jg,jreg,jlev)*total_source(jg,jreg,jlev+1)+source_dn(jg,jreg,jlev)) &
               & /(1.0_jprb-reflectance(jg,jreg,jlev)*total_albedo(jg,jreg,jlev+1))
          up(jreg)=total_source(jg,jreg,jlev+1)+down(jreg)*total_albedo(jg,jreg,jlev+1)
        end do
        if (nreg == 1) down(2:3)=0.0_jprb
        if (.not. (clear_layer(jlev).and.clear_layer(jlev+1))) then
          down_below=0.0_jprb
          do jreg=1,3
            do jreg2=1,3
              down_below(jreg)=down_below(jreg)+v_matrix(jreg,jreg2,jlev+1)*down(jreg2)
            end do
          end do
          down=down_below
        end if
        do jreg=1,3
          flux_up(jg,jreg,jlev+1)=up(jreg)
          flux_dn(jg,jreg,jlev+1)=down(jreg)
        end do
      end do
    end do
    !$acc end parallel loop
  end subroutine tripleclouds_sweep_down_lw_acc
end module radiation_tripleclouds_lw_acc
