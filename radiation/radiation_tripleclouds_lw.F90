! radiation_tripleclouds_lw.F90 - Longwave "Tripleclouds" solver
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
!   2017-04-28  R. Hogan  Receive emission/albedo rather than planck/emissivity
!   2017-04-22  R. Hogan  Store surface fluxes at all g-points
!   2017-10-23  R. Hogan  Renamed single-character variables
!   2018-10-08  R. Hogan  Call calc_region_properties
!   2020-09-18  R. Hogan  Replaced some array expressions with loops
!   2020-09-19  R. Hogan  Implement the cloud-only-scattering optimization

#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC) && !defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK)
#define ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK
#endif
#include "radiation_component_ranges.h"
module radiation_tripleclouds_lw
#ifdef HAVE_NVTX
  use nvtx, only : nvtxStartRange,nvtxEndRange
#endif

  public
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
  private :: pack_tc_profiles,pack_tc_edges,pack_tc_spectral,pack_tc_derivative
  private :: tc_spectral_indices,tc_transpose_profiles,tc_transpose_direct
  private :: pack_tc_profile_pair,pack_tc_profile,pack_tc_edge_pair,pack_tc_edge,pack_tc_band_pair,pack_tc_band
#endif
#ifdef HAVE_NVTX
  private :: nvtxStartRange,nvtxEndRange
#endif

contains
#include "radiation_tripleclouds_lw_block.h"
  ! Small routine for scaling cloud optical depth in the cloudy
  ! regions
#include "radiation_optical_depth_scaling.h"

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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(2) &
    !$omp& map(present, alloc:od,planck_hl,emission,albedo,trans,source_up,source_dn,flux_up,flux_dn) &
    !$omp& private(jlev)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(4) &
    !$omp& map(present, alloc:band,od,od_cloud,od_scaling,region_fracs,planck_hl,trans,source_up,source_dn) &
    !$omp& private(od_total)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(2) &
    !$omp& map(present, alloc:cloud_top,clear_layer,region_fracs,u_matrix,v_matrix,reflectance, &
    !$omp& transmittance,source_up,source_dn,emission,albedo,total_albedo,total_source) &
    !$omp& private(below_albedo,below_source,inv_denom,nreg,jlev,jreg,jreg2)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp target teams distribute parallel do &
    !$omp& map(present, alloc:clear_layer,v_matrix,reflectance,transmittance,source_dn, &
    !$omp& total_albedo,total_source,flux_dn_top,flux_up,flux_dn) &
    !$omp& private(down,up,down_below,nreg,jlev,jreg,jreg2)
#endif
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
#if defined(OMPGPU) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
  end subroutine tripleclouds_sweep_down_lw_acc

  !---------------------------------------------------------------------
  ! This module contains just one subroutine, the longwave
  ! "Tripleclouds" solver in which cloud inhomogeneity is treated by
  ! dividing each model level into three regions, one clear and two
  ! cloudy (with differing optical depth). This approach was described
  ! by Shonk and Hogan (2008).
  subroutine solver_tripleclouds_lw(nlev,istartcol,iendcol, &
       &  config, cloud, & 
       &  od, ssa, g, od_cloud, ssa_cloud, g_cloud, planck_hl, &
       &  emission, albedo, &
       &  flux, do_device_flux)

    use parkind1, only           : jprb
    use yomhook,  only           : lhook, dr_hook, jphook

!    use radiation_io, only             : nulout
    use radiation_config, only         : config_type, IPdfShapeGamma
    use radiation_cloud, only          : cloud_type
    use radiation_regions, only        : calc_region_properties, calc_tripleclouds_regions_acc
    use radiation_overlap, only        : calc_overlap_matrices, calc_tripleclouds_overlap_acc
    use radiation_flux, only           : flux_type, indexed_sum
    use radiation_matrix, only         : singlemat_x_vec
    use radiation_two_stream, only     : calc_ref_trans_lw, &
         &                               calc_no_scattering_transmittance_lw
    use radiation_adding_ica_lw, only  : adding_ica_lw, calc_fluxes_no_scattering_lw
    use radiation_lw_derivatives, only : calc_lw_derivatives_region

    implicit none

    ! Inputs
    integer, intent(in) :: nlev               ! number of model levels
    integer, intent(in) :: istartcol, iendcol ! range of columns to process
    type(config_type),        intent(in) :: config
    type(cloud_type),         intent(in) :: cloud

    ! Gas and aerosol optical depth of each layer at each longwave
    ! g-point
    real(jprb), intent(in), dimension(config%n_g_lw,nlev,istartcol:iendcol) :: od

    ! Gas and aerosol single-scattering albedo and asymmetry factor,
    ! only if longwave scattering by aerosols is to be represented
    real(jprb), intent(in), &
         &  dimension(config%n_g_lw_if_scattering,nlev,istartcol:iendcol) :: ssa, g

    ! Cloud and precipitation optical depth of each layer in each
    ! longwave band
    real(jprb), intent(in) :: od_cloud(config%n_bands_lw,nlev,istartcol:iendcol)

    ! Cloud and precipitation single-scattering albedo and asymmetry
    ! factor, only if longwave scattering by clouds is to be
    ! represented
    real(jprb), intent(in), dimension(config%n_bands_lw_if_scattering, &
         &                            nlev,istartcol:iendcol) :: ssa_cloud, g_cloud

    ! Planck function (emitted flux from a black body) at half levels
    ! and at the surface at each longwave g-point
    real(jprb), intent(in), dimension(config%n_g_lw,nlev+1,istartcol:iendcol) :: planck_hl

    ! Emission (Planck*emissivity) and albedo (1-emissivity) at the
    ! surface at each longwave g-point
    real(jprb), intent(in), dimension(config%n_g_lw, istartcol:iendcol) :: emission, albedo

    ! Optical depth, single scattering albedo and asymmetry factor in
    ! each g-point including gas, aerosol and clouds
    real(jprb), dimension(config%n_g_lw) :: od_total, ssa_total, g_total

    ! Modified optical depth after Tripleclouds scaling to represent
    ! cloud inhomogeneity
    real(jprb), dimension(config%n_g_lw) :: od_cloud_new

    ! Output
    type(flux_type), intent(inout):: flux
    ! OpenACC non-aerosol-scattering block path only: flux and all associated
    ! output fields must already be mapped. Opt-in makes only device outputs
    ! current; default callers and the aerosol fallback retain host outputs.
    logical, optional, intent(in) :: do_device_flux
    logical :: use_device_flux

    ! Local constants
    integer, parameter :: nregions = 3

    ! In a clear-sky layer this will be 1, otherwise equal to nregions
    integer :: nreg

    ! Local variables
    
    ! The area fractions of each region
    real(jprb) :: region_fracs(1:nregions,nlev,istartcol:iendcol)

    ! The scaling used for the optical depth in the cloudy regions
    real(jprb) :: od_scaling(2:nregions,nlev,istartcol:iendcol)

    ! Directional overlap matrices defined at all layer interfaces
    ! including top-of-atmosphere and the surface
    real(jprb), dimension(nregions,nregions,nlev+1, &
         &                istartcol:iendcol) :: u_matrix, v_matrix

    ! Diffuse reflection and transmission matrices of each layer
    real(jprb), dimension(config%n_g_lw, nregions, nlev) :: reflectance, transmittance

    ! Emission by a layer into the upwelling or downwelling diffuse
    ! streams
    real(jprb), dimension(config%n_g_lw, nregions, nlev) &
         &  :: source_up, source_dn

    ! Clear-sky reflectance and transmittance
    real(jprb), dimension(config%n_g_lw, nlev) &
         &  :: ref_clear, trans_clear

    ! ...clear-sky equivalent
    real(jprb), dimension(config%n_g_lw, nlev) &
         &  :: source_up_clear, source_dn_clear

    ! Total albedo of the atmosphere/surface just above a layer
    ! interface with respect to downwelling diffuse radiation at that
    ! interface, where level index = 1 corresponds to the
    ! top-of-atmosphere
    real(jprb), dimension(config%n_g_lw, nregions, nlev+1) :: total_albedo

    ! Upwelling radiation just above a layer interface due to emission
    ! below that interface, where level index = 1 corresponds to the
    ! top-of-atmosphere
    real(jprb), dimension(config%n_g_lw, nregions, nlev+1) :: total_source

    ! Total albedo and source of the atmosphere just below a layer interface
    real(jprb), dimension(config%n_g_lw, nregions) &
         &  :: total_albedo_below, total_source_below

    ! Downwelling flux below and above an interface between
    ! layers into a plane perpendicular to the direction of the sun
    real(jprb), dimension(config%n_g_lw, nregions) &
         &  :: flux_dn, flux_dn_below, flux_up

    ! ...clear-sky equivalent (no distinction between "above/below")
    real(jprb), dimension(config%n_g_lw, nlev+1) &
         &  :: flux_dn_clear, flux_up_clear
#if defined(_OPENACC)
    ! Temporary bridge until the cloudy calculation also remains on device.
    real(jprb), allocatable :: acc_trans(:,:,:), acc_su(:,:,:), acc_sd(:,:,:)
    real(jprb), allocatable :: acc_up(:,:,:), acc_dn(:,:,:)
    real(jprb), allocatable :: acc_cloud_trans(:,:,:,:), acc_cloud_su(:,:,:,:), acc_cloud_sd(:,:,:,:)
    ! Bounded one-column cloud scattering staging, independent of block size.
    real(jprb), allocatable :: acc_scatter_od(:,:,:),acc_scatter_ssa(:,:,:),acc_scatter_g(:,:,:)
    real(jprb), allocatable :: acc_scatter_r(:,:,:),acc_scatter_t(:,:,:)
    real(jprb), allocatable :: acc_scatter_su(:,:,:),acc_scatter_sd(:,:,:)
    integer :: cloud_band(config%n_g_lw)
    integer :: acc_cloud_top(1)
    logical :: acc_clear_layer(0:nlev+1,1)
    real(jprb) :: acc_sweep_up(config%n_g_lw,3,nlev+1),acc_sweep_dn(config%n_g_lw,3,nlev+1)
#endif

    ! Clear-sky equivalent, but actually its reciprocal to replace
    ! some divisions by multiplications
    real(jprb), dimension(config%n_g_lw, nregions) :: inv_denom

    ! Identify clear-sky layers, with pseudo layers for outer space
    ! and below the ground, both treated as single-region clear skies
    logical :: is_clear_sky_layer(0:nlev+1)

    ! Temporaries to speed up summations
    real(jprb) :: sum_dn, sum_up
    
    ! Index of the highest cloudy layer
    integer :: i_cloud_top

    integer :: jcol, jlev, jg, jreg, jreg2, ng

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_tripleclouds_lw:solver_tripleclouds_lw',0,hook_handle)

    ! --------------------------------------------------------
    ! Section 1: Prepare general variables and arrays
    ! --------------------------------------------------------
    ! Copy array dimensions to local variables for convenience
    ng   = config%n_g_lw

    ! Compute the wavelength-independent region fractions and
    ! optical-depth scalings
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
    ! As in OpenACC, the block handles cloud but not aerosol scattering.
    use_device_flux=.false.
    if (present(do_device_flux)) use_device_flux=do_device_flux
    if (.not. config%do_lw_aerosol_scattering .and. nlev > 0 .and. istartcol <= iendcol &
#ifdef ECRAD_OMPGPU_ECCKD_TC
         & .and. use_device_flux &
#endif
         & ) then
      if (allocated(config%i_band_from_reordered_g_lw)) then
        if (size(config%i_band_from_reordered_g_lw) == ng) then
          !$omp target data map(to:cloud%fraction,cloud%fractional_std,cloud%overlap_param) &
          !$omp& map(alloc:flux%cloud_cover_lw,region_fracs,od_scaling,u_matrix,v_matrix)
          call calc_tripleclouds_regions_acc(nlev,istartcol,iendcol, &
               & config%i_cloud_pdf_shape == IPdfShapeGamma,cloud%fraction,cloud%fractional_std, &
               & region_fracs,od_scaling,config%cloud_fraction_threshold)
          call calc_tripleclouds_overlap_acc(nlev,istartcol,iendcol,region_fracs,cloud%overlap_param, &
               & u_matrix,v_matrix,config%cloud_inhom_decorr_scaling,config%cloud_fraction_threshold, &
               & config%use_beta_overlap,flux%cloud_cover_lw)
          if (.not. use_device_flux) then
            !$omp target update from(flux%cloud_cover_lw(istartcol:iendcol))
          end if
          call solver_tripleclouds_lw_block_acc(nlev,istartcol,iendcol,config,cloud%fraction,od,od_cloud, &
               & ssa_cloud,g_cloud,planck_hl,emission,albedo,region_fracs,od_scaling,u_matrix,v_matrix,flux,use_device_flux)
          !$omp end target data
          if (lhook) call dr_hook('radiation_tripleclouds_lw:solver_tripleclouds_lw',1,hook_handle)
          return
        end if
      end if
    end if
#endif
#if defined(_OPENACC)
    ECRAD_PROFILE_START("tc/lw/regions_overlap")
    !$ACC DATA COPYIN(cloud%fraction, cloud%fractional_std, cloud%overlap_param, flux%cloud_cover_lw) &
    !$ACC      CREATE(region_fracs, od_scaling, u_matrix, v_matrix)
    call calc_tripleclouds_regions_acc(nlev,istartcol,iendcol, &
         &  config%i_cloud_pdf_shape == IPdfShapeGamma, &
         &  cloud%fraction, cloud%fractional_std, region_fracs, &
         &  od_scaling, config%cloud_fraction_threshold)
    call calc_tripleclouds_overlap_acc(nlev,istartcol,iendcol,region_fracs,cloud%overlap_param, &
         &  u_matrix,v_matrix,config%cloud_inhom_decorr_scaling,config%cloud_fraction_threshold, &
         &  config%use_beta_overlap,flux%cloud_cover_lw)
    if (.not. config%do_lw_aerosol_scattering) then
      ! Retain region/overlap scratch through the complete block solve.
      ! The host flux bridge still needs the updated scalar cloud cover.
      !$ACC UPDATE HOST(flux%cloud_cover_lw) ASYNC(1)
      !$ACC WAIT(1)
      ECRAD_PROFILE_END
      use_device_flux=.false.
      if (present(do_device_flux)) use_device_flux=do_device_flux
      call solver_tripleclouds_lw_block_acc(nlev,istartcol,iendcol,config,cloud%fraction,od,od_cloud, &
           & ssa_cloud,g_cloud,planck_hl,emission,albedo,region_fracs,od_scaling,u_matrix,v_matrix,flux,use_device_flux)
    else
      !$ACC UPDATE HOST(region_fracs, od_scaling, u_matrix, v_matrix, flux%cloud_cover_lw) ASYNC(1)
      !$ACC WAIT(1)
      ECRAD_PROFILE_END
    end if
    !$ACC END DATA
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
         &  cloud_cover=flux%cloud_cover_lw)
#endif

#if defined(_OPENACC)
    if (.not. config%do_lw_aerosol_scattering) then
      if (lhook) call dr_hook('radiation_tripleclouds_lw:solver_tripleclouds_lw',1,hook_handle)
      return
    end if
    if (.not. config%use_aerosols .or. .not. config%do_lw_aerosol_scattering) then
      allocate(acc_trans(ng,nlev,istartcol:iendcol),acc_su(ng,nlev,istartcol:iendcol), &
           & acc_sd(ng,nlev,istartcol:iendcol),acc_up(ng,nlev+1,istartcol:iendcol), &
           & acc_dn(ng,nlev+1,istartcol:iendcol))
      !$ACC DATA COPYIN(od,planck_hl,emission,albedo) CREATE(acc_trans,acc_su,acc_sd,acc_up,acc_dn)
      call tripleclouds_clear_lw_acc(ng,nlev,istartcol,iendcol,od,planck_hl,emission,albedo, &
           & acc_trans,acc_su,acc_sd,acc_up,acc_dn)
      !$ACC UPDATE HOST(acc_trans,acc_su,acc_sd,acc_up,acc_dn) ASYNC(1)
      !$ACC WAIT(1)
      !$ACC END DATA
    end if
    if (.not. config%do_lw_cloud_scattering) then
      cloud_band = config%i_band_from_reordered_g_lw
      allocate(acc_cloud_trans(ng,2:3,nlev,istartcol:iendcol), &
           & acc_cloud_su(ng,2:3,nlev,istartcol:iendcol),acc_cloud_sd(ng,2:3,nlev,istartcol:iendcol))
      !$ACC DATA COPYIN(od,od_cloud,od_scaling,region_fracs,planck_hl,cloud_band) &
      !$ACC      CREATE(acc_cloud_trans,acc_cloud_su,acc_cloud_sd)
      call tripleclouds_cloud_absorption_lw_acc(ng,config%n_bands_lw,nlev,istartcol,iendcol, &
           & cloud_band,od,od_cloud,od_scaling,region_fracs,planck_hl, &
           & acc_cloud_trans,acc_cloud_su,acc_cloud_sd)
      !$ACC UPDATE HOST(acc_cloud_trans,acc_cloud_su,acc_cloud_sd) ASYNC(1)
      !$ACC WAIT(1)
      !$ACC END DATA
    end if
#endif

#ifdef _OPENACC
    if (config%do_lw_cloud_scattering) then
      allocate(acc_scatter_od(ng,2,nlev),acc_scatter_ssa(ng,2,nlev),acc_scatter_g(ng,2,nlev))
      allocate(acc_scatter_r(ng,2,nlev),acc_scatter_t(ng,2,nlev))
      allocate(acc_scatter_su(ng,2,nlev),acc_scatter_sd(ng,2,nlev))
    end if
#endif
    ! Main loop over columns
    do jcol = istartcol, iendcol
      ! --------------------------------------------------------
      ! Section 2: Prepare column-specific variables and arrays
      ! --------------------------------------------------------

      ! Define which layers contain cloud; assume that
      ! cloud%crop_cloud_fraction has already been called
      is_clear_sky_layer = .true.
      i_cloud_top = nlev+1
      do jlev = 1,nlev
        if (cloud%fraction(jcol,jlev) > 0.0_jprb) then
          is_clear_sky_layer(jlev) = .false.
          ! Get index to the first cloudy layer from the top
          if (i_cloud_top > jlev) then
            i_cloud_top = jlev
          end if
        end if
      end do
      if (config%do_lw_aerosol_scattering) then
        ! This is actually the first layer in which we need to
        ! consider scattering
        i_cloud_top = 1
      end if

      ! --------------------------------------------------------
      ! Section 3: Clear-sky calculation
      ! --------------------------------------------------------

      if (.not. config%use_aerosols &
           .or. .not. config%do_lw_aerosol_scattering) then
#if defined(_OPENACC)
        trans_clear=acc_trans(:,:,jcol)
        source_up_clear=acc_su(:,:,jcol)
        source_dn_clear=acc_sd(:,:,jcol)
        flux_up_clear=acc_up(:,:,jcol)
        flux_dn_clear=acc_dn(:,:,jcol)
        ref_clear=0.0_jprb
#else
        ! No scattering in clear-sky flux calculation; note that here
        ! the first two dimensions of the input arrays are unpacked
        ! into vectors inside the routine        
        call calc_no_scattering_transmittance_lw(ng*nlev, od(:,:,jcol), &
             &  planck_hl(:,1:nlev,jcol), planck_hl(:,2:nlev+1, jcol), &
             &  trans_clear, source_up_clear, source_dn_clear)
        ! Ensure that clear-sky reflectance is zero since it may be
        ! used in cloudy-sky case
        ref_clear = 0.0_jprb
        ! Simple down-then-up method to compute fluxes
        call calc_fluxes_no_scattering_lw(ng, nlev, &
             &  trans_clear, source_up_clear, source_dn_clear, &
             &  emission(:,jcol), albedo(:,jcol), &
             &  flux_up_clear, flux_dn_clear)
#endif
      else
        ! Scattering in clear-sky flux calculation
        call calc_ref_trans_lw(ng*nlev, &
             &  od(:,:,jcol), ssa(:,:,jcol), g(:,:,jcol), &
             &  planck_hl(:,1:nlev,jcol), planck_hl(:,2:nlev+1,jcol), &
             &  ref_clear, trans_clear, &
             &  source_up_clear, source_dn_clear)
        ! Use adding method to compute fluxes
        call adding_ica_lw(ng, nlev, &
             &  ref_clear, trans_clear, source_up_clear, source_dn_clear, &
             &  emission(:,jcol), albedo(:,jcol), &
             &  flux_up_clear, flux_dn_clear)
      end if

      if (config%do_clear) then
        ! Sum over g-points to compute broadband fluxes
        do jlev = 1,nlev+1
          sum_up = 0.0_jprb
          sum_dn = 0.0_jprb
          !$omp simd reduction(+:sum_up, sum_dn)
          do jg = 1,ng
            sum_up = sum_up + flux_up_clear(jg,jlev)
            sum_dn = sum_dn + flux_dn_clear(jg,jlev)
          end do
          flux%lw_up_clear(jcol,jlev) = sum_up
          flux%lw_dn_clear(jcol,jlev) = sum_dn
        end do

        ! Store surface spectral downwelling fluxes / TOA upwelling
        do jg = 1,ng
          flux%lw_dn_surf_clear_g(jg,jcol) = flux_dn_clear(jg,nlev+1)
          flux%lw_up_toa_clear_g (jg,jcol) = flux_up_clear(jg,1)
        end do
        ! Save the spectral fluxes if required
        if (config%do_save_spectral_flux) then
          do jlev = 1,nlev+1
            call indexed_sum(flux_up_clear(:,jlev), &
                 &           config%i_spec_from_reordered_g_lw, &
                 &           flux%lw_up_clear_band(:,jcol,jlev))
            call indexed_sum(flux_dn_clear(:,jlev), &
                 &           config%i_spec_from_reordered_g_lw, &
                 &           flux%lw_dn_clear_band(:,jcol,jlev))
          end do
        end if
      end if

      ! --------------------------------------------------------
      ! Section 4: Loop over cloudy layers to compute reflectance and transmittance
      ! --------------------------------------------------------
      ! In this section the reflectance, transmittance and sources
      ! are computed for each layer
      
      ! Firstly, ensure clear-sky transmittance is valid for whole
      ! depth of the atmosphere, because even above cloud it is used
      ! by the LW derivatives
      transmittance(:,1,:) = trans_clear(:,:)
#ifdef _OPENACC
      if (config%do_lw_cloud_scattering) then
        acc_scatter_od=0.0_jprb
        acc_scatter_ssa=0.0_jprb
        acc_scatter_g=0.0_jprb
      end if
#endif
      ! Dummy values in cloudy regions above cloud top
      if (i_cloud_top > 0) then
        transmittance(:,2:,1:min(i_cloud_top,nlev)) = 1.0_jprb
      end if

      do jlev = i_cloud_top,nlev ! Start at cloud top and work down

        ! Copy over clear-sky properties
        reflectance(:,1,jlev)    = ref_clear(:,jlev)
        source_up(:,1,jlev)      = source_up_clear(:,jlev) ! Scaled later by region size
        source_dn(:,1,jlev)      = source_dn_clear(:,jlev) ! Scaled later by region size
        nreg = nregions
        if (is_clear_sky_layer(jlev)) then
          nreg = 1
          reflectance(:,2:,jlev)   = 0.0_jprb
          transmittance(:,2:,jlev) = 1.0_jprb
          source_up(:,2:,jlev)     = 0.0_jprb
          source_dn(:,2:,jlev)     = 0.0_jprb
        else
          do jreg = 2,nreg
            ! Cloudy sky
            ! Add scaled cloud optical depth to clear-sky value
            od_cloud_new = od_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                 &       * od_scaling(jreg,jlev,jcol)
            od_total = od(:,jlev,jcol) + od_cloud_new

            if (config%do_lw_cloud_scattering) then
              ssa_total = 0.0_jprb
              g_total   = 0.0_jprb              
              if (config%do_lw_aerosol_scattering) then
                where (od_total > 0.0_jprb)
                  ssa_total = (ssa(:,jlev,jcol)*od(:,jlev,jcol) &
                       &     + ssa_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                       &     *  od_cloud_new) & 
                       &     / od_total
                end where
                where (ssa_total > 0.0_jprb .and. od_total > 0.0_jprb)
                  g_total = (g(:,jlev,jcol)*ssa(:,jlev,jcol)*od(:,jlev,jcol) &
                       &     +   g_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                       &     * ssa_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                       &     *  od_cloud_new) &
                       &     / (ssa_total*od_total)
                end where
              else
                where (od_total > 0.0_jprb)
                  ssa_total = ssa_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                       &     * od_cloud_new / od_total
                end where
                where (ssa_total > 0.0_jprb .and. od_total > 0.0_jprb)
                  g_total = g_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                       &     * ssa_cloud(config%i_band_from_reordered_g_lw,jlev,jcol) &
                       &     *  od_cloud_new / (ssa_total*od_total)
                end where
              end if
#ifdef _OPENACC
              acc_scatter_od(:,jreg-1,jlev)=od_total
              acc_scatter_ssa(:,jreg-1,jlev)=ssa_total
              acc_scatter_g(:,jreg-1,jlev)=g_total
#else
              call calc_ref_trans_lw(ng, &
                    &  od_total, ssa_total, g_total, &
                    &  planck_hl(:,jlev,jcol), planck_hl(:,jlev+1,jcol), &
                    &  reflectance(:,jreg,jlev), transmittance(:,jreg,jlev), &
                    &  source_up(:,jreg,jlev), source_dn(:,jreg,jlev))
#endif
            else
#if defined(_OPENACC)
              transmittance(:,jreg,jlev) = acc_cloud_trans(:,jreg,jlev,jcol)
              source_up(:,jreg,jlev) = acc_cloud_su(:,jreg,jlev,jcol)
              source_dn(:,jreg,jlev) = acc_cloud_sd(:,jreg,jlev,jcol)
#else
              ! No-scattering case: use simpler functions for
              ! transmission and emission
              call calc_no_scattering_transmittance_lw(ng, od_total, &
                   &  planck_hl(:,jlev,jcol), planck_hl(:,jlev+1, jcol), &
                   &  transmittance(:,jreg,jlev), source_up(:,jreg,jlev), source_dn(:,jreg,jlev))
#endif
              reflectance(:,jreg,jlev) = 0.0_jprb
            end if
          end do
          ! Emission is scaled by the size of each region
          do jreg = 1,nregions
#if defined(_OPENACC)
            if (jreg > 1) cycle
#endif
            source_up(:,jreg,jlev) = region_fracs(jreg,jlev,jcol) * source_up(:,jreg,jlev)
            source_dn(:,jreg,jlev) = region_fracs(jreg,jlev,jcol) * source_dn(:,jreg,jlev)
          end do
        end if

      end do ! Loop over levels

#ifdef _OPENACC
      if (config%do_lw_cloud_scattering .and. i_cloud_top <= nlev) then
        ! Exclude the pseudo layers at 0 and nlev+1 from the 1-based mask.
        call tripleclouds_scattering_column_lw_acc(ng,nlev,is_clear_sky_layer(1:nlev), &
             & acc_scatter_od,acc_scatter_ssa,acc_scatter_g,planck_hl(:,:,jcol), &
             & acc_scatter_r,acc_scatter_t,acc_scatter_su,acc_scatter_sd)
        do jlev=i_cloud_top,nlev
          reflectance(:,2:,jlev)=acc_scatter_r(:,:,jlev)
          transmittance(:,2:,jlev)=acc_scatter_t(:,:,jlev)
          do jreg=2,nregions
            source_up(:,jreg,jlev)=region_fracs(jreg,jlev,jcol)*acc_scatter_su(:,jreg-1,jlev)
            source_dn(:,jreg,jlev)=region_fracs(jreg,jlev,jcol)*acc_scatter_sd(:,jreg-1,jlev)
          end do
        end do
      end if
#endif

      ! --------------------------------------------------------
      ! Section 5: Compute total sources and albedos at each half level
      ! --------------------------------------------------------

      total_albedo(:,:,:) = 0.0_jprb
      total_source(:,:,:) = 0.0_jprb

#if defined(_OPENACC)
      acc_cloud_top(1)=i_cloud_top
      acc_clear_layer(:,1)=is_clear_sky_layer(:)
      !$ACC DATA COPYIN(acc_cloud_top,acc_clear_layer,region_fracs(:,:,jcol),u_matrix(:,:,:,jcol), &
      !$ACC      v_matrix(:,:,:,jcol),reflectance,transmittance,source_up,source_dn,emission(:,jcol), &
      !$ACC      albedo(:,jcol)) CREATE(total_albedo,total_source)
      call tripleclouds_adding_up_lw_acc(ng,nlev,1,1,acc_cloud_top,acc_clear_layer, &
           & region_fracs(:,:,jcol),u_matrix(:,:,:,jcol),v_matrix(:,:,:,jcol), &
           & reflectance,transmittance,source_up,source_dn,emission(:,jcol),albedo(:,jcol), &
           & total_albedo,total_source)
      ! Only the cloud-top values are needed by the host above-cloud sweep.
      ! Retain the full adding result and layer optics for the device sweep.
      !$ACC UPDATE HOST(total_albedo(:,:,i_cloud_top),total_source(:,:,i_cloud_top)) ASYNC(1)
      !$ACC WAIT(1)
#else
      ! Calculate the upwelling radiation emitted by the surface, and
      ! copy the surface albedo into total_albedo 
      do jreg = 1,nregions
        do jg = 1,ng
          ! region_fracs(jreg,nlev,jcol) is the fraction of each region in the
          ! lowest model level
          total_source(jg,jreg,nlev+1) = region_fracs(jreg,nlev,jcol)*emission(jg,jcol)
          total_albedo(jg,jreg,nlev+1) = albedo(jg,jcol)
        end do
      end do

      ! Work up from the surface computing the total albedo of the
      ! atmosphere and the total upwelling due to emission below each
      ! level below using the adding method
      do jlev = nlev,i_cloud_top,-1

        total_albedo_below        = 0.0_jprb

        if (is_clear_sky_layer(jlev)) then
          total_albedo_below = 0.0_jprb
          total_source_below = 0.0_jprb
          do jg = 1,ng
            inv_denom(jg,1) = 1.0_jprb &
                 &  / (1.0_jprb - total_albedo(jg,1,jlev+1)*reflectance(jg,1,jlev))
            total_albedo_below(jg,1) = reflectance(jg,1,jlev) &
                 &  + transmittance(jg,1,jlev)*transmittance(jg,1,jlev)*total_albedo(jg,1,jlev+1) &
                 &  * inv_denom(jg,1)
            total_source_below(jg,1) = source_up(jg,1,jlev) &
                 &  + transmittance(jg,1,jlev)*(total_source(jg,1,jlev+1) &
                 &  + total_albedo(jg,1,jlev+1)*source_dn(jg,1,jlev)) &
                 &  * inv_denom(jg,1)
          end do
        else
          inv_denom = 1.0_jprb / (1.0_jprb - total_albedo(:,:,jlev+1)*reflectance(:,:,jlev))
          total_albedo_below = reflectance(:,:,jlev) &
               &  + transmittance(:,:,jlev)*transmittance(:,:,jlev)*total_albedo(:,:,jlev+1) &
               &  * inv_denom
          total_source_below = source_up(:,:,jlev) &
               &  + transmittance(:,:,jlev)*(total_source(:,:,jlev+1) &
               &  + total_albedo(:,:,jlev+1)*source_dn(:,:,jlev)) &
               &  * inv_denom
        end if

        ! Account for cloud overlap when converting albedo below a
        ! layer interface to the equivalent values just above
        if (is_clear_sky_layer(jlev) .and. is_clear_sky_layer(jlev-1)) then
          total_albedo(:,:,jlev) = total_albedo_below(:,:)
          total_source(:,:,jlev) = total_source_below(:,:)
        else
          total_source(:,:,jlev) = singlemat_x_vec(ng,ng,nregions,&
               &  u_matrix(:,:,jlev,jcol), total_source_below)
          ! Use overlap matrix and exclude "anomalous" horizontal
          ! transport described by Shonk & Hogan (2008).  Therefore,
          ! the operation we perform is essentially diag(total_albedo)
          ! = matmul(transpose(v_matrix), diag(total_albedo_below)).
          do jreg = 1,nregions
            do jreg2 = 1,nregions
              total_albedo(:,jreg,jlev) &
                   &  = total_albedo(:,jreg,jlev) &
                   &  + total_albedo_below(:,jreg2) &
                   &  * v_matrix(jreg2,jreg,jlev,jcol)

            end do
          end do

        end if
        
      end do ! Reverse loop over levels
#endif

      ! --------------------------------------------------------
      ! Section 6: Copy over downwelling fluxes above cloud top
      ! --------------------------------------------------------
      do jlev = 1,i_cloud_top
        if (config%do_clear) then
          ! Clear-sky fluxes have already been averaged: use these
          flux%lw_dn(jcol,jlev) = flux%lw_dn_clear(jcol,jlev)
          if (config%do_save_spectral_flux) then
            flux%lw_dn_band(:,jcol,jlev) = flux%lw_dn_clear_band(:,jcol,jlev)
          end if
        else
          sum_dn = 0.0_jprb
          !$omp simd reduction(+:sum_dn)
          do jg = 1,ng
            sum_dn = sum_dn + flux_dn_clear(jg,jlev)
          end do
          flux%lw_dn(jcol,jlev) = sum_dn
          if (config%do_save_spectral_flux) then
            call indexed_sum(flux_dn_clear(:,jlev), &
                 &           config%i_spec_from_reordered_g_lw, &
                 &           flux%lw_dn_band(:,jcol,jlev))
          end if
        end if
      end do

      ! --------------------------------------------------------
      ! Section 7: Compute fluxes up to top-of-atmosphere
      ! --------------------------------------------------------

      ! Compute the fluxes just above the highest cloud
      flux_up(:,1) = total_source(:,1,i_cloud_top) &
           &  + total_albedo(:,1,i_cloud_top)*flux_dn_clear(:,i_cloud_top)
      flux_up(:,2:) = 0.0_jprb

      sum_up = 0.0_jprb
      !$omp simd reduction(+:sum_up)
      do jg = 1,ng
        sum_up = sum_up + flux_up(jg,1)
      end do
      flux%lw_up(jcol,i_cloud_top) = sum_up

      if (config%do_save_spectral_flux) then
        call indexed_sum(flux_up(:,1), &
             &           config%i_spec_from_reordered_g_lw, &
             &           flux%lw_up_band(:,jcol,i_cloud_top))
      end if
      do jlev = i_cloud_top-1,1,-1
        flux_up(:,1) = trans_clear(:,jlev)*flux_up(:,1) + source_up_clear(:,jlev)
        sum_up = 0.0_jprb
        !$omp simd reduction(+:sum_up)
        do jg = 1,ng
          sum_up = sum_up + flux_up(jg,1)
        end do
        flux%lw_up(jcol,jlev) = sum_up
        if (config%do_save_spectral_flux) then
          call indexed_sum(flux_up(:,1), &
               &           config%i_spec_from_reordered_g_lw, &
               &           flux%lw_up_band(:,jcol,jlev))
        end if
      end do
      flux%lw_up_toa_g(:,jcol) = sum(flux_up,2)

      ! --------------------------------------------------------
      ! Section 8: Compute fluxes down to surface
      ! --------------------------------------------------------

      ! Copy over downwelling spectral fluxes at top of first
      ! scattering layer, using overlap matrix to translate to the
      ! regions of the first layer of cloud
      do jreg = 1,nregions
        flux_dn(:,jreg)  = v_matrix(jreg,1,i_cloud_top,jcol)*flux_dn_clear(:,i_cloud_top)
      end do

#if defined(_OPENACC)
      if (i_cloud_top <= nlev) then
        !$ACC DATA COPYIN(is_clear_sky_layer,v_matrix(:,:,:,jcol),reflectance,transmittance, &
        !$ACC      source_dn,total_albedo,total_source,flux_dn_clear(:,i_cloud_top)) &
        !$ACC      CREATE(acc_sweep_up,acc_sweep_dn)
        call tripleclouds_sweep_down_lw_acc(ng,nlev,i_cloud_top,is_clear_sky_layer, &
             & v_matrix(:,:,:,jcol),reflectance,transmittance,source_dn,total_albedo,total_source, &
             & flux_dn_clear(:,i_cloud_top),acc_sweep_up,acc_sweep_dn)
        !$ACC UPDATE HOST(acc_sweep_up,acc_sweep_dn) ASYNC(1)
        !$ACC WAIT(1)
        !$ACC END DATA
      end if
      !$ACC END DATA
#endif
      ! Final loop back down through the atmosphere to compute fluxes
      do jlev = i_cloud_top,nlev

#if defined(_OPENACC)
        flux_up=acc_sweep_up(:,:,jlev+1)
        flux_dn=acc_sweep_dn(:,:,jlev+1)
#else
        if (is_clear_sky_layer(jlev)) then
          do jg = 1,ng
            flux_dn(jg,1) = (transmittance(jg,1,jlev)*flux_dn(jg,1) &
                 &  + reflectance(jg,1,jlev)*total_source(jg,1,jlev+1) + source_dn(jg,1,jlev) ) &
                 &  / (1.0_jprb - reflectance(jg,1,jlev)*total_albedo(jg,1,jlev+1))
            flux_up(jg,1) = total_source(jg,1,jlev+1) + flux_dn(jg,1)*total_albedo(jg,1,jlev+1)
          end do
          flux_dn(:,2:)  = 0.0_jprb
          flux_up(:,2:)  = 0.0_jprb
        else
          flux_dn = (transmittance(:,:,jlev)*flux_dn &
               &     + reflectance(:,:,jlev)*total_source(:,:,jlev+1) + source_dn(:,:,jlev) ) &
               &  / (1.0_jprb - reflectance(:,:,jlev)*total_albedo(:,:,jlev+1))
          flux_up = total_source(:,:,jlev+1) + flux_dn*total_albedo(:,:,jlev+1)
        end if

        if (.not. (is_clear_sky_layer(jlev) &
             &    .and. is_clear_sky_layer(jlev+1))) then
          ! Account for overlap rules in translating fluxes just above
          ! a layer interface to the values just below
          flux_dn_below = singlemat_x_vec(ng,ng,nregions, &
               &  v_matrix(:,:,jlev+1,jcol), flux_dn)
          flux_dn = flux_dn_below
        end if ! Otherwise the fluxes in each region are the same so
               ! nothing to do
#endif

        ! Store the broadband fluxes
        sum_up = 0.0_jprb
        sum_dn = 0.0_jprb
        do jreg = 1,nregions
          !$omp simd reduction(+:sum_up, sum_dn)
          do jg = 1,ng
            sum_up = sum_up + flux_up(jg,jreg)
            sum_dn = sum_dn + flux_dn(jg,jreg)
          end do
        end do
        flux%lw_up(jcol,jlev+1) = sum_up
        flux%lw_dn(jcol,jlev+1) = sum_dn

        ! Save the spectral fluxes if required
        if (config%do_save_spectral_flux) then
          call indexed_sum(sum(flux_up,2), &
               &           config%i_spec_from_reordered_g_lw, &
               &           flux%lw_up_band(:,jcol,jlev+1))
          call indexed_sum(sum(flux_dn,2), &
               &           config%i_spec_from_reordered_g_lw, &
               &           flux%lw_dn_band(:,jcol,jlev+1))
         end if

      end do ! Final loop over levels
      
      ! Store surface spectral downwelling fluxes, which at this point
      ! are at the surface
      flux%lw_dn_surf_g(:,jcol) = sum(flux_dn,2)

      ! Compute the longwave derivatives needed by Hogan and Bozzo
      ! (2015) approximate radiation update scheme
      if (config%do_lw_derivatives) then
        ! Note that at this point flux_up contains the spectral
        ! fluxes into the regions of the lowest layer; we sum over
        ! regions first to provide a simple spectral flux upwelling
        ! from the surface
        call calc_lw_derivatives_region(ng, nlev, nregions, jcol, transmittance, &
             &  u_matrix(:,:,:,jcol), sum(flux_up,2), flux%lw_derivatives)
      end if
      
    end do ! Loop over columns

    if (lhook) call dr_hook('radiation_tripleclouds_lw:solver_tripleclouds_lw',1,hook_handle)

  end subroutine solver_tripleclouds_lw

end module radiation_tripleclouds_lw
