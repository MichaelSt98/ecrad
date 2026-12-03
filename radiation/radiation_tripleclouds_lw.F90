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

#include "radiation_component_ranges.h"
module radiation_tripleclouds_lw
#ifdef HAVE_NVTX
  use nvtx, only : nvtxStartRange,nvtxEndRange
#endif

  use radiation_tc_lw_kernels, only : tripleclouds_block_sweep_lw_acc, &
       &  tripleclouds_clear_lw_acc, tripleclouds_cloud_absorption_lw_acc, &
       &  tripleclouds_adding_up_lw_acc, tripleclouds_sweep_down_lw_acc, &
       &  tripleclouds_scattering_column_lw_acc
  public
#ifdef HAVE_NVTX
  private :: nvtxStartRange,nvtxEndRange
#endif

contains
  ! Small routine for scaling cloud optical depth in the cloudy
  ! regions
#include "radiation_optical_depth_scaling.h"

  ! No aerosol scattering here: its existing path is retained by the caller.
  ! Cloud scattering shares the ORIGINAL array formulation/thin-layer branch
  ! through the per-cell routine; no g-point array-call staging is required.
  subroutine solver_tripleclouds_lw_block_acc(nlev,first,last,config,fraction,od,oc,sc,gc,pl, &
       & emission,albedo,frac,scale,u,v,flux,do_device_flux)
    use parkind1, only : jprb
    use radiation_config, only : config_type
    use radiation_flux, only : flux_type
    use radiation_regions, only : calc_tripleclouds_cloud_flags_acc
    use radiation_two_stream, only : calc_ref_trans_lw_cell_acc,calc_no_scattering_transmittance_lw_single_cell_omp
    implicit none
    integer, intent(in) :: nlev,first,last
    type(config_type), intent(in) :: config
    type(flux_type), intent(inout) :: flux
    real(jprb), intent(in) :: fraction(:,:)
    real(jprb), intent(in) :: od(config%n_g_lw,nlev,first:last),oc(config%n_bands_lw,nlev,first:last)
    real(jprb), intent(in) :: sc(config%n_bands_lw_if_scattering,nlev,first:last)
    real(jprb), intent(in) :: gc(config%n_bands_lw_if_scattering,nlev,first:last)
    real(jprb), intent(in) :: pl(config%n_g_lw,nlev+1,first:last)
    real(jprb), intent(in) :: emission(config%n_g_lw,first:last),albedo(config%n_g_lw,first:last)
    real(jprb), intent(in) :: frac(3,nlev,first:last),scale(2:3,nlev,first:last)
    real(jprb), intent(in) :: u(3,3,nlev+1,first:last),v(3,3,nlev+1,first:last)
    integer, parameter :: NBatch=2048
    integer :: jb,je,jcol,jlev,jg,jreg,iband,jspec,ng,nspec,i_source_level
    integer :: band(config%n_g_lw),spec(config%n_g_lw)
    integer, allocatable :: top(:)
    logical, allocatable :: clear(:,:)
    logical :: do_scatter,do_deriv,do_spectral
    logical, intent(in) :: do_device_flux
    real(jprb), allocatable :: r(:,:,:,:),t(:,:,:,:),su(:,:,:,:),sd(:,:,:,:),a(:,:,:,:),s(:,:,:,:)
    real(jprb), allocatable :: tc(:,:,:),suc(:,:,:),sdc(:,:,:),uc(:,:,:),dc(:,:,:)
    real(jprb), allocatable :: up(:,:,:,:),dn(:,:,:,:),part(:,:,:),normalization(:)
    real(jprb), allocatable :: broad(:,:,:),spectral(:,:,:,:),edge(:,:,:),deriv(:,:)
    real(jprb) :: cloud_od,total_od,total_ssa,total_g,sum_up,sum_dn,value,weights(3),below(3)
    ng=config%n_g_lw
    nspec=config%n_spec_lw
    band=config%i_band_from_reordered_g_lw
    spec=config%i_spec_from_reordered_g_lw
    do_scatter=config%do_lw_cloud_scattering
    do_deriv=config%do_lw_derivatives
    do_spectral=config%do_save_spectral_flux
    ! Full input mappings also support host-only callers and avoid partially
    ! present descriptors when a caller's block spans several bounded batches.
    ECRAD_PROFILE_START("tc/lw/input_map")
    !$acc data copyin(fraction,od,oc,sc,gc,pl,emission,albedo,frac,scale,u,v)
    ECRAD_PROFILE_END
    do jb=first,last,NBatch
      ECRAD_PROFILE_START("tc/lw/allocate_stage")
      je=min(last,jb+NBatch-1)
      allocate(clear(0:nlev+1,jb:je),top(jb:je))
      allocate(r(ng,3,nlev,jb:je),t(ng,3,nlev,jb:je),su(ng,3,nlev,jb:je),sd(ng,3,nlev,jb:je))
      allocate(a(ng,3,nlev+1,jb:je),s(ng,3,nlev+1,jb:je))
      allocate(tc(ng,nlev,jb:je),suc(ng,nlev,jb:je),sdc(ng,nlev,jb:je))
      allocate(uc(ng,nlev+1,jb:je),dc(ng,nlev+1,jb:je))
      allocate(up(ng,3,nlev+1,jb:je),dn(ng,3,nlev+1,jb:je))
      allocate(part(ng,nlev+1,jb:je),normalization(jb:je))
      allocate(broad(4,nlev+1,jb:je),spectral(4,nspec,nlev+1,jb:je),edge(4,ng,jb:je),deriv(nlev+1,jb:je))
      !$acc data copyin(band,spec,od(:,:,jb:je),oc(:,:,jb:je),sc(:,:,jb:je),gc(:,:,jb:je), &
      !$acc pl(:,:,jb:je),emission(:,jb:je),albedo(:,jb:je),frac(:,:,jb:je),scale(:,:,jb:je), &
      !$acc u(:,:,:,jb:je),v(:,:,:,jb:je)) &
      !$acc create(clear,top,r,t,su,sd,a,s,tc,suc,sdc,uc,dc,up,dn,part,normalization) &
      !$acc create(broad,spectral,edge,deriv)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/device_cloud_flags")
      call calc_tripleclouds_cloud_flags_acc(nlev,jb,je,fraction,clear,top)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/clear")
      call tripleclouds_clear_lw_acc(ng,nlev,jb,je,od(:,:,jb:je),pl(:,:,jb:je),emission(:,jb:je), &
           & albedo(:,jb:je),tc,suc,sdc,uc,dc)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/cloud_optics")
      !$acc parallel loop gang vector collapse(3) default(present) &
      !$acc private(jreg,iband,cloud_od,total_od,total_ssa,total_g) async(1)
      do jcol=jb,je
        do jlev=1,nlev
          do jg=1,ng
            r(jg,1,jlev,jcol)=0.0_jprb
            t(jg,1,jlev,jcol)=tc(jg,jlev,jcol)
            su(jg,1,jlev,jcol)=suc(jg,jlev,jcol)
            sd(jg,1,jlev,jcol)=sdc(jg,jlev,jcol)
            if (.not. clear(jlev,jcol)) then
              su(jg,1,jlev,jcol)=frac(1,jlev,jcol)*su(jg,1,jlev,jcol)
              sd(jg,1,jlev,jcol)=frac(1,jlev,jcol)*sd(jg,1,jlev,jcol)
            end if
            !$acc loop seq
            do jreg=2,3
              r(jg,jreg,jlev,jcol)=0.0_jprb
              t(jg,jreg,jlev,jcol)=1.0_jprb
              su(jg,jreg,jlev,jcol)=0.0_jprb
              sd(jg,jreg,jlev,jcol)=0.0_jprb
              if (.not. clear(jlev,jcol)) then
                iband=band(jg)
                cloud_od=oc(iband,jlev,jcol)*scale(jreg,jlev,jcol)
                total_od=od(jg,jlev,jcol)+cloud_od
                if (do_scatter) then
                  total_ssa=0.0_jprb
                  total_g=0.0_jprb
                  if (total_od > 0.0_jprb) total_ssa=sc(iband,jlev,jcol)*cloud_od/total_od
                  if (total_ssa > 0.0_jprb .and. total_od > 0.0_jprb) then
                    total_g=gc(iband,jlev,jcol)*sc(iband,jlev,jcol)*cloud_od/(total_ssa*total_od)
                  end if
                  call calc_ref_trans_lw_cell_acc(total_od,total_ssa,total_g, &
                       & pl(jg,jlev,jcol),pl(jg,jlev+1,jcol),r(jg,jreg,jlev,jcol),t(jg,jreg,jlev,jcol), &
                       & su(jg,jreg,jlev,jcol),sd(jg,jreg,jlev,jcol))
                else
                  call calc_no_scattering_transmittance_lw_single_cell_omp(total_od, &
                       & pl(jg,jlev,jcol),pl(jg,jlev+1,jcol),t(jg,jreg,jlev,jcol), &
                       & su(jg,jreg,jlev,jcol),sd(jg,jreg,jlev,jcol))
                end if
              end if
            end do
          end do
        end do
      end do
      !$acc end parallel loop
      !$acc parallel loop collapse(4) default(present) async(1)
      do jcol=jb,je
        do jlev=1,nlev
          do jreg=2,3
            do jg=1,ng
              su(jg,jreg,jlev,jcol)=frac(jreg,jlev,jcol)*su(jg,jreg,jlev,jcol)
              sd(jg,jreg,jlev,jcol)=frac(jreg,jlev,jcol)*sd(jg,jreg,jlev,jcol)
            end do
          end do
        end do
      end do
      !$acc end parallel loop
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/adding")
      call tripleclouds_adding_up_lw_acc(ng,nlev,jb,je,top,clear,frac(:,:,jb:je),u(:,:,:,jb:je), &
           & v(:,:,:,jb:je),r,t,su,sd,emission(:,jb:je),albedo(:,jb:je),a,s)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/sweep")
      call tripleclouds_block_sweep_lw_acc(ng,nlev,jb,je,top,clear,v(:,:,:,jb:je),r,t,sd,a,s,tc,suc,dc,up,dn)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/derivatives")
      ! Normalize first, then propagate independent g-points through the
      ! overlap/transmittance recurrence, preserving the original expression.
      !$acc parallel loop gang vector default(present) private(jg,value,i_source_level) async(1)
      do jcol=jb,je
        ! Preserve the host solver's all-clear behavior: its cloudy downward
        ! loop is skipped, leaving flux_up at TOA for the derivative weighting.
        ! Changing that historical behavior is not part of this optimization.
        i_source_level=nlev+1
        if (top(jcol) > nlev) i_source_level=1
        value=0.0_jprb
        !$acc loop seq
        do jg=1,ng
          value=value+((up(jg,1,i_source_level,jcol)+up(jg,2,i_source_level,jcol))+up(jg,3,i_source_level,jcol))
        end do
        normalization(jcol)=value
      end do
      !$acc end parallel loop
      !$acc parallel loop gang vector collapse(2) default(present) &
      !$acc private(weights,below,jlev,i_source_level) async(1)
      do jcol=jb,je
        do jg=1,ng
          part(jg,:,jcol)=0.0_jprb
          if (do_deriv) then
            i_source_level=nlev+1
            if (top(jcol) > nlev) i_source_level=1
            weights=0.0_jprb
            weights(1)=((up(jg,1,i_source_level,jcol)+up(jg,2,i_source_level,jcol)) &
                 & +up(jg,3,i_source_level,jcol))/normalization(jcol)
            !$acc loop seq
            do jlev=nlev,1,-1
              below=weights
              weights(1)=(u(1,1,jlev+1,jcol)*below(1)+u(1,2,jlev+1,jcol)*below(2) &
                   & +u(1,3,jlev+1,jcol)*below(3))*t(jg,1,jlev,jcol)
              weights(2)=(u(2,1,jlev+1,jcol)*below(1)+u(2,2,jlev+1,jcol)*below(2) &
                   & +u(2,3,jlev+1,jcol)*below(3))*t(jg,2,jlev,jcol)
              weights(3)=(u(3,1,jlev+1,jcol)*below(1)+u(3,2,jlev+1,jcol)*below(2) &
                   & +u(3,3,jlev+1,jcol)*below(3))*t(jg,3,jlev,jcol)
              part(jg,jlev,jcol)=(weights(1)+weights(2))+weights(3)
            end do
          end if
        end do
      end do
      !$acc end parallel loop
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/diagnostics")
      !$acc parallel loop gang vector collapse(2) default(present) &
      !$acc private(jg,jreg,jspec,sum_up,sum_dn,value) async(1)
      do jcol=jb,je
        do jlev=1,nlev+1
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          !$acc loop seq
          do jreg=1,3
            !$acc loop seq
            do jg=1,ng
              sum_up=sum_up+up(jg,jreg,jlev,jcol)
              sum_dn=sum_dn+dn(jg,jreg,jlev,jcol)
            end do
          end do
          broad(1,jlev,jcol)=sum_up
          broad(2,jlev,jcol)=sum_dn
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          value=0.0_jprb
          !$acc loop seq
          do jg=1,ng
            sum_up=sum_up+uc(jg,jlev,jcol)
            sum_dn=sum_dn+dc(jg,jlev,jcol)
            value=value+part(jg,jlev,jcol)
          end do
          broad(3,jlev,jcol)=sum_up
          broad(4,jlev,jcol)=sum_dn
          deriv(jlev,jcol)=value
          if (jlev == nlev+1) deriv(jlev,jcol)=1.0_jprb
          spectral(:,:,jlev,jcol)=0.0_jprb
          if (do_spectral) then
            !$acc loop seq
            do jg=1,ng
              jspec=spec(jg)
              value=(up(jg,1,jlev,jcol)+up(jg,2,jlev,jcol))+up(jg,3,jlev,jcol)
              spectral(1,jspec,jlev,jcol)=spectral(1,jspec,jlev,jcol)+value
              value=(dn(jg,1,jlev,jcol)+dn(jg,2,jlev,jcol))+dn(jg,3,jlev,jcol)
              spectral(2,jspec,jlev,jcol)=spectral(2,jspec,jlev,jcol)+value
              spectral(3,jspec,jlev,jcol)=spectral(3,jspec,jlev,jcol)+uc(jg,jlev,jcol)
              spectral(4,jspec,jlev,jcol)=spectral(4,jspec,jlev,jcol)+dc(jg,jlev,jcol)
            end do
          end if
        end do
      end do
      !$acc end parallel loop
      !$acc parallel loop collapse(2) default(present) async(1)
      do jcol=jb,je
        do jg=1,ng
          edge(1,jg,jcol)=(dn(jg,1,nlev+1,jcol)+dn(jg,2,nlev+1,jcol))+dn(jg,3,nlev+1,jcol)
          edge(2,jg,jcol)=(up(jg,1,1,jcol)+up(jg,2,1,jcol))+up(jg,3,1,jcol)
          edge(3,jg,jcol)=dc(jg,nlev+1,jcol)
          edge(4,jg,jcol)=uc(jg,1,jcol)
        end do
      end do
      !$acc end parallel loop
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/download")
      if (.not. do_device_flux) then
        !$acc update host(broad,spectral,edge,deriv) async(1)
      end if
      !$acc wait(1)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/output_pack")
      ! The opt-in caller owns mapped flux fields; otherwise pack on the host.
      ! Vectorize along each destination's contiguous dimension, as in SW.
      !$acc parallel loop gang vector collapse(2) default(present) if(do_device_flux)
      do jlev=1,nlev+1
        do jcol=jb,je
          flux%lw_up(jcol,jlev)=broad(1,jlev,jcol)
          flux%lw_dn(jcol,jlev)=broad(2,jlev,jcol)
          if (do_deriv) flux%lw_derivatives(jcol,jlev)=deriv(jlev,jcol)
          if (config%do_clear) then
            flux%lw_up_clear(jcol,jlev)=broad(3,jlev,jcol)
            flux%lw_dn_clear(jcol,jlev)=broad(4,jlev,jcol)
          end if
        end do
      end do
      !$acc end parallel loop
      !$acc parallel loop gang vector collapse(2) default(present) if(do_device_flux)
      do jcol=jb,je
        do jg=1,ng
          flux%lw_dn_surf_g(jg,jcol)=edge(1,jg,jcol)
          flux%lw_up_toa_g(jg,jcol)=edge(2,jg,jcol)
          if (config%do_clear) then
            flux%lw_dn_surf_clear_g(jg,jcol)=edge(3,jg,jcol)
            flux%lw_up_toa_clear_g(jg,jcol)=edge(4,jg,jcol)
          end if
        end do
      end do
      !$acc end parallel loop
      if (do_spectral) then
        !$acc parallel loop gang vector collapse(3) default(present) if(do_device_flux)
        do jlev=1,nlev+1
          do jcol=jb,je
            do jspec=1,nspec
              flux%lw_up_band(jspec,jcol,jlev)=spectral(1,jspec,jlev,jcol)
              flux%lw_dn_band(jspec,jcol,jlev)=spectral(2,jspec,jlev,jcol)
              if (config%do_clear) then
                flux%lw_up_clear_band(jspec,jcol,jlev)=spectral(3,jspec,jlev,jcol)
                flux%lw_dn_clear_band(jspec,jcol,jlev)=spectral(4,jspec,jlev,jcol)
              end if
            end do
          end do
        end do
        !$acc end parallel loop
      end if
      ECRAD_PROFILE_END
      !$acc end data
      ECRAD_PROFILE_START("tc/lw/release")
      deallocate(clear,top,r,t,su,sd,a,s,tc,suc,sdc,uc,dc,up,dn,part,normalization,broad,spectral,edge,deriv)
      ECRAD_PROFILE_END
    end do
    !$acc end data
  end subroutine solver_tripleclouds_lw_block_acc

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
