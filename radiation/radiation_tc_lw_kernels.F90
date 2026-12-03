! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.

! Tripleclouds longwave device kernels.
!
! Leaf kernels of the Tripleclouds LW pipeline, extracted verbatim from
! radiation_tripleclouds_lw.F90 and the former
! radiation_tripleclouds_lw_block.h include so that they form a proper
! module with explicit dependencies, per the GPU porting kernel contract
! (ECRAD_GPU_PORTING.md section 2): explicit-shape dummy arrays only,
! every loop's parallel placement explicit, bounded private state, ACC
! async queue 1.  The block-level orchestrator
! (solver_tripleclouds_lw_block_acc) stays in the solver module; the
! OMP-GPU backend does not dispatch to the TC block solvers yet (the OMP
! build takes the CPU path in the caller).  tripleclouds_scattering_lw_acc
! is currently unreferenced and is retained with its original formulation.

module radiation_tc_lw_kernels
  implicit none
  private
  public :: tripleclouds_block_sweep_lw_acc, &
       &    tripleclouds_scattering_lw_acc, tripleclouds_scattering_column_lw_acc, &
       &    tripleclouds_clear_lw_acc, tripleclouds_cloud_absorption_lw_acc, &
       &    tripleclouds_adding_up_lw_acc, tripleclouds_sweep_down_lw_acc

contains

  ! the complete adding result and independent absorption-only clear solution.
  subroutine tripleclouds_block_sweep_lw_acc(ng,nlev,first,last,top,clear,v,r,t,sd,a,s,tc,suc,dc,up,dn)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nlev,first,last,top(first:last)
    logical, intent(in) :: clear(0:nlev+1,first:last)
    real(jprb), intent(in) :: v(3,3,nlev+1,first:last),r(ng,3,nlev,first:last),t(ng,3,nlev,first:last)
    real(jprb), intent(in) :: sd(ng,3,nlev,first:last),a(ng,3,nlev+1,first:last),s(ng,3,nlev+1,first:last)
    real(jprb), intent(in) :: tc(ng,nlev,first:last),suc(ng,nlev,first:last),dc(ng,nlev+1,first:last)
    real(jprb), intent(out) :: up(ng,3,nlev+1,first:last),dn(ng,3,nlev+1,first:last)
    real(jprb) :: down(3),above(3),below(3)
    integer :: jcol,jg,jlev,jreg,jreg2,nreg,itop
    !$acc parallel loop collapse(2) default(present) private(down,above,below,jlev,jreg,jreg2,nreg,itop) async(1)
    do jcol=first,last
      do jg=1,ng
        itop=top(jcol)
        !$acc loop seq
        do jlev=1,nlev+1
          up(jg,:,jlev,jcol)=0.0_jprb
          dn(jg,:,jlev,jcol)=0.0_jprb
        end do
        !$acc loop seq
        do jlev=1,itop
          dn(jg,1,jlev,jcol)=dc(jg,jlev,jcol)
        end do
        up(jg,1,itop,jcol)=s(jg,1,itop,jcol)+a(jg,1,itop,jcol)*dc(jg,itop,jcol)
        !$acc loop seq
        do jlev=itop-1,1,-1
          up(jg,1,jlev,jcol)=tc(jg,jlev,jcol)*up(jg,1,jlev+1,jcol)+suc(jg,jlev,jcol)
        end do
        !$acc loop seq
        do jreg=1,3
          down(jreg)=v(jreg,1,itop,jcol)*dc(jg,itop,jcol)
        end do
        !$acc loop seq
        do jlev=itop,nlev
          nreg=3
          if (clear(jlev,jcol)) nreg=1
          above=0.0_jprb
          !$acc loop seq
          do jreg=1,nreg
            down(jreg)=(t(jg,jreg,jlev,jcol)*down(jreg)+r(jg,jreg,jlev,jcol)*s(jg,jreg,jlev+1,jcol) &
                 & +sd(jg,jreg,jlev,jcol))/(1.0_jprb-r(jg,jreg,jlev,jcol)*a(jg,jreg,jlev+1,jcol))
            above(jreg)=s(jg,jreg,jlev+1,jcol)+down(jreg)*a(jg,jreg,jlev+1,jcol)
          end do
          if (nreg == 1) down(2:3)=0.0_jprb
          if (.not. (clear(jlev,jcol) .and. clear(jlev+1,jcol))) then
            below=0.0_jprb
            !$acc loop seq
            do jreg=1,3
              !$acc loop seq
              do jreg2=1,3
                below(jreg)=below(jreg)+v(jreg,jreg2,jlev+1,jcol)*down(jreg2)
              end do
            end do
            down=below
          end if
          up(jg,:,jlev+1,jcol)=above
          dn(jg,:,jlev+1,jcol)=down
        end do
      end do
    end do
    !$acc end parallel loop
  end subroutine tripleclouds_block_sweep_lw_acc

  ! Per-region staging of the existing array scattering formulation.
  ! Calling the array routine preserves its optically thin limit.
  subroutine tripleclouds_scattering_lw_acc(ng,od,ssa,g,planck_top,planck_bot,r,t,su,sd)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_ref_trans_lw
    implicit none
    integer, intent(in) :: ng
    real(jprb), intent(in) :: od(ng),ssa(ng),g(ng),planck_top(ng),planck_bot(ng)
    real(jprb), intent(out) :: r(ng),t(ng),su(ng),sd(ng)
    !$acc data copyin(od,ssa,g,planck_top,planck_bot) copyout(r,t,su,sd)
    !$acc parallel num_gangs(1) default(present)
    call calc_ref_trans_lw(ng,od,ssa,g,planck_top,planck_bot,r,t,su,sd)
    !$acc end parallel
    !$acc end data
  end subroutine tripleclouds_scattering_lw_acc

  ! Stage all cloudy regions of one column together. Keep the array two-stream
  ! routine (including its optically thin branch), with one gang per layer/region.
  subroutine tripleclouds_scattering_column_lw_acc(ng,nlev,clear,od,ssa,g,planck,r,t,su,sd)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_ref_trans_lw
    implicit none
    integer, intent(in) :: ng,nlev
    logical, intent(in) :: clear(nlev)
    real(jprb), intent(in) :: od(ng,2,nlev),ssa(ng,2,nlev),g(ng,2,nlev),planck(ng,nlev+1)
    real(jprb), intent(out) :: r(ng,2,nlev),t(ng,2,nlev),su(ng,2,nlev),sd(ng,2,nlev)
    integer :: jlev,jreg,jg
    !$acc data copyin(clear,od,ssa,g,planck) copyout(r,t,su,sd)
    !$acc parallel loop gang collapse(2) default(present)
    do jlev=1,nlev
      do jreg=1,2
        if (.not. clear(jlev)) then
          call calc_ref_trans_lw(ng,od(:,jreg,jlev),ssa(:,jreg,jlev),g(:,jreg,jlev), &
               & planck(:,jlev),planck(:,jlev+1),r(:,jreg,jlev),t(:,jreg,jlev), &
               & su(:,jreg,jlev),sd(:,jreg,jlev))
        else
          !$acc loop worker vector
          do jg=1,ng
            r(jg,jreg,jlev)=0.0_jprb
            t(jg,jreg,jlev)=1.0_jprb
            su(jg,jreg,jlev)=0.0_jprb
            sd(jg,jreg,jlev)=0.0_jprb
          end do
        end if
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_scattering_column_lw_acc

  ! Clear-sky, absorption-only longwave calculation. All arrays are present
  ! on the accelerator; vertical recurrences remain sequential per g-point.
  subroutine tripleclouds_clear_lw_acc(ng,nlev,istartcol,iendcol,od,planck_hl,emission,albedo, &
       &  trans,source_up,source_dn,flux_up,flux_dn)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_no_scattering_transmittance_lw_single_cell_omp
    implicit none
    integer, intent(in) :: ng,nlev,istartcol,iendcol
    real(jprb), intent(in) :: od(ng,nlev,istartcol:iendcol),planck_hl(ng,nlev+1,istartcol:iendcol)
    real(jprb), intent(in) :: emission(ng,istartcol:iendcol),albedo(ng,istartcol:iendcol)
    real(jprb), intent(out) :: trans(ng,nlev,istartcol:iendcol)
    real(jprb), intent(out) :: source_up(ng,nlev,istartcol:iendcol),source_dn(ng,nlev,istartcol:iendcol)
    real(jprb), intent(out) :: flux_up(ng,nlev+1,istartcol:iendcol),flux_dn(ng,nlev+1,istartcol:iendcol)
    integer :: jcol,jg,jlev

    !$acc parallel loop collapse(2) default(present) async(1)
    do jcol=istartcol,iendcol
      do jg=1,ng
        flux_dn(jg,1,jcol)=0.0_jprb
        !$acc loop seq
        do jlev=1,nlev
          call calc_no_scattering_transmittance_lw_single_cell_omp(od(jg,jlev,jcol), &
               & planck_hl(jg,jlev,jcol),planck_hl(jg,jlev+1,jcol),trans(jg,jlev,jcol), &
               & source_up(jg,jlev,jcol),source_dn(jg,jlev,jcol))
          flux_dn(jg,jlev+1,jcol)=trans(jg,jlev,jcol)*flux_dn(jg,jlev,jcol)+source_dn(jg,jlev,jcol)
        end do
        flux_up(jg,nlev+1,jcol)=emission(jg,jcol)+albedo(jg,jcol)*flux_dn(jg,nlev+1,jcol)
        !$acc loop seq
        do jlev=nlev,1,-1
          flux_up(jg,jlev,jcol)=trans(jg,jlev,jcol)*flux_up(jg,jlev+1,jcol)+source_up(jg,jlev,jcol)
        end do
      end do
    end do
    !$acc end parallel loop
  end subroutine tripleclouds_clear_lw_acc

  ! Absorption-only cloudy-region layer properties. The region-dependent
  ! emission is weighted here, as in the host Tripleclouds calculation.
  ! All inputs and outputs must be present on the device.
  subroutine tripleclouds_cloud_absorption_lw_acc(ng,nband,nlev,istartcol,iendcol, &
       &  band,od,od_cloud,od_scaling,region_fracs,planck_hl,trans,source_up,source_dn)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_no_scattering_transmittance_lw_single_cell_omp
    implicit none
    integer, intent(in) :: ng,nband,nlev,istartcol,iendcol
    integer, intent(in) :: band(ng)
    real(jprb), intent(in) :: od(ng,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: od_cloud(nband,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: od_scaling(2:3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: region_fracs(3,nlev,istartcol:iendcol)
    real(jprb), intent(in) :: planck_hl(ng,nlev+1,istartcol:iendcol)
    real(jprb), intent(out) :: trans(ng,2:3,nlev,istartcol:iendcol)
    real(jprb), intent(out) :: source_up(ng,2:3,nlev,istartcol:iendcol)
    real(jprb), intent(out) :: source_dn(ng,2:3,nlev,istartcol:iendcol)
    real(jprb) :: od_total
    integer :: jcol,jlev,jreg,jg

    !$acc parallel loop collapse(4) default(present) private(od_total) async(1)
    do jcol=istartcol,iendcol
      do jlev=1,nlev
        do jreg=2,3
          do jg=1,ng
            od_total=od(jg,jlev,jcol)+od_cloud(band(jg),jlev,jcol)*od_scaling(jreg,jlev,jcol)
            call calc_no_scattering_transmittance_lw_single_cell_omp(od_total, &
                 & planck_hl(jg,jlev,jcol),planck_hl(jg,jlev+1,jcol),trans(jg,jreg,jlev,jcol), &
                 & source_up(jg,jreg,jlev,jcol),source_dn(jg,jreg,jlev,jcol))
            source_up(jg,jreg,jlev,jcol)=region_fracs(jreg,jlev,jcol)*source_up(jg,jreg,jlev,jcol)
            source_dn(jg,jreg,jlev,jcol)=region_fracs(jreg,jlev,jcol)*source_dn(jg,jreg,jlev,jcol)
          end do
        end do
      end do
    end do
    !$acc end parallel loop
  end subroutine tripleclouds_cloud_absorption_lw_acc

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
  ! host solver. Only interfaces at or below cloud_top are defined.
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
    real(jprb), intent(out) :: flux_up(ng,3,nlev+1),flux_dn(ng,3,nlev+1)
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

end module radiation_tc_lw_kernels
