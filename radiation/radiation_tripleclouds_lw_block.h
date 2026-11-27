! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.

  ! Block-wide downward LW sweep and above-cloud propagation. Inputs include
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
