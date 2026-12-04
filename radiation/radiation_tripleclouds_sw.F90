! radiation_tripleclouds_sw.F90 - Shortwave "Tripleclouds" solver
!
! (C) Copyright 2016- ECMWF.
!
! This software is licensed under the terms of the Apache Licence Version 2.0
! which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
!
! In applying this licence, ECMWF does not waive the privileges and immunities
! granted to it by virtue of its status as an intergovernmental organisation
! nor does it submit to any jurisdiction.
!
! Author:  Robin Hogan
! Email:   r.j.hogan@ecmwf.int
!
! Modifications
!   2017-04-11  R. Hogan  Receive albedos at g-points
!   2017-04-22  R. Hogan  Store surface fluxes at all g-points
!   2017-10-23  R. Hogan  Renamed single-character variables
!   2018-10-08  R. Hogan  Call calc_region_properties
!   2019-01-02  R. Hogan  Fixed problem of do_save_spectral_flux .and. .not. do_sw_direct
!   2020-09-18  R. Hogan  Replaced some array expressions with loops for speed
!   2021-10-01  P. Ukkonen Performance optimizations: batched computations

#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC) && !defined(ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW)
#define ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW
#endif
#include "radiation_component_ranges.h"
module radiation_tripleclouds_sw
#ifdef HAVE_NVTX
  use nvtx, only : nvtxStartRange,nvtxEndRange
#endif

  public
#ifdef ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW
  private :: pack_tc_profiles,pack_tc_edges,pack_tc_spectral
  private :: tc_spectral_indices,tc_transpose_profiles,tc_transpose_direct
  private :: pack_tc_profile_pair,pack_tc_profile,pack_tc_edge_pair,pack_tc_edge,pack_tc_band_pair,pack_tc_band
#endif
#ifdef HAVE_NVTX
  private :: nvtxStartRange,nvtxEndRange
#endif

contains
#include "radiation_tripleclouds_sw_block.h"
  ! Provides elemental function "delta_eddington"
#include "radiation_delta_eddington.h"

  ! Small routine for scaling cloud optical depth in the cloudy
  ! regions
#include "radiation_optical_depth_scaling.h"

  ! Clear-region shortwave two-stream properties for one sunlit column.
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(2) &
    !$omp& map(present, alloc:od,ssa,g,reflectance,transmittance,ref_dir,trans_dir_diff,trans_dir_dir)
#endif
    do jlev=1,nlev
      do jg=1,ng
        call calc_ref_trans_sw_scalar_omp(mu0,od(jg,jlev),ssa(jg,jlev),g(jg,jlev), &
             & reflectance(jg,jlev),transmittance(jg,jlev),ref_dir(jg,jlev), &
             & trans_dir_diff(jg,jlev),trans_dir_dir(jg,jlev))
      end do
    end do
    !$acc end parallel loop
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(2) &
    !$omp& map(present, alloc:band,od,ssa,g,od_cloud,ssa_cloud,g_cloud,scaling,r,t,rd,td,tt) &
    !$omp& private(iband,scatter,cloud_scatter,ot,st,gt,f)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(3) &
    !$omp& map(present, alloc:band,clear,od,ssa,g,od_cloud,ssa_cloud,g_cloud,scaling,r,t,rd,td,tt) &
    !$omp& private(iband,scatter,cloud_scatter,ot,st,gt,f)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do &
    !$omp& map(present, alloc:r,t,rd,td,tt,albedo,albedo_direct) private(inverse,jlev)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do &
    !$omp& map(present, alloc:clear,v,rc,tc,rdc,tdc,ttc,r,t,rd,td,tt,albedo,albedo_direct) &
    !$omp& private(jlev,jreg,jreg2,below,below_direct,inverse)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do &
    !$omp& map(present, alloc:rc,tc,tdc,ttc,r,t,td,tt,a,ad,ac,adc,dn,up,direct,dnc,upc,directc) private(jreg)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do &
    !$omp& map(present, alloc:clear,v,rc,tc,tdc,ttc,r,t,td,tt,a,ad,ac,adc,dn0,direct0,dnc0,directc0, &
    !$omp& dn,up,direct,dnc,upc,directc) &
    !$omp& private(diff,beam,diff_below,beam_below,diff_clear,beam_clear,jlev,jreg,jreg2)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
    !$acc end data
  end subroutine tripleclouds_down_column_sw_acc

  !---------------------------------------------------------------------
  ! This module contains just one subroutine, the shortwave
  ! "Tripleclouds" solver in which cloud inhomogeneity is treated by
  ! dividing each model level into three regions, one clear and two
  ! cloudy (with differing optical depth). This approach was described
  ! by Shonk and Hogan (2008).
  subroutine solver_tripleclouds_sw(nlev,istartcol,iendcol, &
       &  config, single_level, cloud, & 
       &  od, ssa, g, od_cloud, ssa_cloud, g_cloud, &
       &  albedo_direct, albedo_diffuse, incoming_sw, &
       &  flux, do_device_flux)

    use parkind1, only           : jprb
    use yomhook,  only           : lhook, dr_hook, jphook

!    use radiation_io, only             : nulout
    use radiation_config, only         : config_type, IPdfShapeGamma
    use radiation_single_level, only   : single_level_type
    use radiation_cloud, only          : cloud_type
    use radiation_regions, only        : calc_region_properties, calc_tripleclouds_regions_acc
    use radiation_overlap, only        : calc_overlap_matrices, calc_tripleclouds_overlap_acc
    use radiation_flux, only           : flux_type, &
         &                               indexed_sum, add_indexed_sum
    use radiation_matrix, only         : singlemat_x_vec
    use radiation_two_stream, only     : calc_ref_trans_sw

    implicit none

    ! Number of regions
    integer, parameter :: nregions = 3
    
    ! Inputs
    integer, intent(in) :: nlev               ! number of model levels
    integer, intent(in) :: istartcol, iendcol ! range of columns to process
    type(config_type),        intent(in) :: config
    type(single_level_type),  intent(in) :: single_level
    type(cloud_type),         intent(in) :: cloud

    ! Gas and aerosol optical depth, single-scattering albedo and
    ! asymmetry factor at each shortwave g-point
    real(jprb), intent(in), dimension(config%n_g_sw,nlev,istartcol:iendcol) &
         &  :: od, ssa, g

    ! Cloud and precipitation optical depth, single-scattering albedo and
    ! asymmetry factor in each shortwave band
    real(jprb), intent(in), dimension(config%n_bands_sw,nlev,istartcol:iendcol) &
         &  :: od_cloud, ssa_cloud, g_cloud

    ! Optical depth, single scattering albedo and asymmetry factor in
    ! each g-point of each cloudy region including gas, aerosol and
    ! clouds
    real(jprb), dimension(config%n_g_sw,2:nregions) &
         &  :: od_total, ssa_total, g_total

    ! Direct and diffuse surface albedos, and the incoming shortwave
    ! flux into a plane perpendicular to the incoming radiation at
    ! top-of-atmosphere in each of the shortwave g points
    real(jprb), intent(in), dimension(config%n_g_sw,istartcol:iendcol) &
         &  :: albedo_direct, albedo_diffuse, incoming_sw

    ! Output
    type(flux_type), intent(inout):: flux
    ! OpenACC block path only: flux and all associated output fields must
    ! already be mapped. Opt-in makes only device outputs current; default
    ! callers retain host outputs.
    logical, optional, intent(in) :: do_device_flux
    logical :: use_device_flux

    ! Local variables
    
    ! The area fractions of each region
    real(jprb) :: region_fracs(1:nregions,nlev,istartcol:iendcol)

    ! The scaling used for the optical depth in the cloudy regions
    real(jprb) :: od_scaling(2:nregions,nlev,istartcol:iendcol)

    ! Directional overlap matrices defined at all layer interfaces
    ! including top-of-atmosphere and the surface
    real(jprb), dimension(nregions,nregions,nlev+1, &
         &                istartcol:iendcol) :: u_matrix, v_matrix

    ! Diffuse reflection and transmission matrices in the cloudy
    ! regions of each layer
    real(jprb), dimension(config%n_g_sw, 2:nregions, nlev) &
         &  :: reflectance, transmittance

    ! Terms translating the direct flux entering the layer from above
    ! to the reflected radiation exiting upwards (ref_dir) and the
    ! scattered radiation exiting downwards (trans_dir_diff), along with the
    ! direct unscattered transmission matrix (trans_dir_dir).
    real(jprb), dimension(config%n_g_sw, 2:nregions, nlev) &
         &  :: ref_dir, trans_dir_diff, trans_dir_dir

    ! As above but for the clear regions; clear and cloudy layers are
    ! separated out so that calc_ref_trans_sw can be called on the
    ! entire clear-sky atmosphere at once
    real(jprb), dimension(config%n_g_sw, nlev) &
    	 &  :: reflectance_clear, transmittance_clear, &
         &     ref_dir_clear, trans_dir_diff_clear, trans_dir_dir_clear

    ! Total albedo of the atmosphere/surface just above a layer
    ! interface with respect to downwelling diffuse and direct
    ! (respectively) radiation at that interface, where level index =
    ! 1 corresponds to the top-of-atmosphere
    real(jprb), dimension(config%n_g_sw, nregions, nlev+1) &
         &  :: total_albedo, total_albedo_direct

    ! ...equivalent values for clear-skies
    real(jprb), dimension(config%n_g_sw, nlev+1) &
         &  :: total_albedo_clear, total_albedo_clear_direct

    ! Total albedo of the atmosphere just below a layer interface
    real(jprb), dimension(config%n_g_sw, nregions) &
         &  :: total_albedo_below, total_albedo_below_direct

    ! Direct downwelling flux below and above an interface between
    ! layers into a plane perpendicular to the direction of the sun
    real(jprb), dimension(config%n_g_sw, nregions) :: direct_dn
    ! Diffuse equivalents
    real(jprb), dimension(config%n_g_sw, nregions) :: flux_dn, flux_up

    ! ...clear-sky equivalent (no distinction between "above/below")
    real(jprb), dimension(config%n_g_sw) &
          &  :: direct_dn_clear, flux_dn_clear, flux_up_clear
#ifdef _OPENACC
    ! One-column profiles bound staging memory independently of NPROMA.
    real(jprb) :: acc_dn(config%n_g_sw,3,nlev),acc_up(config%n_g_sw,3,nlev)
    real(jprb) :: acc_direct(config%n_g_sw,3,nlev)
    real(jprb) :: acc_dnc(config%n_g_sw,nlev),acc_upc(config%n_g_sw,nlev)
    real(jprb) :: acc_directc(config%n_g_sw,nlev)
#endif

    ! Clear-sky equivalent, but actually its reciprocal to replace
    ! some divisions by multiplications
    real(jprb), dimension(config%n_g_sw, nregions) :: inv_denom

    ! Identify clear-sky layers, with pseudo layers for outer space
    ! and below the ground, both treated as single-region clear skies
    logical :: is_clear_sky_layer(0:nlev+1)

    ! Scattering optical depth of gas+aerosol and of cloud
    real(jprb) :: scat_od, scat_od_cloud

    ! Temporaries to speed up summations
    real(jprb) :: sum_dn_diff, sum_dn_dir, sum_up

    ! Local cosine of solar zenith angle
    real(jprb) :: mu0

    integer :: jcol, jlev, jg, jreg, iband, jreg2, ng

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_tripleclouds_sw:solver_tripleclouds_sw',0,hook_handle)

    ! --------------------------------------------------------
    ! Section 1: Prepare general variables and arrays
    ! --------------------------------------------------------
    ! Copy array dimensions to local variables for convenience
    ng   = config%n_g_sw

    ! Compute the wavelength-independent region fractions and
    ! optical-depth scalings
#if defined(_OPENACC)
    ECRAD_PROFILE_START("tc/sw/regions_overlap")
    !$ACC DATA COPYIN(cloud%fraction, cloud%fractional_std, cloud%overlap_param, flux%cloud_cover_sw) &
    !$ACC      CREATE(region_fracs, od_scaling, u_matrix, v_matrix)
    call calc_tripleclouds_regions_acc(nlev,istartcol,iendcol, &
         &  config%i_cloud_pdf_shape == IPdfShapeGamma, &
         &  cloud%fraction, cloud%fractional_std, region_fracs, &
         &  od_scaling, config%cloud_fraction_threshold)
    call calc_tripleclouds_overlap_acc(nlev,istartcol,iendcol,region_fracs,cloud%overlap_param, &
         &  u_matrix,v_matrix,config%cloud_inhom_decorr_scaling,config%cloud_fraction_threshold, &
         &  config%use_beta_overlap,flux%cloud_cover_sw)
    !$ACC UPDATE HOST(flux%cloud_cover_sw) ASYNC(1)
    !$ACC WAIT(1)
    ECRAD_PROFILE_END
    use_device_flux=.false.
    if (present(do_device_flux)) use_device_flux=do_device_flux
    call solver_tripleclouds_sw_block_acc(nlev,istartcol,iendcol,config,single_level%cos_sza,cloud%fraction, &
         & od,ssa,g,od_cloud,ssa_cloud,g_cloud,od_scaling,region_fracs,v_matrix, &
         & albedo_direct,albedo_diffuse,incoming_sw,flux,use_device_flux)
    !$ACC END DATA
    if (lhook) call dr_hook('radiation_tripleclouds_sw:solver_tripleclouds_sw',1,hook_handle)
    return
#elif defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW)
    ! Device-flux callers own current mappings for input and output fields.
    ! Host-output callers keep their previous host-current input contract.
    use_device_flux=.false.
    if (present(do_device_flux)) use_device_flux=do_device_flux
    ECRAD_PROFILE_START("tc/sw/regions_overlap")
    !$omp target data map(to:cloud%fraction,cloud%fractional_std,cloud%overlap_param,single_level%cos_sza, &
    !$omp& od,ssa,g,od_cloud,ssa_cloud,g_cloud,albedo_direct,albedo_diffuse,incoming_sw) &
    !$omp& map(alloc:flux%cloud_cover_sw) &
    !$omp& map(alloc:region_fracs,od_scaling,u_matrix,v_matrix)
    if (.not. use_device_flux) then
      !$omp target update to(cloud%fraction,cloud%fractional_std,cloud%overlap_param,single_level%cos_sza, &
      !$omp& od,ssa,g,od_cloud,ssa_cloud,g_cloud,albedo_direct,albedo_diffuse,incoming_sw)
    end if
    call calc_tripleclouds_regions_acc(nlev,istartcol,iendcol, &
         &  config%i_cloud_pdf_shape == IPdfShapeGamma, &
         &  cloud%fraction,cloud%fractional_std,region_fracs, &
         &  od_scaling,config%cloud_fraction_threshold)
    call calc_tripleclouds_overlap_acc(nlev,istartcol,iendcol,region_fracs,cloud%overlap_param, &
         &  u_matrix,v_matrix,config%cloud_inhom_decorr_scaling,config%cloud_fraction_threshold, &
         &  config%use_beta_overlap,flux%cloud_cover_sw)
    if (.not. use_device_flux) then
      !$omp target update from(flux%cloud_cover_sw(istartcol:iendcol))
    end if
    ECRAD_PROFILE_END
    call solver_tripleclouds_sw_block_omp(nlev,istartcol,iendcol,config,single_level%cos_sza,cloud%fraction, &
         & od,ssa,g,od_cloud,ssa_cloud,g_cloud,od_scaling,region_fracs,v_matrix, &
         & albedo_direct,albedo_diffuse,incoming_sw,flux,use_device_flux)
    !$omp end target data
    if (lhook) call dr_hook('radiation_tripleclouds_sw:solver_tripleclouds_sw',1,hook_handle)
    return
#else
    call calc_region_properties(nlev,nregions,istartcol,iendcol, &
         &  config%i_cloud_pdf_shape == IPdfShapeGamma, &
         &  cloud%fraction, cloud%fractional_std, region_fracs, &
         &  od_scaling, config%cloud_fraction_threshold)
    call calc_overlap_matrices(nlev,nregions,istartcol,iendcol, &
         &  region_fracs, cloud%overlap_param, &
         &  u_matrix, v_matrix, &
         &  decorrelation_scaling=config%cloud_inhom_decorr_scaling, &
         &  cloud_fraction_threshold=config%cloud_fraction_threshold, &
         &  use_beta_overlap=config%use_beta_overlap, &
         &  cloud_cover=flux%cloud_cover_sw)
#endif

    ! Main loop over columns
    do jcol = istartcol, iendcol
      ! --------------------------------------------------------
      ! Section 2: Prepare column-specific variables and arrays
      ! --------------------------------------------------------

      ! Copy local cosine of the solar zenith angle
      mu0 = single_level%cos_sza(jcol)

      ! Skip profile if sun is too low in the sky
      if (mu0 < 1.0e-10_jprb) then
        flux%sw_dn(jcol,:) = 0.0_jprb
        flux%sw_up(jcol,:) = 0.0_jprb
        if (associated(flux%sw_dn_direct)) then
          flux%sw_dn_direct(jcol,:) = 0.0_jprb
        end if
        if (config%do_clear) then
          flux%sw_dn_clear(jcol,:) = 0.0_jprb
          flux%sw_up_clear(jcol,:) = 0.0_jprb
          if (associated(flux%sw_dn_direct_clear)) then
            flux%sw_dn_direct_clear(jcol,:) = 0.0_jprb
          end if
        end if

        if (config%do_save_spectral_flux) then
          flux%sw_dn_band(:,jcol,:) = 0.0_jprb
          flux%sw_up_band(:,jcol,:) = 0.0_jprb
          if (associated(flux%sw_dn_direct_band)) then
            flux%sw_dn_direct_band(:,jcol,:) = 0.0_jprb
          end if
          if (config%do_clear) then
            flux%sw_dn_clear_band(:,jcol,:) = 0.0_jprb
            flux%sw_up_clear_band(:,jcol,:) = 0.0_jprb
            if (associated(flux%sw_dn_direct_clear_band)) then
              flux%sw_dn_direct_clear_band(:,jcol,:) = 0.0_jprb
            end if
          end if
        end if

        flux%sw_dn_diffuse_surf_g(:,jcol) = 0.0_jprb
        flux%sw_dn_direct_surf_g(:,jcol)  = 0.0_jprb
        if (config%do_clear) then
          flux%sw_dn_diffuse_surf_clear_g(:,jcol) = 0.0_jprb
          flux%sw_dn_direct_surf_clear_g(:,jcol)  = 0.0_jprb
        end if

        cycle
      end if ! sun is below the horizon

      ! At this point mu0 >= 1.0e-10

      ! Define which layers contain cloud; assume that
      ! cloud%crop_cloud_fraction has already been called
      is_clear_sky_layer = .true.
      do jlev = 1,nlev
        if (cloud%fraction(jcol,jlev) > 0.0_jprb) then
          is_clear_sky_layer(jlev) = .false.
        end if
      end do

      ! --------------------------------------------------------
      ! Section 3: Loop over layers to compute reflectance and transmittance
      ! --------------------------------------------------------
      ! In this section the reflectance, transmittance and sources
      ! are computed for each layer

      ! Clear-sky quantities for all layers at once
#ifdef _OPENACC
      ! Single precision can differ from the host near the direct-beam
      ! two-stream singularity; see SHORTWAVE_STABILITY_TODO.md.
      !$ACC DATA COPYIN(od(:,:,jcol),ssa(:,:,jcol),g(:,:,jcol)) &
      !$ACC      CREATE(reflectance_clear,transmittance_clear,ref_dir_clear, &
      !$ACC             trans_dir_diff_clear,trans_dir_dir_clear)
      call tripleclouds_clear_optics_sw_acc(ng,nlev,mu0,od(:,:,jcol),ssa(:,:,jcol),g(:,:,jcol), &
           & reflectance_clear,transmittance_clear,ref_dir_clear,trans_dir_diff_clear,trans_dir_dir_clear)
      !$ACC UPDATE HOST(reflectance_clear,transmittance_clear,ref_dir_clear, &
      !$ACC             trans_dir_diff_clear,trans_dir_dir_clear) ASYNC(1)
      !$ACC WAIT(1)
      !$ACC END DATA
#else
      call calc_ref_trans_sw(ng*nlev, &
          &  mu0, od(:,:,jcol), ssa(:,:,jcol), g(:,:,jcol), &
          &  reflectance_clear, transmittance_clear, &
          &  ref_dir_clear, trans_dir_diff_clear, &
          &  trans_dir_dir_clear)
#endif

      ! Cloudy layers
#ifdef _OPENACC
      call tripleclouds_cloudy_column_sw_acc(ng,config%n_bands_sw,nlev,mu0, &
           & config%i_band_from_reordered_g_sw,is_clear_sky_layer,od(:,:,jcol),ssa(:,:,jcol),g(:,:,jcol), &
           & od_cloud(:,:,jcol),ssa_cloud(:,:,jcol),g_cloud(:,:,jcol),od_scaling(2:3,:,jcol), &
           & config%do_sw_delta_scaling_with_gases,reflectance,transmittance,ref_dir, &
           & trans_dir_diff,trans_dir_dir)
#else
      do jlev = 1,nlev ! Start at top-of-atmosphere
        if (.not. is_clear_sky_layer(jlev)) then
          do jreg = 2,nregions
            do jg = 1,ng
              ! Mapping from g-point to band
              iband = config%i_band_from_reordered_g_sw(jg)
              scat_od = od(jg,jlev,jcol)*ssa(jg,jlev,jcol)
              scat_od_cloud = od_cloud(iband,jlev,jcol) &
                   &  * ssa_cloud(iband,jlev,jcol) * od_scaling(jreg,jlev,jcol)
              ! Add scaled cloud optical depth to clear-sky value
              od_total(jg,jreg) = od(jg,jlev,jcol) &
                   &  + od_cloud(iband,jlev,jcol)*od_scaling(jreg,jlev,jcol)
              ! Compute single-scattering albedo and asymmetry
              ! factor of gas-cloud combination
              ssa_total(jg,jreg) = (scat_od+scat_od_cloud) &
                   &  / od_total(jg,jreg)
              g_total(jg,jreg) = (scat_od*g(jg,jlev,jcol) &
                   &         + scat_od_cloud * g_cloud(iband,jlev,jcol)) &
                   &      / (scat_od + scat_od_cloud)
            end do
          end do

          if (config%do_sw_delta_scaling_with_gases) then
            ! Apply delta-Eddington scaling to the aerosol-gas(-cloud)
            ! mixture
            call delta_eddington(od_total, ssa_total, g_total)
          end if
          ! Both cloudy regions at once
          call calc_ref_trans_sw(ng*(nregions-1), &
               &  mu0, od_total, ssa_total, g_total, &
               &  reflectance(:,:,jlev), transmittance(:,:,jlev), &
               &  ref_dir(:,:,jlev), trans_dir_diff(:,:,jlev), &
               &  trans_dir_dir(:,:,jlev))
        end if
      end do
#endif

      ! --------------------------------------------------------
      ! Section 4: Compute total albedos
      ! --------------------------------------------------------

      total_albedo(:,:,:) = 0.0_jprb
      total_albedo_direct(:,:,:) = 0.0_jprb

      ! Copy surface albedos in clear-sky region
      do jg = 1,ng
        total_albedo(jg,1,nlev+1) = albedo_diffuse(jg,jcol)
        total_albedo_direct(jg,1,nlev+1) &
             &  = mu0 * albedo_direct(jg,jcol)
      end do

      ! If there is cloud in the lowest layer then we need the albedos
      ! underneath
      if (.not. is_clear_sky_layer(nlev)) then
        do jreg = 2,nregions
          total_albedo(:,jreg,nlev+1)        = total_albedo(:,1,nlev+1)
          total_albedo_direct(:,jreg,nlev+1) = total_albedo_direct(:,1,nlev+1)
        end do
      end if

      if (config%do_clear) then
        total_albedo_clear(:,nlev+1)        = total_albedo(:,1,nlev+1)
        total_albedo_clear_direct(:,nlev+1) = total_albedo_direct(:,1,nlev+1)
#ifdef _OPENACC
        call tripleclouds_clear_adding_sw_acc(ng,nlev,reflectance_clear,transmittance_clear, &
             & ref_dir_clear,trans_dir_diff_clear,trans_dir_dir_clear, &
             & total_albedo_clear,total_albedo_clear_direct)
#endif
      end if

      ! Work up from the surface computing the total albedo of the
      ! atmosphere below that point using the adding method
#ifdef _OPENACC
      call tripleclouds_adding_sw_acc(ng,nlev,is_clear_sky_layer,v_matrix(:,:,:,jcol), &
           & reflectance_clear,transmittance_clear,ref_dir_clear,trans_dir_diff_clear,trans_dir_dir_clear, &
           & reflectance,transmittance,ref_dir,trans_dir_diff,trans_dir_dir,total_albedo,total_albedo_direct)
#else
      do jlev = nlev,1,-1

        total_albedo_below        = 0.0_jprb
        total_albedo_below_direct = 0.0_jprb

#ifndef _OPENACC
        if (config%do_clear) then
          ! For clear-skies there is no need to consider "above" and
          ! "below" quantities since with no cloud overlap to worry
          ! about, these are the same
          do jg = 1,ng
            inv_denom(jg,1) = 1.0_jprb &
                 &  / (1.0_jprb - total_albedo_clear(jg,jlev+1)*reflectance_clear(jg,jlev))
            total_albedo_clear(jg,jlev) = reflectance_clear(jg,jlev) &
                 &  + transmittance_clear(jg,jlev) * transmittance_clear(jg,jlev) &
                 &  * total_albedo_clear(jg,jlev+1) * inv_denom(jg,1)
  
            total_albedo_clear_direct(jg,jlev) = ref_dir_clear(jg,jlev) &
                 &  + (trans_dir_dir_clear(jg,jlev)*total_albedo_clear_direct(jg,jlev+1) &
                 &     +trans_dir_diff_clear(jg,jlev)*total_albedo_clear(jg,jlev+1)) &
                 &  * transmittance_clear(jg,jlev) * inv_denom(jg,1)
          end do
        end if
#endif

        ! All-sky fluxes: first the clear region
        do jg = 1,ng
          inv_denom(jg,1) = 1.0_jprb &
               &  / (1.0_jprb - total_albedo(jg,1,jlev+1)*reflectance_clear(jg,jlev))
          total_albedo_below(jg,1) = reflectance_clear(jg,jlev) &
               &  + transmittance_clear(jg,jlev)  * transmittance_clear(jg,jlev) &
               &  * total_albedo(jg,1,jlev+1) * inv_denom(jg,1)
          total_albedo_below_direct(jg,1) = ref_dir_clear(jg,jlev) &
               &  + (trans_dir_dir_clear(jg,jlev)*total_albedo_direct(jg,1,jlev+1) &
               &     +trans_dir_diff_clear(jg,jlev)*total_albedo(jg,1,jlev+1)) &
               &  * transmittance_clear(jg,jlev) * inv_denom(jg,1)
        end do

        ! Then the cloudy regions if any cloud is present in this layer
        if (.not. is_clear_sky_layer(jlev)) then
          do jreg = 2,nregions
            do jg = 1,ng
              inv_denom(jg,jreg) = 1.0_jprb / (1.0_jprb &
                   &  - total_albedo(jg,jreg,jlev+1)*reflectance(jg,jreg,jlev))
              total_albedo_below(jg,jreg) = reflectance(jg,jreg,jlev) &
                   &  + transmittance(jg,jreg,jlev)  * transmittance(jg,jreg,jlev) &
                   &  * total_albedo(jg,jreg,jlev+1) * inv_denom(jg,jreg)
              total_albedo_below_direct(jg,jreg) = ref_dir(jg,jreg,jlev) &
                   &  + (trans_dir_dir(jg,jreg,jlev)*total_albedo_direct(jg,jreg,jlev+1) &
                   &     +trans_dir_diff(jg,jreg,jlev)*total_albedo(jg,jreg,jlev+1)) &
                   &  * transmittance(jg,jreg,jlev) * inv_denom(jg,jreg)
            end do
          end do
        end if

        ! Account for cloud overlap when converting albedo below a
        ! layer interface to the equivalent values just above
        if (is_clear_sky_layer(jlev) .and. is_clear_sky_layer(jlev-1)) then
          total_albedo(:,:,jlev)        = total_albedo_below(:,:)
          total_albedo_direct(:,:,jlev) = total_albedo_below_direct(:,:)
        else
          ! Use overlap matrix and exclude "anomalous" horizontal
          ! transport described by Shonk & Hogan (2008).  Therefore,
          ! the operation we perform is essentially diag(total_albedo)
          ! = matmul(transpose(v_matrix)), diag(total_albedo_below)).
          do jreg = 1,nregions
            do jreg2 = 1,nregions
              total_albedo(:,jreg,jlev) &
                   &  = total_albedo(:,jreg,jlev) &
                   &  + total_albedo_below(:,jreg2) &
                   &  * v_matrix(jreg2,jreg,jlev,jcol)
              total_albedo_direct(:,jreg,jlev) &
                   &  = total_albedo_direct(:,jreg,jlev) &
                   &  + total_albedo_below_direct(:,jreg2) &
                   &  * v_matrix(jreg2,jreg,jlev,jcol)
            end do
          end do

        end if

      end do ! Reverse loop over levels
#endif

      ! --------------------------------------------------------
      ! Section 5: Compute fluxes
      ! --------------------------------------------------------

      ! Top-of-atmosphere fluxes into the regions of the top-most
      ! layer, zero since we assume no diffuse downwelling
      flux_dn = 0.0_jprb
      ! Direct downwelling flux (into a plane perpendicular to the
      ! sun) entering the top of each region in the top-most layer
      do jreg = 1,nregions
        direct_dn(:,jreg) = incoming_sw(:,jcol)*region_fracs(jreg,1,jcol)
      end do
      flux_up = direct_dn*total_albedo_direct(:,:,1)
      
      if (config%do_clear) then
        flux_dn_clear = 0.0_jprb
        direct_dn_clear(:) = incoming_sw(:,jcol)
        flux_up_clear = direct_dn_clear*total_albedo_clear_direct(:,1)
      end if

      ! Store TOA spectral fluxes
      flux%sw_up_toa_g(:,jcol) = sum(flux_up,2)
      flux%sw_dn_toa_g(:,jcol) = incoming_sw(:,jcol)*mu0
      if (config%do_clear) then
        flux%sw_up_toa_clear_g(:,jcol) = flux_up_clear
      end if
      
      ! Store the TOA broadband fluxes, noting that there is no
      ! diffuse downwelling at TOA. The intrinsic "sum" command has
      ! been found to be very slow; better performance is found on
      ! x86-64 architecture with explicit loops and the "omp simd
      ! reduction" directive.
      sum_up     = 0.0_jprb
      sum_dn_dir = 0.0_jprb
      do jreg = 1,nregions
        !$omp simd reduction(+:sum_up, sum_dn_dir)
        do jg = 1,ng
          sum_up     = sum_up     + flux_up(jg,jreg)
          sum_dn_dir = sum_dn_dir + direct_dn(jg,jreg)
        end do
      end do
      flux%sw_up(jcol,1) = sum_up
      flux%sw_dn(jcol,1) = mu0 * sum_dn_dir
      if (associated(flux%sw_dn_direct)) then
        flux%sw_dn_direct(jcol,1) = flux%sw_dn(jcol,1)
      end if
      if (config%do_clear) then
        sum_up     = 0.0_jprb
        sum_dn_dir = 0.0_jprb
        !$omp simd reduction(+:sum_up, sum_dn_dir)
        do jg = 1,ng
          sum_up     = sum_up     + flux_up_clear(jg)
          sum_dn_dir = sum_dn_dir + direct_dn_clear(jg)
        end do
        flux%sw_up_clear(jcol,1) = sum_up
        flux%sw_dn_clear(jcol,1) = mu0 * sum_dn_dir
        if (associated(flux%sw_dn_direct_clear)) then
          flux%sw_dn_direct_clear(jcol,1) = flux%sw_dn_clear(jcol,1)
        end if
      end if

      ! Save the spectral fluxes if required; some redundancy here as
      ! the TOA downwelling flux is the same in clear and cloudy skies
      if (config%do_save_spectral_flux) then
        call indexed_sum(sum(flux_up,2), &
             &           config%i_spec_from_reordered_g_sw, &
             &           flux%sw_up_band(:,jcol,1))
        call indexed_sum(sum(direct_dn,2), &
             &           config%i_spec_from_reordered_g_sw, &
             &           flux%sw_dn_band(:,jcol,1))
        flux%sw_dn_band(:,jcol,1) = mu0 * flux%sw_dn_band(:,jcol,1)
        if (associated(flux%sw_dn_direct_band)) then
          flux%sw_dn_direct_band(:,jcol,1) = flux%sw_dn_band(:,jcol,1)
        end if
        call add_indexed_sum(sum(flux_dn,2), &
             &           config%i_spec_from_reordered_g_sw, &
             &           flux%sw_dn_band(:,jcol,1))
        if (config%do_clear) then
          call indexed_sum(flux_up_clear, &
               &           config%i_spec_from_reordered_g_sw, &
               &           flux%sw_up_clear_band(:,jcol,1))
          call indexed_sum(direct_dn_clear, &
               &           config%i_spec_from_reordered_g_sw, &
               &           flux%sw_dn_clear_band(:,jcol,1))
          flux%sw_dn_clear_band(:,jcol,1) &
               &  = mu0 * flux%sw_dn_clear_band(:,jcol,1)
          if (associated(flux%sw_dn_direct_clear_band)) then
            flux%sw_dn_direct_clear_band(:,jcol,1) &
                 &  = flux%sw_dn_clear_band(:,jcol,1)
          end if
          call add_indexed_sum(flux_dn_clear, &
               &           config%i_spec_from_reordered_g_sw, &
               &           flux%sw_dn_clear_band(:,jcol,1))
        end if
      end if

#ifdef _OPENACC
      call tripleclouds_down_column_sw_acc(ng,nlev,is_clear_sky_layer,config%do_clear,v_matrix(:,:,:,jcol), &
           & reflectance_clear,transmittance_clear,trans_dir_diff_clear,trans_dir_dir_clear, &
           & reflectance,transmittance,trans_dir_diff,trans_dir_dir,total_albedo,total_albedo_direct, &
           & total_albedo_clear,total_albedo_clear_direct,flux_dn,direct_dn,flux_dn_clear,direct_dn_clear, &
           & acc_dn,acc_up,acc_direct,acc_dnc,acc_upc,acc_directc)
#endif
      ! Final loop back down through the atmosphere to compute fluxes
      do jlev = 1,nlev
#ifdef _OPENACC
        flux_dn=acc_dn(:,:,jlev)
        flux_up=acc_up(:,:,jlev)
        direct_dn=acc_direct(:,:,jlev)
        if (config%do_clear) then
          flux_dn_clear=acc_dnc(:,jlev)
          flux_up_clear=acc_upc(:,jlev)
          direct_dn_clear=acc_directc(:,jlev)
        end if
#else
        if (config%do_clear) then
          do jg = 1,ng
            flux_dn_clear(jg) = (transmittance_clear(jg,jlev)*flux_dn_clear(jg) + direct_dn_clear(jg) &
               &  * (trans_dir_dir_clear(jg,jlev)*total_albedo_clear_direct(jg,jlev+1)*reflectance_clear(jg,jlev) &
               &     + trans_dir_diff_clear(jg,jlev) )) &
               &  / (1.0_jprb - reflectance_clear(jg,jlev)*total_albedo_clear(jg,jlev+1))
            direct_dn_clear(jg) = trans_dir_dir_clear(jg,jlev)*direct_dn_clear(jg)
            flux_up_clear(jg) = direct_dn_clear(jg)*total_albedo_clear_direct(jg,jlev+1) &
               &        +   flux_dn_clear(jg)*total_albedo_clear(jg,jlev+1)
          end do
        end if

        ! All-sky fluxes: first the clear region...
        do jg = 1,ng
          flux_dn(jg,1) = (transmittance_clear(jg,jlev)*flux_dn(jg,1) + direct_dn(jg,1) &
               &  * (trans_dir_dir_clear(jg,jlev)*total_albedo_direct(jg,1,jlev+1)*reflectance_clear(jg,jlev) &
               &     + trans_dir_diff_clear(jg,jlev) )) &
               &  / (1.0_jprb - reflectance_clear(jg,jlev)*total_albedo(jg,1,jlev+1))
          direct_dn(jg,1) = trans_dir_dir_clear(jg,jlev)*direct_dn(jg,1)
          flux_up(jg,1) = direct_dn(jg,1)*total_albedo_direct(jg,1,jlev+1) &
               &  +        flux_dn(jg,1)*total_albedo(jg,1,jlev+1)
        end do

        ! ...then the cloudy regions if there are any
        if (is_clear_sky_layer(jlev)) then
          flux_dn(:,2:nregions)  = 0.0_jprb
          flux_up(:,2:nregions)  = 0.0_jprb
          direct_dn(:,2:nregions)= 0.0_jprb
        else
          do jreg = 2,nregions
            do jg = 1,ng
              flux_dn(jg,jreg) = (transmittance(jg,jreg,jlev)*flux_dn(jg,jreg) + direct_dn(jg,jreg) &
                   &  * (trans_dir_dir(jg,jreg,jlev)*total_albedo_direct(jg,jreg,jlev+1)*reflectance(jg,jreg,jlev) &
                   &     + trans_dir_diff(jg,jreg,jlev) )) &
                   &  / (1.0_jprb - reflectance(jg,jreg,jlev)*total_albedo(jg,jreg,jlev+1))
              direct_dn(jg,jreg) = trans_dir_dir(jg,jreg,jlev)*direct_dn(jg,jreg)
              flux_up(jg,jreg) = direct_dn(jg,jreg)*total_albedo_direct(jg,jreg,jlev+1) &
                   &  +   flux_dn(jg,jreg)*total_albedo(jg,jreg,jlev+1)
            end do
          end do
        end if

        if (.not. (is_clear_sky_layer(jlev) &
             &    .and. is_clear_sky_layer(jlev+1))) then
          ! Account for overlap rules in translating fluxes just above
          ! a layer interface to the values just below
          flux_dn = singlemat_x_vec(ng,ng,nregions, &
               &  v_matrix(:,:,jlev+1,jcol), flux_dn)
          direct_dn = singlemat_x_vec(ng,ng,nregions, &
               &  v_matrix(:,:,jlev+1,jcol), direct_dn)
        end if ! Otherwise the fluxes in each region are the same so
                ! nothing to do
#endif

        ! Store the broadband fluxes. The intrinsic "sum" command has
        ! been found to be very slow; better performance is found on
        ! x86-64 architecture with explicit loops and the "omp simd
        ! reduction" directive.
        sum_up      = 0.0_jprb
        sum_dn_dir  = 0.0_jprb
        sum_dn_diff = 0.0_jprb
        do jreg = 1,nregions
          !$omp simd reduction(+:sum_up, sum_dn_diff, sum_dn_dir)
          do jg = 1,ng
            sum_up      = sum_up      + flux_up(jg,jreg)
            sum_dn_diff = sum_dn_diff + flux_dn(jg,jreg)
            sum_dn_dir  = sum_dn_dir  + direct_dn(jg,jreg)
          end do
        end do
        flux%sw_up(jcol,jlev+1) = sum_up
        flux%sw_dn(jcol,jlev+1) = mu0 * sum_dn_dir + sum_dn_diff
        if (associated(flux%sw_dn_direct)) then
          flux%sw_dn_direct(jcol,jlev+1) = mu0 * sum_dn_dir
        end if
        if (config%do_clear) then
          sum_up      = 0.0_jprb
          sum_dn_dir  = 0.0_jprb
          sum_dn_diff = 0.0_jprb
          !$omp simd reduction(+:sum_up, sum_dn_diff, sum_dn_dir)
          do jg = 1,ng
            sum_up      = sum_up      + flux_up_clear(jg)
            sum_dn_diff = sum_dn_diff + flux_dn_clear(jg)
            sum_dn_dir  = sum_dn_dir  + direct_dn_clear(jg)
          end do
          flux%sw_up_clear(jcol,jlev+1) = sum_up
          flux%sw_dn_clear(jcol,jlev+1) = mu0 * sum_dn_dir + sum_dn_diff
          if (associated(flux%sw_dn_direct_clear)) then
            flux%sw_dn_direct_clear(jcol,jlev+1) = mu0 * sum_dn_dir
          end if
        end if

        ! Save the spectral fluxes if required
        if (config%do_save_spectral_flux) then
          call indexed_sum(sum(flux_up,2), &
               &           config%i_spec_from_reordered_g_sw, &
               &           flux%sw_up_band(:,jcol,jlev+1))
          call indexed_sum(sum(direct_dn,2), &
               &           config%i_spec_from_reordered_g_sw, &
               &           flux%sw_dn_band(:,jcol,jlev+1))
          flux%sw_dn_band(:,jcol,jlev+1) = &
               &  mu0 * flux%sw_dn_band(:,jcol,jlev+1)
          if (associated(flux%sw_dn_direct_band)) then
            flux%sw_dn_direct_band(:,jcol,jlev+1) &
                 &  = flux%sw_dn_band(:,jcol,jlev+1)
          end if
          call add_indexed_sum(sum(flux_dn,2), &
               &           config%i_spec_from_reordered_g_sw, &
               &           flux%sw_dn_band(:,jcol,jlev+1))
          if (config%do_clear) then
            call indexed_sum(flux_up_clear, &
                 &           config%i_spec_from_reordered_g_sw, &
                 &           flux%sw_up_clear_band(:,jcol,jlev+1))
            call indexed_sum(direct_dn_clear, &
                 &           config%i_spec_from_reordered_g_sw, &
                 &           flux%sw_dn_clear_band(:,jcol,jlev+1))
            flux%sw_dn_clear_band(:,jcol,jlev+1) = &
                 &  mu0 * flux%sw_dn_clear_band(:,jcol,jlev+1)
            if (associated(flux%sw_dn_direct_clear_band)) then
              flux%sw_dn_direct_clear_band(:,jcol,jlev+1) &
                   &  = flux%sw_dn_clear_band(:,jcol,jlev+1)
            end if
            call add_indexed_sum(flux_dn_clear, &
                 &           config%i_spec_from_reordered_g_sw, &
                 &           flux%sw_dn_clear_band(:,jcol,jlev+1))
          end if
        end if
      end do ! Final loop over levels
      
      ! Store surface spectral fluxes, if required (after the end of
      ! the final loop over levels, the current values of these arrays
      ! will be the surface values)
      flux%sw_dn_diffuse_surf_g(:,jcol) = sum(flux_dn,2)
      flux%sw_dn_direct_surf_g(:,jcol)  = mu0 * sum(direct_dn,2)
      if (config%do_clear) then
        flux%sw_dn_diffuse_surf_clear_g(:,jcol) = flux_dn_clear
        flux%sw_dn_direct_surf_clear_g(:,jcol)  = mu0 * direct_dn_clear
      end if

    end do ! Loop over columns

    if (lhook) call dr_hook('radiation_tripleclouds_sw:solver_tripleclouds_sw',1,hook_handle)

  end subroutine solver_tripleclouds_sw

end module radiation_tripleclouds_sw
