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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
    !$omp target teams distribute parallel do collapse(2) &
    !$omp& map(present, alloc:top,clear,v,r,t,sd,a,s,tc,suc,dc,up,dn) &
    !$omp& private(down,above,below,jlev,jreg,jreg2,nreg,itop)
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
    !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
    integer :: itop,jpoint
    integer :: offset(config%n_spec_lw+1),points(config%n_g_lw)
    real(jprb), allocatable :: up_level(:,:,:,:),dn_level(:,:,:,:)
    real(jprb) :: sum_up_clear,sum_dn_clear
#endif
    logical, intent(in) :: do_device_flux
    real(jprb), allocatable :: r(:,:,:,:),t(:,:,:,:),su(:,:,:,:),sd(:,:,:,:),a(:,:,:,:),s(:,:,:,:)
    real(jprb), allocatable :: tc(:,:,:),suc(:,:,:),sdc(:,:,:),uc(:,:,:),dc(:,:,:)
    real(jprb), allocatable :: up(:,:,:,:),dn(:,:,:,:),part(:,:,:),normalization(:)
    real(jprb), allocatable :: broad(:,:,:),spectral(:,:,:,:),edge(:,:,:),deriv(:,:)
    real(jprb) :: cloud_od,total_od,total_ssa,total_g,sum_up,sum_dn,value,weights(3),below(3)
    ng=config%n_g_lw
    nspec=config%n_spec_lw
    band=config%i_band_from_reordered_g_lw
    spec=0
    if (config%do_save_spectral_flux) spec=config%i_spec_from_reordered_g_lw
    do_scatter=config%do_lw_cloud_scattering
    do_deriv=config%do_lw_derivatives
    do_spectral=config%do_save_spectral_flux
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
    call tc_spectral_indices(ng,nspec,spec,offset,points)
    ! Map zero-extent scattering fields without transferring any elements.
    !$omp target data map(to:sc,gc)
    !$omp target data map(to:fraction,od,oc,pl,emission,albedo,frac,scale,u,v,band,offset,points)
#endif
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
      allocate(broad(4,nlev+1,jb:je),spectral(4,max(1,nspec),nlev+1,jb:je),edge(4,ng,jb:je),deriv(nlev+1,jb:je))
      !$acc data copyin(band,spec,od(:,:,jb:je),oc(:,:,jb:je),sc(:,:,jb:je),gc(:,:,jb:je), &
      !$acc pl(:,:,jb:je),emission(:,jb:je),albedo(:,jb:je),frac(:,:,jb:je),scale(:,:,jb:je), &
      !$acc u(:,:,:,jb:je),v(:,:,:,jb:je)) &
      !$acc create(clear,top,r,t,su,sd,a,s,tc,suc,sdc,uc,dc,up,dn,part,normalization) &
      !$acc create(broad,spectral,edge,deriv)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      allocate(up_level(nlev+1,ng,3,jb:je),dn_level(nlev+1,ng,3,jb:je))
      !$omp target data map(alloc:clear,top,r,t,su,sd,a,s,tc,suc,sdc,uc,dc,up,dn,part,normalization) &
      !$omp& map(alloc:broad,spectral,edge,deriv,up_level,dn_level)
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/device_cloud_flags")
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp target teams distribute parallel do map(present, alloc:fraction,clear,top) private(jlev,itop)
      do jcol=jb,je
        clear(0,jcol)=.true.
        clear(nlev+1,jcol)=.true.
        itop=nlev+1
        do jlev=nlev,1,-1
          clear(jlev,jcol)=fraction(jcol,jlev) <= 0.0_jprb
          if (.not. clear(jlev,jcol)) itop=jlev
        end do
        top(jcol)=itop
      end do
      !$omp end target teams distribute parallel do
#else
      call calc_tripleclouds_cloud_flags_acc(nlev,jb,je,fraction,clear,top)
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/clear")
      call tripleclouds_clear_lw_acc(ng,nlev,jb,je,od(:,:,jb:je),pl(:,:,jb:je),emission(:,jb:je), &
           & albedo(:,jb:je),tc,suc,sdc,uc,dc)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/cloud_optics")
      !$acc parallel loop gang vector collapse(3) default(present) &
      !$acc private(jreg,iband,cloud_od,total_od,total_ssa,total_g) async(1)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp target teams distribute parallel do collapse(3) &
      !$omp& map(present, alloc:r,t,su,sd,tc,suc,sdc,clear,frac,band,oc,scale,od,pl) &
      !$omp& map(alloc:sc,gc) private(jreg,iband,cloud_od,total_od,total_ssa,total_g)
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target teams distribute parallel do
#endif
      !$acc parallel loop collapse(4) default(present) async(1)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp target teams distribute parallel do collapse(4) map(present, alloc:su,sd,frac)
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target teams distribute parallel do
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp target teams distribute parallel do map(present, alloc:top,up,normalization) &
      !$omp& private(jg,value,i_source_level)
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target teams distribute parallel do
#endif
      !$acc parallel loop gang vector collapse(2) default(present) &
      !$acc private(weights,below,jlev,i_source_level) async(1)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp target teams distribute parallel do collapse(2) map(present, alloc:part,top,up,normalization,u,t) &
      !$omp& private(weights,below,jlev,i_source_level)
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target teams distribute parallel do
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/diagnostics")
      !$acc parallel loop gang vector collapse(2) default(present) &
      !$acc private(jg,jreg,jspec,sum_up,sum_dn,value) async(1)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      call tc_transpose_profiles(ng,3,nlev+1,jb,je,up,dn,up_level,dn_level)
      !$omp target teams distribute parallel do collapse(2) &
      !$omp& map(present, alloc:up_level,dn_level,uc,dc,part,broad,deriv) &
      !$omp& private(jg,jreg,sum_up,sum_dn,value)
#endif
      do jcol=jb,je
        do jlev=1,nlev+1
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          !$acc loop seq
          do jreg=1,3
            !$acc loop seq
            do jg=1,ng
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
              sum_up=sum_up+up_level(jlev,jg,jreg,jcol)
              sum_dn=sum_dn+dn_level(jlev,jg,jreg,jcol)
#else
              sum_up=sum_up+up(jg,jreg,jlev,jcol)
              sum_dn=sum_dn+dn(jg,jreg,jlev,jcol)
#endif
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
#if !defined(OMPGPU) || !defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) || defined(_OPENACC)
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
#endif
        end do
      end do
      !$acc end parallel loop
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target teams distribute parallel do
      if (do_spectral) then
        !$omp target teams distribute parallel do collapse(3) &
        !$omp& map(present, alloc:up_level,dn_level,uc,dc,spectral,offset,points) &
        !$omp& private(jpoint,jg,sum_up,sum_dn,sum_up_clear,sum_dn_clear)
        do jcol=jb,je
          do jspec=1,nspec
            do jlev=1,nlev+1
              sum_up=0.0_jprb
              sum_dn=0.0_jprb
              sum_up_clear=0.0_jprb
              sum_dn_clear=0.0_jprb
              do jpoint=offset(jspec),offset(jspec+1)-1
                jg=points(jpoint)
                sum_up=sum_up+((up_level(jlev,jg,1,jcol)+up_level(jlev,jg,2,jcol))+up_level(jlev,jg,3,jcol))
                sum_dn=sum_dn+((dn_level(jlev,jg,1,jcol)+dn_level(jlev,jg,2,jcol))+dn_level(jlev,jg,3,jcol))
                sum_up_clear=sum_up_clear+uc(jg,jlev,jcol)
                sum_dn_clear=sum_dn_clear+dc(jg,jlev,jcol)
              end do
              spectral(1,jspec,jlev,jcol)=sum_up
              spectral(2,jspec,jlev,jcol)=sum_dn
              spectral(3,jspec,jlev,jcol)=sum_up_clear
              spectral(4,jspec,jlev,jcol)=sum_dn_clear
            end do
          end do
        end do
        !$omp end target teams distribute parallel do
      end if
#endif
      !$acc parallel loop collapse(2) default(present) async(1)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp target teams distribute parallel do collapse(2) map(present, alloc:dn,up,dc,uc,edge)
#endif
      do jcol=jb,je
        do jg=1,ng
          edge(1,jg,jcol)=(dn(jg,1,nlev+1,jcol)+dn(jg,2,nlev+1,jcol))+dn(jg,3,nlev+1,jcol)
          edge(2,jg,jcol)=(up(jg,1,1,jcol)+up(jg,2,1,jcol))+up(jg,3,1,jcol)
          edge(3,jg,jcol)=dc(jg,nlev+1,jcol)
          edge(4,jg,jcol)=uc(jg,1,jcol)
        end do
      end do
      !$acc end parallel loop
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target teams distribute parallel do
#endif
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/download")
      if (.not. do_device_flux) then
        !$acc update host(broad,spectral,edge,deriv) async(1)
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
        !$omp target update from(broad,edge)
        if (do_spectral) then
          !$omp target update from(spectral)
        end if
        if (do_deriv) then
          !$omp target update from(deriv)
        end if
#endif
      end if
      !$acc wait(1)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/lw/output_pack")
      ! The opt-in caller owns mapped flux fields; otherwise pack on the host.
      ! Vectorize along each destination's contiguous dimension, as in SW.
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      if (do_device_flux) then
        call pack_tc_profiles(jb,je,nlev+1,4,broad,flux%lw_up,flux%lw_dn, &
             & flux%lw_up_clear,flux%lw_dn_clear)
        call pack_tc_edges(jb,je,ng,4,edge,flux%lw_dn_surf_g,flux%lw_up_toa_g, &
             & flux%lw_dn_surf_clear_g,flux%lw_up_toa_clear_g)
        if (do_spectral) call pack_tc_spectral(jb,je,nlev+1,nspec,4,spectral, &
             & flux%lw_up_band,flux%lw_dn_band,flux%lw_up_clear_band,flux%lw_dn_clear_band)
        if (do_deriv) call pack_tc_derivative(jb,je,nlev+1,size(flux%lw_derivatives,1),deriv,flux%lw_derivatives)
      else
#endif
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
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      end if
#endif
      ECRAD_PROFILE_END
      !$acc end data
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
      !$omp end target data
      deallocate(up_level,dn_level)
#endif
      ECRAD_PROFILE_START("tc/lw/release")
      deallocate(clear,top,r,t,su,sd,a,s,tc,suc,sdc,uc,dc,up,dn,part,normalization,broad,spectral,edge,deriv)
      ECRAD_PROFILE_END
    end do
    !$acc end data
#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
    !$omp end target data
    !$omp end target data
#endif
  end subroutine solver_tripleclouds_lw_block_acc

#if defined(OMPGPU) && defined(ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK) && !defined(_OPENACC)
  subroutine pack_tc_derivative(first,last,nh,nc,source,derivative)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nc
    real(jprb), intent(in) :: source(nh,first:last)
    real(jprb), intent(inout) :: derivative(nc,nh)
    integer :: jc,jl
    !$omp target teams distribute parallel do collapse(2) map(present, alloc:source,derivative)
    do jl=1,nh
      do jc=first,last
        derivative(jc,jl)=source(jl,jc)
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_derivative
#include "radiation_tripleclouds_omp_pack.h"
#include "radiation_tripleclouds_omp_diagnostics.h"
#endif
