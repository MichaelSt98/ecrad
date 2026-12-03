! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.

! Tripleclouds shortwave device kernels.
!
! Leaf kernels of the Tripleclouds SW pipeline, extracted verbatim from
! radiation_tripleclouds_sw.F90 and the former
! radiation_tripleclouds_sw_block.h include so that they form a proper
! module with explicit dependencies, per the GPU porting kernel contract
! (ECRAD_GPU_PORTING.md section 2): explicit-shape dummy arrays only,
! every loop's parallel placement explicit, bounded private state, ACC
! async queue 1.  The block-level orchestrator
! (solver_tripleclouds_sw_block_acc) stays in the solver module; the
! OMP-GPU backend does not dispatch to the TC block solvers yet (the OMP
! build takes the CPU path in the caller).  tripleclouds_down_layer_sw_acc
! and tripleclouds_cloudy_optics_sw_acc are currently unreferenced and are
! retained with their original formulations.

#include "radiation_component_ranges.h"
module radiation_tc_sw_kernels
  implicit none
  private
  public :: tripleclouds_block_sw_acc, &
       &    tripleclouds_clear_optics_sw_acc, tripleclouds_cloudy_optics_sw_acc, &
       &    tripleclouds_cloudy_column_sw_acc, tripleclouds_clear_adding_sw_acc, &
       &    tripleclouds_adding_sw_acc, tripleclouds_down_layer_sw_acc, &
       &    tripleclouds_down_column_sw_acc

contains

  ! Block-wide SW kernels. The first kernel exposes column x level x g-point
  ! parallelism; the recurrences expose column x g-point parallelism and keep
  ! their vertical state on device. The caller owns the data region.
  subroutine tripleclouds_block_sw_acc(ng,nband,nlev,first,last,band,mu,clear, &
       & od,ssa,g,oc,sc,gc,scale,frac,v,ad_surface,a_surface,incoming,do_delta, &
       & r,t,rd,td,tt,a,ad,up,dn,direct)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_ref_trans_sw_scalar_omp
    implicit none
    integer, intent(in) :: ng,nband,nlev,first,last,band(ng)
    real(jprb), intent(in) :: mu(first:last)
    logical, intent(in) :: clear(0:nlev+1,first:last),do_delta
    real(jprb), intent(in) :: od(ng,nlev,first:last),ssa(ng,nlev,first:last),g(ng,nlev,first:last)
    real(jprb), intent(in) :: oc(nband,nlev,first:last),sc(nband,nlev,first:last),gc(nband,nlev,first:last)
    real(jprb), intent(in) :: scale(2:3,nlev,first:last),frac(3,nlev,first:last),v(3,3,nlev+1,first:last)
    real(jprb), intent(in) :: ad_surface(ng,first:last),a_surface(ng,first:last),incoming(ng,first:last)
    ! Region 4 is the independent clear-sky calculation.
    real(jprb), intent(out) :: r(ng,4,nlev,first:last),t(ng,4,nlev,first:last)
    real(jprb), intent(out) :: rd(ng,4,nlev,first:last),td(ng,4,nlev,first:last),tt(ng,4,nlev,first:last)
    real(jprb), intent(out) :: a(ng,4,nlev+1,first:last),ad(ng,4,nlev+1,first:last)
    real(jprb), intent(out) :: up(ng,4,nlev+1,first:last),dn(ng,4,nlev+1,first:last)
    real(jprb), intent(out) :: direct(ng,4,nlev+1,first:last)
    real(jprb) :: ot,st,gt,scatter,cloud_scatter,f,inverse,below(4),below_direct(4)
    real(jprb) :: diff(4),beam(4),mapped_diff(3),mapped_beam(3)
    integer :: jcol,jlev,jg,jreg,jreg2,iband

    ECRAD_PROFILE_START("tc/sw/optics")
    !$acc parallel loop collapse(3) default(present) &
    !$acc private(jreg,iband,ot,st,gt,scatter,cloud_scatter,f)
    do jcol=first,last
      do jlev=1,nlev
        do jg=1,ng
          !$acc loop seq
          do jreg=1,4
            r(jg,jreg,jlev,jcol)=0.0_jprb
            t(jg,jreg,jlev,jcol)=1.0_jprb
            rd(jg,jreg,jlev,jcol)=0.0_jprb
            td(jg,jreg,jlev,jcol)=0.0_jprb
            tt(jg,jreg,jlev,jcol)=1.0_jprb
            if (mu(jcol) >= 1.0e-10_jprb) then
              if (jreg == 1 .or. jreg == 4) then
                ot=od(jg,jlev,jcol)
                st=ssa(jg,jlev,jcol)
                gt=g(jg,jlev,jcol)
              else if (.not. clear(jlev,jcol)) then
                iband=band(jg)
                scatter=od(jg,jlev,jcol)*ssa(jg,jlev,jcol)
                cloud_scatter=oc(iband,jlev,jcol)*sc(iband,jlev,jcol)*scale(jreg,jlev,jcol)
                ot=od(jg,jlev,jcol)+oc(iband,jlev,jcol)*scale(jreg,jlev,jcol)
                st=(scatter+cloud_scatter)/ot
                gt=(scatter*g(jg,jlev,jcol)+cloud_scatter*gc(iband,jlev,jcol))/(scatter+cloud_scatter)
                if (do_delta) then
                  f=gt*gt
                  ot=ot*(1.0_jprb-st*f)
                  st=st*(1.0_jprb-f)/(1.0_jprb-st*f)
                  gt=gt/(1.0_jprb+gt)
                end if
              else
                cycle
              end if
              call calc_ref_trans_sw_scalar_omp(mu(jcol),ot,st,gt,r(jg,jreg,jlev,jcol), &
                   & t(jg,jreg,jlev,jcol),rd(jg,jreg,jlev,jcol),td(jg,jreg,jlev,jcol),tt(jg,jreg,jlev,jcol))
            end if
          end do
        end do
      end do
    end do
    !$acc end parallel loop

    ECRAD_PROFILE_END
    ECRAD_PROFILE_START("tc/sw/adding_sweep_fused")
    !$acc parallel loop collapse(2) default(present) &
    !$acc private(jlev,jreg,jreg2,inverse,below,below_direct,diff,beam,mapped_diff,mapped_beam)
    do jcol=first,last
      do jg=1,ng
        !$acc loop seq
        do jreg=1,4
          a(jg,jreg,nlev+1,jcol)=a_surface(jg,jcol)
          ad(jg,jreg,nlev+1,jcol)=mu(jcol)*ad_surface(jg,jcol)
          if (jreg == 2 .or. jreg == 3) then
            if (clear(nlev,jcol)) then
              a(jg,jreg,nlev+1,jcol)=0.0_jprb
              ad(jg,jreg,nlev+1,jcol)=0.0_jprb
            end if
          end if
        end do
        !$acc loop seq
        do jlev=nlev,1,-1
          below=0.0_jprb
          below_direct=0.0_jprb
          !$acc loop seq
          do jreg=1,4
            if (jreg == 1 .or. jreg == 4 .or. .not. clear(jlev,jcol)) then
              inverse=1.0_jprb/(1.0_jprb-a(jg,jreg,jlev+1,jcol)*r(jg,jreg,jlev,jcol))
              below(jreg)=r(jg,jreg,jlev,jcol)+t(jg,jreg,jlev,jcol)*t(jg,jreg,jlev,jcol) &
                   & *a(jg,jreg,jlev+1,jcol)*inverse
              below_direct(jreg)=rd(jg,jreg,jlev,jcol)+(tt(jg,jreg,jlev,jcol)*ad(jg,jreg,jlev+1,jcol) &
                   & +td(jg,jreg,jlev,jcol)*a(jg,jreg,jlev+1,jcol))*t(jg,jreg,jlev,jcol)*inverse
            end if
          end do
          !$acc loop seq
          do jreg=1,4
            a(jg,jreg,jlev,jcol)=below(jreg)
            ad(jg,jreg,jlev,jcol)=below_direct(jreg)
            if (jreg <= 3 .and. .not. (clear(jlev,jcol) .and. clear(jlev-1,jcol))) then
              a(jg,jreg,jlev,jcol)=0.0_jprb
              ad(jg,jreg,jlev,jcol)=0.0_jprb
              !$acc loop seq
              do jreg2=1,3
                a(jg,jreg,jlev,jcol)=a(jg,jreg,jlev,jcol)+below(jreg2)*v(jreg2,jreg,jlev,jcol)
                ad(jg,jreg,jlev,jcol)=ad(jg,jreg,jlev,jcol)+below_direct(jreg2)*v(jreg2,jreg,jlev,jcol)
              end do
            end if
          end do
        end do
        diff=0.0_jprb
        !$acc loop seq
        do jreg=1,4
          beam(jreg)=incoming(jg,jcol)
          if (jreg <= 3) beam(jreg)=beam(jreg)*frac(jreg,1,jcol)
          if (mu(jcol) < 1.0e-10_jprb) beam(jreg)=0.0_jprb
          dn(jg,jreg,1,jcol)=0.0_jprb
          direct(jg,jreg,1,jcol)=beam(jreg)
          up(jg,jreg,1,jcol)=beam(jreg)*ad(jg,jreg,1,jcol)
        end do
        !$acc loop seq
        do jlev=1,nlev
          !$acc loop seq
          do jreg=1,4
            if ((jreg == 2 .or. jreg == 3) .and. clear(jlev,jcol)) then
              diff(jreg)=0.0_jprb
              beam(jreg)=0.0_jprb
              up(jg,jreg,jlev+1,jcol)=0.0_jprb
            else
              diff(jreg)=(t(jg,jreg,jlev,jcol)*diff(jreg)+beam(jreg) &
                   & *(tt(jg,jreg,jlev,jcol)*ad(jg,jreg,jlev+1,jcol)*r(jg,jreg,jlev,jcol) &
                   & +td(jg,jreg,jlev,jcol)))/(1.0_jprb-r(jg,jreg,jlev,jcol)*a(jg,jreg,jlev+1,jcol))
              beam(jreg)=tt(jg,jreg,jlev,jcol)*beam(jreg)
              up(jg,jreg,jlev+1,jcol)=beam(jreg)*ad(jg,jreg,jlev+1,jcol) &
                   & +diff(jreg)*a(jg,jreg,jlev+1,jcol)
            end if
          end do
          if (.not. (clear(jlev,jcol) .and. clear(jlev+1,jcol))) then
            mapped_diff=0.0_jprb
            mapped_beam=0.0_jprb
            !$acc loop seq
            do jreg=1,3
              !$acc loop seq
              do jreg2=1,3
                mapped_diff(jreg)=mapped_diff(jreg)+v(jreg,jreg2,jlev+1,jcol)*diff(jreg2)
                mapped_beam(jreg)=mapped_beam(jreg)+v(jreg,jreg2,jlev+1,jcol)*beam(jreg2)
              end do
            end do
            diff(1:3)=mapped_diff
            beam(1:3)=mapped_beam
          end if
          dn(jg,:,jlev+1,jcol)=diff
          direct(jg,:,jlev+1,jcol)=beam
        end do
      end do
    end do
    !$acc end parallel loop
    ECRAD_PROFILE_END
  end subroutine tripleclouds_block_sw_acc

  ! The caller must not invoke this for mu0 below the horizon.
  subroutine tripleclouds_clear_optics_sw_acc(ng,nlev,mu0,od,ssa,g, &
       &  reflectance,transmittance,ref_dir,trans_dir_diff,trans_dir_dir)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_ref_trans_sw_scalar_omp
    implicit none
    integer, intent(in) :: ng,nlev
    real(jprb), intent(in) :: mu0,od(ng,nlev),ssa(ng,nlev),g(ng,nlev)
    real(jprb), intent(out) :: reflectance(ng,nlev),transmittance(ng,nlev),ref_dir(ng,nlev)
    real(jprb), intent(out) :: trans_dir_diff(ng,nlev),trans_dir_dir(ng,nlev)
    integer :: jg,jlev
    !$acc parallel loop collapse(2) default(present) async(1)
    do jlev=1,nlev
      do jg=1,ng
        call calc_ref_trans_sw_scalar_omp(mu0,od(jg,jlev),ssa(jg,jlev),g(jg,jlev), &
             & reflectance(jg,jlev),transmittance(jg,jlev),ref_dir(jg,jlev), &
             & trans_dir_diff(jg,jlev),trans_dir_dir(jg,jlev))
      end do
    end do
    !$acc end parallel loop
  end subroutine tripleclouds_clear_optics_sw_acc

  ! Staged cloudy-region optics for one level of one column.
  subroutine tripleclouds_cloudy_optics_sw_acc(ng,nband,mu0,band,od,ssa,g, &
       & od_cloud,ssa_cloud,g_cloud,scaling,do_delta,r,t,rd,td,tt)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_ref_trans_sw_scalar_omp
    implicit none
    integer, intent(in) :: ng,nband,band(ng)
    real(jprb), intent(in) :: mu0,od(ng),ssa(ng),g(ng)
    real(jprb), intent(in) :: od_cloud(nband),ssa_cloud(nband),g_cloud(nband),scaling(2)
    logical, intent(in) :: do_delta
    real(jprb), intent(out) :: r(ng,2),t(ng,2),rd(ng,2),td(ng,2),tt(ng,2)
    real(jprb) :: scatter,cloud_scatter,ot,st,gt,f
    integer :: jg,jreg,iband
    !$acc data copyin(band,od,ssa,g,od_cloud,ssa_cloud,g_cloud,scaling) copyout(r,t,rd,td,tt)
    !$acc parallel loop collapse(2) private(iband,scatter,cloud_scatter,ot,st,gt,f)
    do jreg=1,2
      do jg=1,ng
        iband=band(jg)
        scatter=od(jg)*ssa(jg)
        cloud_scatter=od_cloud(iband)*ssa_cloud(iband)*scaling(jreg)
        ot=od(jg)+od_cloud(iband)*scaling(jreg)
        st=(scatter+cloud_scatter)/ot
        gt=(scatter*g(jg)+cloud_scatter*g_cloud(iband))/(scatter+cloud_scatter)
        if (do_delta) then
          f=gt*gt
          ot=ot*(1.0_jprb-st*f)
          st=st*(1.0_jprb-f)/(1.0_jprb-st*f)
          gt=gt/(1.0_jprb+gt)
        end if
        call calc_ref_trans_sw_scalar_omp(mu0,ot,st,gt,r(jg,jreg),t(jg,jreg), &
             & rd(jg,jreg),td(jg,jreg),tt(jg,jreg))
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_cloudy_optics_sw_acc

  ! Stage all layers of a column together rather than transferring each layer.
  subroutine tripleclouds_cloudy_column_sw_acc(ng,nband,nlev,mu0,band,clear,od,ssa,g, &
       & od_cloud,ssa_cloud,g_cloud,scaling,do_delta,r,t,rd,td,tt)
    use parkind1, only : jprb
    use radiation_two_stream, only : calc_ref_trans_sw_scalar_omp
    implicit none
    integer, intent(in) :: ng,nband,nlev,band(ng)
    logical, intent(in) :: clear(0:nlev+1),do_delta
    real(jprb), intent(in) :: mu0,od(ng,nlev),ssa(ng,nlev),g(ng,nlev)
    real(jprb), intent(in) :: od_cloud(nband,nlev),ssa_cloud(nband,nlev),g_cloud(nband,nlev)
    real(jprb), intent(in) :: scaling(2,nlev)
    real(jprb), intent(out) :: r(ng,2,nlev),t(ng,2,nlev),rd(ng,2,nlev),td(ng,2,nlev),tt(ng,2,nlev)
    real(jprb) :: scatter,cloud_scatter,ot,st,gt,f
    integer :: jg,jreg,jlev,iband
    !$acc data copyin(band,clear,od,ssa,g,od_cloud,ssa_cloud,g_cloud,scaling) copyout(r,t,rd,td,tt)
    !$acc parallel loop collapse(3) private(iband,scatter,cloud_scatter,ot,st,gt,f)
    do jlev=1,nlev
      do jreg=1,2
        do jg=1,ng
          if (.not. clear(jlev)) then
            iband=band(jg)
            scatter=od(jg,jlev)*ssa(jg,jlev)
            cloud_scatter=od_cloud(iband,jlev)*ssa_cloud(iband,jlev)*scaling(jreg,jlev)
            ot=od(jg,jlev)+od_cloud(iband,jlev)*scaling(jreg,jlev)
            st=(scatter+cloud_scatter)/ot
            gt=(scatter*g(jg,jlev)+cloud_scatter*g_cloud(iband,jlev))/(scatter+cloud_scatter)
            if (do_delta) then
              f=gt*gt
              ot=ot*(1.0_jprb-st*f)
              st=st*(1.0_jprb-f)/(1.0_jprb-st*f)
              gt=gt/(1.0_jprb+gt)
            end if
            call calc_ref_trans_sw_scalar_omp(mu0,ot,st,gt,r(jg,jreg,jlev),t(jg,jreg,jlev), &
                 & rd(jg,jreg,jlev),td(jg,jreg,jlev),tt(jg,jreg,jlev))
          else
            r(jg,jreg,jlev)=0.0_jprb
            t(jg,jreg,jlev)=0.0_jprb
            rd(jg,jreg,jlev)=0.0_jprb
            td(jg,jreg,jlev)=0.0_jprb
            tt(jg,jreg,jlev)=0.0_jprb
          end if
        end do
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_cloudy_column_sw_acc

  ! Clear-sky adding is independent at each g-point, but sequential in level.
  subroutine tripleclouds_clear_adding_sw_acc(ng,nlev,r,t,rd,td,tt,albedo,albedo_direct)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nlev
    real(jprb), intent(in) :: r(ng,nlev),t(ng,nlev),rd(ng,nlev),td(ng,nlev),tt(ng,nlev)
    real(jprb), intent(inout) :: albedo(ng,nlev+1),albedo_direct(ng,nlev+1)
    real(jprb) :: inverse
    integer :: jg,jlev
    !$acc data copyin(r,t,rd,td,tt) copy(albedo,albedo_direct)
    !$acc parallel loop private(inverse,jlev)
    do jg=1,ng
      !$acc loop seq
      do jlev=nlev,1,-1
        inverse=1.0_jprb/(1.0_jprb-albedo(jg,jlev+1)*r(jg,jlev))
        albedo(jg,jlev)=r(jg,jlev)+t(jg,jlev)*t(jg,jlev)*albedo(jg,jlev+1)*inverse
        albedo_direct(jg,jlev)=rd(jg,jlev)+(tt(jg,jlev)*albedo_direct(jg,jlev+1) &
             & +td(jg,jlev)*albedo(jg,jlev+1))*t(jg,jlev)*inverse
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_clear_adding_sw_acc

  ! All-sky bottom-up adding, including overlap between adjacent regions.
  subroutine tripleclouds_adding_sw_acc(ng,nlev,clear,v,rc,tc,rdc,tdc,ttc, &
       & r,t,rd,td,tt,albedo,albedo_direct)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nlev
    logical, intent(in) :: clear(0:nlev+1)
    real(jprb), intent(in) :: v(3,3,nlev+1)
    real(jprb), intent(in) :: rc(ng,nlev),tc(ng,nlev),rdc(ng,nlev),tdc(ng,nlev),ttc(ng,nlev)
    real(jprb), intent(in) :: r(ng,2:3,nlev),t(ng,2:3,nlev),rd(ng,2:3,nlev)
    real(jprb), intent(in) :: td(ng,2:3,nlev),tt(ng,2:3,nlev)
    real(jprb), intent(inout) :: albedo(ng,3,nlev+1),albedo_direct(ng,3,nlev+1)
    real(jprb) :: below(3),below_direct(3),inverse
    integer :: jg,jlev,jreg,jreg2
    !$acc data copyin(clear,v,rc,tc,rdc,tdc,ttc,r,t,rd,td,tt) copy(albedo,albedo_direct)
    !$acc parallel loop private(jlev,jreg,jreg2,below,below_direct,inverse)
    do jg=1,ng
      !$acc loop seq
      do jlev=nlev,1,-1
        below=0.0_jprb
        below_direct=0.0_jprb
        inverse=1.0_jprb/(1.0_jprb-albedo(jg,1,jlev+1)*rc(jg,jlev))
        below(1)=rc(jg,jlev)+tc(jg,jlev)*tc(jg,jlev)*albedo(jg,1,jlev+1)*inverse
        below_direct(1)=rdc(jg,jlev)+(ttc(jg,jlev)*albedo_direct(jg,1,jlev+1) &
             & +tdc(jg,jlev)*albedo(jg,1,jlev+1))*tc(jg,jlev)*inverse
        if (.not. clear(jlev)) then
          do jreg=2,3
            inverse=1.0_jprb/(1.0_jprb-albedo(jg,jreg,jlev+1)*r(jg,jreg,jlev))
            below(jreg)=r(jg,jreg,jlev)+t(jg,jreg,jlev)*t(jg,jreg,jlev)*albedo(jg,jreg,jlev+1)*inverse
            below_direct(jreg)=rd(jg,jreg,jlev)+(tt(jg,jreg,jlev)*albedo_direct(jg,jreg,jlev+1) &
                 & +td(jg,jreg,jlev)*albedo(jg,jreg,jlev+1))*t(jg,jreg,jlev)*inverse
          end do
        end if
        do jreg=1,3
          if (clear(jlev) .and. clear(jlev-1)) then
            albedo(jg,jreg,jlev)=below(jreg)
            albedo_direct(jg,jreg,jlev)=below_direct(jreg)
          else
            albedo(jg,jreg,jlev)=0.0_jprb
            albedo_direct(jg,jreg,jlev)=0.0_jprb
            do jreg2=1,3
              albedo(jg,jreg,jlev)=albedo(jg,jreg,jlev)+below(jreg2)*v(jreg2,jreg,jlev)
              albedo_direct(jg,jreg,jlev)=albedo_direct(jg,jreg,jlev)+below_direct(jreg2)*v(jreg2,jreg,jlev)
            end do
          end if
        end do
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_adding_sw_acc

  ! Staged downward propagation through one layer; overlap remains with
  ! the caller so diagnostic summation retains its original ordering.
  subroutine tripleclouds_down_layer_sw_acc(ng,clear_layer,do_clear,rc,tc,tdc,ttc, &
       & r,t,td,tt,a,ad,ac,adc,dn,up,direct,dnc,upc,directc)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng
    logical, intent(in) :: clear_layer,do_clear
    real(jprb), intent(in) :: rc(ng),tc(ng),tdc(ng),ttc(ng)
    real(jprb), intent(in) :: r(ng,2:3),t(ng,2:3),td(ng,2:3),tt(ng,2:3)
    real(jprb), intent(in) :: a(ng,3),ad(ng,3),ac(ng),adc(ng)
    real(jprb), intent(inout) :: dn(ng,3),direct(ng,3),dnc(ng),directc(ng)
    real(jprb), intent(out) :: up(ng,3),upc(ng)
    integer :: jg,jreg
    !$acc data copyin(rc,tc,tdc,ttc,r,t,td,tt,a,ad,ac,adc) &
    !$acc      copy(dn,direct,dnc,directc) copyout(up,upc)
    !$acc parallel loop private(jreg)
    do jg=1,ng
      if (do_clear) then
        dnc(jg)=(tc(jg)*dnc(jg)+directc(jg)*(ttc(jg)*adc(jg)*rc(jg)+tdc(jg))) &
             & /(1.0_jprb-rc(jg)*ac(jg))
        directc(jg)=ttc(jg)*directc(jg)
        upc(jg)=directc(jg)*adc(jg)+dnc(jg)*ac(jg)
      end if
      dn(jg,1)=(tc(jg)*dn(jg,1)+direct(jg,1)*(ttc(jg)*ad(jg,1)*rc(jg)+tdc(jg))) &
           & /(1.0_jprb-rc(jg)*a(jg,1))
      direct(jg,1)=ttc(jg)*direct(jg,1)
      up(jg,1)=direct(jg,1)*ad(jg,1)+dn(jg,1)*a(jg,1)
      do jreg=2,3
        if (clear_layer) then
          dn(jg,jreg)=0.0_jprb
          direct(jg,jreg)=0.0_jprb
          up(jg,jreg)=0.0_jprb
        else
          dn(jg,jreg)=(t(jg,jreg)*dn(jg,jreg)+direct(jg,jreg) &
               & *(tt(jg,jreg)*ad(jg,jreg)*r(jg,jreg)+td(jg,jreg))) &
               & /(1.0_jprb-r(jg,jreg)*a(jg,jreg))
          direct(jg,jreg)=tt(jg,jreg)*direct(jg,jreg)
          up(jg,jreg)=direct(jg,jreg)*ad(jg,jreg)+dn(jg,jreg)*a(jg,jreg)
        end if
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_down_layer_sw_acc

  ! Downward sweep and interface overlap for an entire column. Each g-point
  ! keeps its three-region state on device through the sequential level loop.
  ! Return profiles once for the existing host diagnostics.
  subroutine tripleclouds_down_column_sw_acc(ng,nlev,clear,do_clear,v,rc,tc,tdc,ttc, &
       & r,t,td,tt,a,ad,ac,adc,dn0,direct0,dnc0,directc0,dn,up,direct,dnc,upc,directc)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nlev
    logical, intent(in) :: clear(0:nlev+1),do_clear
    real(jprb), intent(in) :: v(3,3,nlev+1)
    real(jprb), intent(in) :: rc(ng,nlev),tc(ng,nlev),tdc(ng,nlev),ttc(ng,nlev)
    real(jprb), intent(in) :: r(ng,2:3,nlev),t(ng,2:3,nlev),td(ng,2:3,nlev),tt(ng,2:3,nlev)
    real(jprb), intent(in) :: a(ng,3,nlev+1),ad(ng,3,nlev+1),ac(ng,nlev+1),adc(ng,nlev+1)
    real(jprb), intent(in) :: dn0(ng,3),direct0(ng,3),dnc0(ng),directc0(ng)
    real(jprb), intent(out) :: dn(ng,3,nlev),up(ng,3,nlev),direct(ng,3,nlev)
    real(jprb), intent(out) :: dnc(ng,nlev),upc(ng,nlev),directc(ng,nlev)
    real(jprb) :: diff(3),beam(3),diff_below(3),beam_below(3),diff_clear,beam_clear
    integer :: jg,jlev,jreg,jreg2
    !$acc data copyin(clear,v,rc,tc,tdc,ttc,r,t,td,tt,a,ad,ac,adc,dn0,direct0,dnc0,directc0) &
    !$acc      copyout(dn,up,direct,dnc,upc,directc)
    !$acc parallel loop private(diff,beam,diff_below,beam_below,diff_clear,beam_clear,jlev,jreg,jreg2)
    do jg=1,ng
      diff(:)=dn0(jg,:)
      beam(:)=direct0(jg,:)
      diff_clear=0.0_jprb
      beam_clear=0.0_jprb
      if (do_clear) then
        diff_clear=dnc0(jg)
        beam_clear=directc0(jg)
      end if
      !$acc loop seq
      do jlev=1,nlev
        if (do_clear) then
          diff_clear=(tc(jg,jlev)*diff_clear+beam_clear &
               & *(ttc(jg,jlev)*adc(jg,jlev+1)*rc(jg,jlev)+tdc(jg,jlev))) &
               & /(1.0_jprb-rc(jg,jlev)*ac(jg,jlev+1))
          beam_clear=ttc(jg,jlev)*beam_clear
        end if
        dnc(jg,jlev)=diff_clear
        directc(jg,jlev)=beam_clear
        upc(jg,jlev)=0.0_jprb
        if (do_clear) then
          upc(jg,jlev)=beam_clear*adc(jg,jlev+1)+diff_clear*ac(jg,jlev+1)
        end if
        diff(1)=(tc(jg,jlev)*diff(1)+beam(1) &
             & *(ttc(jg,jlev)*ad(jg,1,jlev+1)*rc(jg,jlev)+tdc(jg,jlev))) &
             & /(1.0_jprb-rc(jg,jlev)*a(jg,1,jlev+1))
        beam(1)=ttc(jg,jlev)*beam(1)
        up(jg,1,jlev)=beam(1)*ad(jg,1,jlev+1)+diff(1)*a(jg,1,jlev+1)
        !$acc loop seq
        do jreg=2,3
          if (clear(jlev)) then
            diff(jreg)=0.0_jprb
            beam(jreg)=0.0_jprb
            up(jg,jreg,jlev)=0.0_jprb
          else
            diff(jreg)=(t(jg,jreg,jlev)*diff(jreg)+beam(jreg) &
                 & *(tt(jg,jreg,jlev)*ad(jg,jreg,jlev+1)*r(jg,jreg,jlev)+td(jg,jreg,jlev))) &
                 & /(1.0_jprb-r(jg,jreg,jlev)*a(jg,jreg,jlev+1))
            beam(jreg)=tt(jg,jreg,jlev)*beam(jreg)
            up(jg,jreg,jlev)=beam(jreg)*ad(jg,jreg,jlev+1)+diff(jreg)*a(jg,jreg,jlev+1)
          end if
        end do
        if (.not. (clear(jlev) .and. clear(jlev+1))) then
          !$acc loop seq
          do jreg=1,3
            diff_below(jreg)=0.0_jprb
            beam_below(jreg)=0.0_jprb
            !$acc loop seq
            do jreg2=1,3
              diff_below(jreg)=diff_below(jreg)+v(jreg,jreg2,jlev+1)*diff(jreg2)
              beam_below(jreg)=beam_below(jreg)+v(jreg,jreg2,jlev+1)*beam(jreg2)
            end do
          end do
          diff(:)=diff_below(:)
          beam(:)=beam_below(:)
        end if
        dn(jg,:,jlev)=diff(:)
        direct(jg,:,jlev)=beam(:)
      end do
    end do
    !$acc end parallel loop
    !$acc end data
  end subroutine tripleclouds_down_column_sw_acc

end module radiation_tc_sw_kernels
