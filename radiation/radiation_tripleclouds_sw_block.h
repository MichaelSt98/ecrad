! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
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

  ! Bounded block dispatch and diagnostics. Only final diagnostics cross back
  ! to the host; optics, adding and g-point flux profiles remain on device.
  subroutine solver_tripleclouds_sw_block_acc(nlev,first,last,config,mu,fraction, &
       & od,ssa,g,oc,sc,gc,scale,frac,v,ad_surface,a_surface,incoming,flux,do_device_flux)
    use parkind1, only : jprb
    use radiation_config, only : config_type
    use radiation_flux, only : flux_type
    use radiation_regions, only : calc_tripleclouds_cloud_flags_acc
    implicit none
    integer, intent(in) :: nlev,first,last
    type(config_type), intent(in) :: config
    type(flux_type), intent(inout) :: flux
    real(jprb), intent(in) :: mu(:),fraction(:,:)
    real(jprb), intent(in) :: od(config%n_g_sw,nlev,first:last),ssa(config%n_g_sw,nlev,first:last)
    real(jprb), intent(in) :: g(config%n_g_sw,nlev,first:last)
    real(jprb), intent(in) :: oc(config%n_bands_sw,nlev,first:last),sc(config%n_bands_sw,nlev,first:last)
    real(jprb), intent(in) :: gc(config%n_bands_sw,nlev,first:last)
    real(jprb), intent(in) :: scale(2:3,nlev,first:last),frac(3,nlev,first:last),v(3,3,nlev+1,first:last)
    real(jprb), intent(in) :: ad_surface(config%n_g_sw,first:last),a_surface(config%n_g_sw,first:last)
    real(jprb), intent(in) :: incoming(config%n_g_sw,first:last)
    integer, parameter :: NBatch=2048
    integer :: jb,je,jcol,jlev,jg,jreg,jspec,ng,nspec
    integer :: band(config%n_g_sw),spec(config%n_g_sw)
    logical, allocatable :: clear(:,:)
    logical :: do_delta,do_spectral
    logical, intent(in) :: do_device_flux
    real(jprb), allocatable :: r(:,:,:,:),t(:,:,:,:),rd(:,:,:,:),td(:,:,:,:),tt(:,:,:,:)
    real(jprb), allocatable :: a(:,:,:,:),ad(:,:,:,:),up(:,:,:,:),dn(:,:,:,:),direct(:,:,:,:)
    real(jprb), allocatable :: broad(:,:,:),spectral(:,:,:,:),surf(:,:,:),toa(:,:,:),sun_mu(:)
    real(jprb) :: sum_up,sum_dn,sum_dir,value,sum_up_clear,sum_dn_clear,sum_dir_clear
    ng=config%n_g_sw
    nspec=config%n_spec_sw
    band=config%i_band_from_reordered_g_sw
    spec=config%i_spec_from_reordered_g_sw
    do_delta=config%do_sw_delta_scaling_with_gases
    do_spectral=config%do_save_spectral_flux
    ! The wrapper normally owns the mapped fraction; plain host callers
    ! receive an ordinary per-call copy, never a persistent input cache.
    !$acc data copyin(fraction)
    do jb=first,last,NBatch
      ECRAD_PROFILE_START("tc/sw/allocate_stage")
      je=min(last,jb+NBatch-1)
      allocate(clear(0:nlev+1,jb:je))
      allocate(sun_mu(jb:je))
      sun_mu=mu(jb:je)
      allocate(r(ng,4,nlev,jb:je),t(ng,4,nlev,jb:je),rd(ng,4,nlev,jb:je))
      allocate(td(ng,4,nlev,jb:je),tt(ng,4,nlev,jb:je))
      allocate(a(ng,4,nlev+1,jb:je),ad(ng,4,nlev+1,jb:je))
      allocate(up(ng,4,nlev+1,jb:je),dn(ng,4,nlev+1,jb:je),direct(ng,4,nlev+1,jb:je))
      allocate(broad(6,nlev+1,jb:je),spectral(6,nspec,nlev+1,jb:je))
      allocate(surf(4,ng,jb:je),toa(3,ng,jb:je))
      !$acc data copyin(band,spec,sun_mu,od(:,:,jb:je),ssa(:,:,jb:je),g(:,:,jb:je), &
      !$acc oc(:,:,jb:je),sc(:,:,jb:je),gc(:,:,jb:je),scale(:,:,jb:je),frac(:,:,jb:je),v(:,:,:,jb:je), &
      !$acc ad_surface(:,jb:je),a_surface(:,jb:je),incoming(:,jb:je)) &
      !$acc create(clear,r,t,rd,td,tt,a,ad,up,dn,direct,broad,spectral,surf,toa)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/sw/device_cloud_flags")
      call calc_tripleclouds_cloud_flags_acc(nlev,jb,je,fraction,clear)
      !$acc wait(1)
      ECRAD_PROFILE_END
      call tripleclouds_block_sw_acc(ng,config%n_bands_sw,nlev,jb,je,band,sun_mu,clear, &
           & od(:,:,jb:je),ssa(:,:,jb:je),g(:,:,jb:je),oc(:,:,jb:je),sc(:,:,jb:je),gc(:,:,jb:je), &
           & scale(:,:,jb:je),frac(:,:,jb:je),v(:,:,:,jb:je),ad_surface(:,jb:je),a_surface(:,jb:je), &
           & incoming(:,jb:je),do_delta,r,t,rd,td,tt,a,ad,up,dn,direct)

      ECRAD_PROFILE_START("tc/sw/diagnostics")
      ! Preserve the CPU's region-major/g-point-major broadband summation and
      ! its direct-then-diffuse spectral accumulation. Avoid parallel reductions.
      ! As in McICA, map each independent column/level to a vector lane.
      ! Without explicit GANG VECTOR, array assignments can make NVHPC use a
      ! whole gang for each serial g-point sum, wasting most lanes.
      !$acc parallel loop gang vector collapse(2) default(present) private(jreg,jg,sum_up,sum_dn,sum_dir)
      do jcol=jb,je
        do jlev=1,nlev+1
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          sum_dir=0.0_jprb
          !$acc loop seq
          do jreg=1,3
            !$acc loop seq
            do jg=1,ng
              sum_up=sum_up+up(jg,jreg,jlev,jcol)
              sum_dn=sum_dn+dn(jg,jreg,jlev,jcol)
              sum_dir=sum_dir+direct(jg,jreg,jlev,jcol)
            end do
          end do
          broad(1,jlev,jcol)=sum_up
          broad(2,jlev,jcol)=sun_mu(jcol)*sum_dir+sum_dn
          broad(3,jlev,jcol)=sun_mu(jcol)*sum_dir
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          sum_dir=0.0_jprb
          !$acc loop seq
          do jg=1,ng
            sum_up=sum_up+up(jg,4,jlev,jcol)
            sum_dn=sum_dn+dn(jg,4,jlev,jcol)
            sum_dir=sum_dir+direct(jg,4,jlev,jcol)
          end do
          broad(4,jlev,jcol)=sum_up
          broad(5,jlev,jcol)=sun_mu(jcol)*sum_dir+sum_dn
          broad(6,jlev,jcol)=sun_mu(jcol)*sum_dir
        end do
      end do
      !$acc end parallel loop
      ! Independent spectral bins use scalar accumulators rather than repeated
      ! dynamically indexed global read/modify/write operations. Keep g-point
      ! order within each bin, including direct scaling BEFORE diffuse sums.
      ! Splitting broadband/spectral work also shortens register live ranges.
      !$acc parallel loop gang vector collapse(3) default(present) &
      !$acc private(jg,sum_up,sum_dn,sum_dir,value,sum_up_clear,sum_dn_clear,sum_dir_clear)
      do jcol=jb,je
        do jlev=1,nlev+1
          do jspec=1,nspec
            sum_up=0.0_jprb
            sum_dn=0.0_jprb
            sum_dir=0.0_jprb
            sum_up_clear=0.0_jprb
            sum_dn_clear=0.0_jprb
            sum_dir_clear=0.0_jprb
            if (do_spectral) then
              !$acc loop seq
              do jg=1,ng
                if (spec(jg) /= jspec) cycle
                value=(up(jg,1,jlev,jcol)+up(jg,2,jlev,jcol))+up(jg,3,jlev,jcol)
                sum_up=sum_up+value
                value=(direct(jg,1,jlev,jcol)+direct(jg,2,jlev,jcol))+direct(jg,3,jlev,jcol)
                sum_dir=sum_dir+value
                sum_up_clear=sum_up_clear+up(jg,4,jlev,jcol)
                sum_dir_clear=sum_dir_clear+direct(jg,4,jlev,jcol)
              end do
              sum_dir=sun_mu(jcol)*sum_dir
              sum_dir_clear=sun_mu(jcol)*sum_dir_clear
              sum_dn=sum_dir
              sum_dn_clear=sum_dir_clear
              !$acc loop seq
              do jg=1,ng
                if (spec(jg) /= jspec) cycle
                value=(dn(jg,1,jlev,jcol)+dn(jg,2,jlev,jcol))+dn(jg,3,jlev,jcol)
                sum_dn=sum_dn+value
                sum_dn_clear=sum_dn_clear+dn(jg,4,jlev,jcol)
              end do
            end if
            spectral(1,jspec,jlev,jcol)=sum_up
            spectral(2,jspec,jlev,jcol)=sum_dn
            spectral(3,jspec,jlev,jcol)=sum_dir
            spectral(4,jspec,jlev,jcol)=sum_up_clear
            spectral(5,jspec,jlev,jcol)=sum_dn_clear
            spectral(6,jspec,jlev,jcol)=sum_dir_clear
          end do
        end do
      end do
      !$acc end parallel loop
      !$acc parallel loop collapse(2) default(present)
      do jcol=jb,je
        do jg=1,ng
          surf(1,jg,jcol)=(dn(jg,1,nlev+1,jcol)+dn(jg,2,nlev+1,jcol))+dn(jg,3,nlev+1,jcol)
          surf(2,jg,jcol)=sun_mu(jcol)*((direct(jg,1,nlev+1,jcol)+direct(jg,2,nlev+1,jcol)) &
               & +direct(jg,3,nlev+1,jcol))
          surf(3,jg,jcol)=dn(jg,4,nlev+1,jcol)
          surf(4,jg,jcol)=sun_mu(jcol)*direct(jg,4,nlev+1,jcol)
          toa(1,jg,jcol)=(up(jg,1,1,jcol)+up(jg,2,1,jcol))+up(jg,3,1,jcol)
          toa(2,jg,jcol)=0.0_jprb
          if (sun_mu(jcol) >= 1.0e-10_jprb) toa(2,jg,jcol)=sun_mu(jcol)*direct(jg,4,1,jcol)
          toa(3,jg,jcol)=up(jg,4,1,jcol)
        end do
      end do
      !$acc end parallel loop
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/sw/download")
      if (.not. do_device_flux) then
        !$acc update host(broad,spectral,surf,toa)
      end if
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/sw/output_pack")
      ! The opt-in caller owns mapped flux fields; otherwise pack on the host.
      ! Match each destination's contiguous dimensions, rather than assigning
      ! a gang to a column and vectorizing sections with strided output stores.
      !$acc parallel loop gang vector collapse(2) default(present) if(do_device_flux)
      do jlev=1,nlev+1
        do jcol=jb,je
          flux%sw_up(jcol,jlev)=broad(1,jlev,jcol)
          flux%sw_dn(jcol,jlev)=broad(2,jlev,jcol)
          if (associated(flux%sw_dn_direct)) flux%sw_dn_direct(jcol,jlev)=broad(3,jlev,jcol)
          if (config%do_clear) then
            flux%sw_up_clear(jcol,jlev)=broad(4,jlev,jcol)
            flux%sw_dn_clear(jcol,jlev)=broad(5,jlev,jcol)
            if (associated(flux%sw_dn_direct_clear)) flux%sw_dn_direct_clear(jcol,jlev)=broad(6,jlev,jcol)
          end if
        end do
      end do
      !$acc end parallel loop
      !$acc parallel loop gang vector collapse(2) default(present) if(do_device_flux)
      do jcol=jb,je
        do jg=1,ng
          flux%sw_up_toa_g(jg,jcol)=toa(1,jg,jcol)
          flux%sw_dn_toa_g(jg,jcol)=toa(2,jg,jcol)
          flux%sw_dn_diffuse_surf_g(jg,jcol)=surf(1,jg,jcol)
          flux%sw_dn_direct_surf_g(jg,jcol)=surf(2,jg,jcol)
          if (config%do_clear) then
            flux%sw_up_toa_clear_g(jg,jcol)=toa(3,jg,jcol)
            flux%sw_dn_diffuse_surf_clear_g(jg,jcol)=surf(3,jg,jcol)
            flux%sw_dn_direct_surf_clear_g(jg,jcol)=surf(4,jg,jcol)
          end if
        end do
      end do
      !$acc end parallel loop
      if (do_spectral) then
        !$acc parallel loop gang vector collapse(3) default(present) if(do_device_flux)
        do jlev=1,nlev+1
          do jcol=jb,je
            do jspec=1,nspec
              flux%sw_up_band(jspec,jcol,jlev)=spectral(1,jspec,jlev,jcol)
              flux%sw_dn_band(jspec,jcol,jlev)=spectral(2,jspec,jlev,jcol)
              if (associated(flux%sw_dn_direct_band)) &
                   & flux%sw_dn_direct_band(jspec,jcol,jlev)=spectral(3,jspec,jlev,jcol)
              if (config%do_clear) then
                flux%sw_up_clear_band(jspec,jcol,jlev)=spectral(4,jspec,jlev,jcol)
                flux%sw_dn_clear_band(jspec,jcol,jlev)=spectral(5,jspec,jlev,jcol)
                if (associated(flux%sw_dn_direct_clear_band)) &
                     & flux%sw_dn_direct_clear_band(jspec,jcol,jlev)=spectral(6,jspec,jlev,jcol)
              end if
            end do
          end do
        end do
        !$acc end parallel loop
      end if
      ECRAD_PROFILE_END
      !$acc end data
      ECRAD_PROFILE_START("tc/sw/release")
      deallocate(clear,sun_mu,r,t,rd,td,tt,a,ad,up,dn,direct,broad,spectral,surf,toa)
      ECRAD_PROFILE_END
    end do
    !$acc end data
  end subroutine solver_tripleclouds_sw_block_acc

#ifdef ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW
#ifndef _OPENMP
#error "ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW requires OpenMP"
#endif
  ! OpenMP block kernels, with sequential vertical traversal as in OpenACC.
  ! Work arrays are owned by the caller's synchronous target data region.
  subroutine tripleclouds_block_sw_omp(ng,nband,nlev,first,last,band,mu,clear, &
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
    !$omp target teams distribute parallel do collapse(3) &
    !$omp& private(jreg,iband,ot,st,gt,scatter,cloud_scatter,f)
    do jcol=first,last
      do jlev=1,nlev
        do jg=1,ng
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
    !$omp end target teams distribute parallel do

    ECRAD_PROFILE_END
    ECRAD_PROFILE_START("tc/sw/adding_sweep_fused")
    !$omp target teams distribute parallel do collapse(2) &
    !$omp& private(jlev,jreg,jreg2,inverse,below,below_direct,diff,beam,mapped_diff,mapped_beam)
    do jcol=first,last
      do jg=1,ng
        ! The night branch has no incident beam or diffuse source. Its
        ! optical properties would only propagate zeros in both sweeps.
        if (mu(jcol) < 1.0e-10_jprb) then
          do jlev=1,nlev+1
            up(jg,:,jlev,jcol)=0.0_jprb
            dn(jg,:,jlev,jcol)=0.0_jprb
            direct(jg,:,jlev,jcol)=0.0_jprb
          end do
          cycle
        end if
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
        do jlev=nlev,1,-1
          below=0.0_jprb
          below_direct=0.0_jprb
          do jreg=1,4
            if (jreg == 1 .or. jreg == 4 .or. .not. clear(jlev,jcol)) then
              inverse=1.0_jprb/(1.0_jprb-a(jg,jreg,jlev+1,jcol)*r(jg,jreg,jlev,jcol))
              below(jreg)=r(jg,jreg,jlev,jcol)+t(jg,jreg,jlev,jcol)*t(jg,jreg,jlev,jcol) &
                   & *a(jg,jreg,jlev+1,jcol)*inverse
              below_direct(jreg)=rd(jg,jreg,jlev,jcol)+(tt(jg,jreg,jlev,jcol)*ad(jg,jreg,jlev+1,jcol) &
                   & +td(jg,jreg,jlev,jcol)*a(jg,jreg,jlev+1,jcol))*t(jg,jreg,jlev,jcol)*inverse
            end if
          end do
          do jreg=1,4
            a(jg,jreg,jlev,jcol)=below(jreg)
            ad(jg,jreg,jlev,jcol)=below_direct(jreg)
            if (jreg <= 3 .and. .not. (clear(jlev,jcol) .and. clear(jlev-1,jcol))) then
              a(jg,jreg,jlev,jcol)=0.0_jprb
              ad(jg,jreg,jlev,jcol)=0.0_jprb
              do jreg2=1,3
                a(jg,jreg,jlev,jcol)=a(jg,jreg,jlev,jcol)+below(jreg2)*v(jreg2,jreg,jlev,jcol)
                ad(jg,jreg,jlev,jcol)=ad(jg,jreg,jlev,jcol)+below_direct(jreg2)*v(jreg2,jreg,jlev,jcol)
              end do
            end if
          end do
        end do
        diff=0.0_jprb
        do jreg=1,4
          beam(jreg)=incoming(jg,jcol)
          if (jreg <= 3) beam(jreg)=beam(jreg)*frac(jreg,1,jcol)
          if (mu(jcol) < 1.0e-10_jprb) beam(jreg)=0.0_jprb
          dn(jg,jreg,1,jcol)=0.0_jprb
          direct(jg,jreg,1,jcol)=beam(jreg)
          up(jg,jreg,1,jcol)=beam(jreg)*ad(jg,jreg,1,jcol)
        end do
        do jlev=1,nlev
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
            do jreg=1,3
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
    !$omp end target teams distribute parallel do
    ECRAD_PROFILE_END
  end subroutine tripleclouds_block_sw_omp


  subroutine solver_tripleclouds_sw_block_omp(nlev,first,last,config,mu,fraction, &
       & od,ssa,g,oc,sc,gc,scale,frac,v,ad_surface,a_surface,incoming,flux,do_device_flux)
    use parkind1, only : jprb
    use radiation_config, only : config_type
    use radiation_flux, only : flux_type
    implicit none
    integer, intent(in) :: nlev,first,last
    type(config_type), intent(in) :: config
    type(flux_type), intent(inout) :: flux
    real(jprb), intent(in) :: mu(:),fraction(:,:)
    real(jprb), intent(in) :: od(config%n_g_sw,nlev,first:last),ssa(config%n_g_sw,nlev,first:last)
    real(jprb), intent(in) :: g(config%n_g_sw,nlev,first:last)
    real(jprb), intent(in) :: oc(config%n_bands_sw,nlev,first:last),sc(config%n_bands_sw,nlev,first:last)
    real(jprb), intent(in) :: gc(config%n_bands_sw,nlev,first:last)
    real(jprb), intent(in) :: scale(2:3,nlev,first:last),frac(3,nlev,first:last),v(3,3,nlev+1,first:last)
    real(jprb), intent(in) :: ad_surface(config%n_g_sw,first:last),a_surface(config%n_g_sw,first:last)
    real(jprb), intent(in) :: incoming(config%n_g_sw,first:last)
    integer, parameter :: NBatch=2048
    integer :: jb,je,jcol,jlev,jg,jreg,jspec,ng,nspec,jpoint
    integer :: band(config%n_g_sw),spec(config%n_g_sw)
    integer :: offset(config%n_spec_sw+1),points(config%n_g_sw)
    logical, allocatable :: clear(:,:)
    logical :: do_delta,do_spectral
    logical, intent(in) :: do_device_flux
    real(jprb), allocatable :: r(:,:,:,:),t(:,:,:,:),rd(:,:,:,:),td(:,:,:,:),tt(:,:,:,:)
    real(jprb), allocatable :: a(:,:,:,:),ad(:,:,:,:),up(:,:,:,:),dn(:,:,:,:),direct(:,:,:,:)
    real(jprb), allocatable :: up_level(:,:,:,:),dn_level(:,:,:,:),direct_level(:,:,:,:)
    real(jprb), allocatable :: broad(:,:,:),spectral(:,:,:,:),surf(:,:,:),toa(:,:,:),sun_mu(:)
    real(jprb) :: sum_up,sum_dn,sum_dir,value,sum_up_clear,sum_dn_clear,sum_dir_clear
    ng=config%n_g_sw
    nspec=config%n_spec_sw
    band=config%i_band_from_reordered_g_sw
    spec=0
    if (config%do_save_spectral_flux) spec=config%i_spec_from_reordered_g_sw
    do_delta=config%do_sw_delta_scaling_with_gases
    do_spectral=config%do_save_spectral_flux
    call tc_spectral_indices(ng,nspec,spec,offset,points)
    ! The wrapper normally owns the mapped fraction; plain host callers
    ! receive an ordinary per-call copy, never a persistent input cache.
    !$omp target data map(to:fraction,mu,band,offset,points,od,ssa,g,oc,sc,gc,scale,frac,v,ad_surface,a_surface,incoming)
    do jb=first,last,NBatch
      ECRAD_PROFILE_START("tc/sw/allocate_stage")
      je=min(last,jb+NBatch-1)
      allocate(clear(0:nlev+1,jb:je))
      allocate(sun_mu(jb:je))
      allocate(r(ng,4,nlev,jb:je),t(ng,4,nlev,jb:je),rd(ng,4,nlev,jb:je))
      allocate(td(ng,4,nlev,jb:je),tt(ng,4,nlev,jb:je))
      allocate(a(ng,4,nlev+1,jb:je),ad(ng,4,nlev+1,jb:je))
      allocate(up(ng,4,nlev+1,jb:je),dn(ng,4,nlev+1,jb:je),direct(ng,4,nlev+1,jb:je))
      allocate(up_level(nlev+1,ng,4,jb:je),dn_level(nlev+1,ng,4,jb:je),direct_level(nlev+1,ng,4,jb:je))
      allocate(broad(6,nlev+1,jb:je),spectral(6,max(1,nspec),nlev+1,jb:je))
      allocate(surf(4,ng,jb:je),toa(3,ng,jb:je))
      !$omp target data map(alloc:sun_mu,clear,r,t,rd,td,tt,a,ad,up,dn,direct,broad,spectral,surf,toa) &
      !$omp& map(alloc:up_level,dn_level,direct_level)
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/sw/device_cloud_flags")
      !$omp target teams distribute parallel do collapse(2)
      do jcol=jb,je
        do jlev=0,nlev+1
          if (jlev == 0 .or. jlev == nlev+1) then
            clear(jlev,jcol)=.true.
            if (jlev == 0) sun_mu(jcol)=mu(jcol)
          else
            clear(jlev,jcol)=fraction(jcol,jlev) <= 0.0_jprb
          end if
        end do
      end do
      !$omp end target teams distribute parallel do
      ECRAD_PROFILE_END
      call tripleclouds_block_sw_omp(ng,config%n_bands_sw,nlev,jb,je,band,sun_mu,clear, &
           & od(:,:,jb:je),ssa(:,:,jb:je),g(:,:,jb:je),oc(:,:,jb:je),sc(:,:,jb:je),gc(:,:,jb:je), &
           & scale(:,:,jb:je),frac(:,:,jb:je),v(:,:,:,jb:je),ad_surface(:,jb:je),a_surface(:,jb:je), &
           & incoming(:,jb:je),do_delta,r,t,rd,td,tt,a,ad,up,dn,direct)

      ECRAD_PROFILE_START("tc/sw/diagnostics")
      call tc_transpose_profiles(ng,4,nlev+1,jb,je,up,dn,up_level,dn_level,direct,direct_level)
      ! Preserve the CPU's region-major/g-point-major broadband summation and
      ! its direct-then-diffuse spectral accumulation. Avoid parallel reductions.
      ! As in McICA, map each independent column/level to a vector lane.
      ! Without explicit GANG VECTOR, array assignments can make NVHPC use a
      ! whole gang for each serial g-point sum, wasting most lanes.
      !$omp target teams distribute parallel do collapse(2) private(jreg,jg,sum_up,sum_dn,sum_dir)
      do jcol=jb,je
        do jlev=1,nlev+1
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          sum_dir=0.0_jprb
          do jreg=1,3
            do jg=1,ng
              sum_up=sum_up+up_level(jlev,jg,jreg,jcol)
              sum_dn=sum_dn+dn_level(jlev,jg,jreg,jcol)
              sum_dir=sum_dir+direct_level(jlev,jg,jreg,jcol)
            end do
          end do
          broad(1,jlev,jcol)=sum_up
          broad(2,jlev,jcol)=sun_mu(jcol)*sum_dir+sum_dn
          broad(3,jlev,jcol)=sun_mu(jcol)*sum_dir
          sum_up=0.0_jprb
          sum_dn=0.0_jprb
          sum_dir=0.0_jprb
          do jg=1,ng
            sum_up=sum_up+up_level(jlev,jg,4,jcol)
            sum_dn=sum_dn+dn_level(jlev,jg,4,jcol)
            sum_dir=sum_dir+direct_level(jlev,jg,4,jcol)
          end do
          broad(4,jlev,jcol)=sum_up
          broad(5,jlev,jcol)=sun_mu(jcol)*sum_dir+sum_dn
          broad(6,jlev,jcol)=sun_mu(jcol)*sum_dir
        end do
      end do
      !$omp end target teams distribute parallel do
      ! Independent spectral bins use scalar accumulators rather than repeated
      ! dynamically indexed global read/modify/write operations. Keep g-point
      ! order within each bin, including direct scaling BEFORE diffuse sums.
      ! Splitting broadband/spectral work also shortens register live ranges.
      if (do_spectral) then
      !$omp target teams distribute parallel do collapse(3) &
      !$omp& private(jpoint,jg,sum_up,sum_dn,sum_dir,value,sum_up_clear,sum_dn_clear,sum_dir_clear)
      do jcol=jb,je
        do jspec=1,nspec
          do jlev=1,nlev+1
            sum_up=0.0_jprb
            sum_dn=0.0_jprb
            sum_dir=0.0_jprb
            sum_up_clear=0.0_jprb
            sum_dn_clear=0.0_jprb
            sum_dir_clear=0.0_jprb
              do jpoint=offset(jspec),offset(jspec+1)-1
                jg=points(jpoint)
                value=(up_level(jlev,jg,1,jcol)+up_level(jlev,jg,2,jcol))+up_level(jlev,jg,3,jcol)
                sum_up=sum_up+value
                value=(direct_level(jlev,jg,1,jcol)+direct_level(jlev,jg,2,jcol))+direct_level(jlev,jg,3,jcol)
                sum_dir=sum_dir+value
                sum_up_clear=sum_up_clear+up_level(jlev,jg,4,jcol)
                sum_dir_clear=sum_dir_clear+direct_level(jlev,jg,4,jcol)
              end do
              sum_dir=sun_mu(jcol)*sum_dir
              sum_dir_clear=sun_mu(jcol)*sum_dir_clear
              sum_dn=sum_dir
              sum_dn_clear=sum_dir_clear
              do jpoint=offset(jspec),offset(jspec+1)-1
                jg=points(jpoint)
                value=(dn_level(jlev,jg,1,jcol)+dn_level(jlev,jg,2,jcol))+dn_level(jlev,jg,3,jcol)
                sum_dn=sum_dn+value
                sum_dn_clear=sum_dn_clear+dn_level(jlev,jg,4,jcol)
              end do
            spectral(1,jspec,jlev,jcol)=sum_up
            spectral(2,jspec,jlev,jcol)=sum_dn
            spectral(3,jspec,jlev,jcol)=sum_dir
            spectral(4,jspec,jlev,jcol)=sum_up_clear
            spectral(5,jspec,jlev,jcol)=sum_dn_clear
            spectral(6,jspec,jlev,jcol)=sum_dir_clear
          end do
        end do
      end do
      !$omp end target teams distribute parallel do
      end if
      !$omp target teams distribute parallel do collapse(2)
      do jcol=jb,je
        do jg=1,ng
          surf(1,jg,jcol)=(dn(jg,1,nlev+1,jcol)+dn(jg,2,nlev+1,jcol))+dn(jg,3,nlev+1,jcol)
          surf(2,jg,jcol)=sun_mu(jcol)*((direct(jg,1,nlev+1,jcol)+direct(jg,2,nlev+1,jcol)) &
               & +direct(jg,3,nlev+1,jcol))
          surf(3,jg,jcol)=dn(jg,4,nlev+1,jcol)
          surf(4,jg,jcol)=sun_mu(jcol)*direct(jg,4,nlev+1,jcol)
          toa(1,jg,jcol)=(up(jg,1,1,jcol)+up(jg,2,1,jcol))+up(jg,3,1,jcol)
          toa(2,jg,jcol)=0.0_jprb
          if (sun_mu(jcol) >= 1.0e-10_jprb) toa(2,jg,jcol)=sun_mu(jcol)*direct(jg,4,1,jcol)
          toa(3,jg,jcol)=up(jg,4,1,jcol)
        end do
      end do
      !$omp end target teams distribute parallel do
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/sw/download")
      if (.not. do_device_flux) then
        !$omp target update from(broad,surf,toa)
        if (do_spectral) then
          !$omp target update from(spectral)
        end if
      end if
      ECRAD_PROFILE_END
      ECRAD_PROFILE_START("tc/sw/output_pack")
      if (do_device_flux) then
        call pack_tc_profiles(jb,je,nlev+1,6,broad,flux%sw_up,flux%sw_dn, &
             & flux%sw_up_clear,flux%sw_dn_clear,flux%sw_dn_direct,flux%sw_dn_direct_clear)
        call pack_tc_edges(jb,je,ng,4,surf,flux%sw_dn_diffuse_surf_g,flux%sw_dn_direct_surf_g, &
             & flux%sw_dn_diffuse_surf_clear_g,flux%sw_dn_direct_surf_clear_g)
        call pack_tc_edges(jb,je,ng,3,toa,flux%sw_up_toa_g,flux%sw_dn_toa_g,flux%sw_up_toa_clear_g)
        if (do_spectral) call pack_tc_spectral(jb,je,nlev+1,nspec,6,spectral, &
             & flux%sw_up_band,flux%sw_dn_band,flux%sw_up_clear_band,flux%sw_dn_clear_band, &
             & flux%sw_dn_direct_band,flux%sw_dn_direct_clear_band)
      else
      do jlev=1,nlev+1
        do jcol=jb,je
          flux%sw_up(jcol,jlev)=broad(1,jlev,jcol)
          flux%sw_dn(jcol,jlev)=broad(2,jlev,jcol)
          if (associated(flux%sw_dn_direct)) flux%sw_dn_direct(jcol,jlev)=broad(3,jlev,jcol)
          if (config%do_clear) then
            flux%sw_up_clear(jcol,jlev)=broad(4,jlev,jcol)
            flux%sw_dn_clear(jcol,jlev)=broad(5,jlev,jcol)
            if (associated(flux%sw_dn_direct_clear)) flux%sw_dn_direct_clear(jcol,jlev)=broad(6,jlev,jcol)
          end if
        end do
      end do
      do jcol=jb,je
        do jg=1,ng
          flux%sw_up_toa_g(jg,jcol)=toa(1,jg,jcol)
          flux%sw_dn_toa_g(jg,jcol)=toa(2,jg,jcol)
          flux%sw_dn_diffuse_surf_g(jg,jcol)=surf(1,jg,jcol)
          flux%sw_dn_direct_surf_g(jg,jcol)=surf(2,jg,jcol)
          if (config%do_clear) then
            flux%sw_up_toa_clear_g(jg,jcol)=toa(3,jg,jcol)
            flux%sw_dn_diffuse_surf_clear_g(jg,jcol)=surf(3,jg,jcol)
            flux%sw_dn_direct_surf_clear_g(jg,jcol)=surf(4,jg,jcol)
          end if
        end do
      end do
      if (do_spectral) then
        do jlev=1,nlev+1
          do jcol=jb,je
            do jspec=1,nspec
              flux%sw_up_band(jspec,jcol,jlev)=spectral(1,jspec,jlev,jcol)
              flux%sw_dn_band(jspec,jcol,jlev)=spectral(2,jspec,jlev,jcol)
              if (associated(flux%sw_dn_direct_band)) &
                   & flux%sw_dn_direct_band(jspec,jcol,jlev)=spectral(3,jspec,jlev,jcol)
              if (config%do_clear) then
                flux%sw_up_clear_band(jspec,jcol,jlev)=spectral(4,jspec,jlev,jcol)
                flux%sw_dn_clear_band(jspec,jcol,jlev)=spectral(5,jspec,jlev,jcol)
                if (associated(flux%sw_dn_direct_clear_band)) &
                     & flux%sw_dn_direct_clear_band(jspec,jcol,jlev)=spectral(6,jspec,jlev,jcol)
              end if
            end do
          end do
        end do
      end if
      end if
      ECRAD_PROFILE_END
      !$omp end target data
      ECRAD_PROFILE_START("tc/sw/release")
      deallocate(clear,sun_mu,r,t,rd,td,tt,a,ad,up,dn,direct,broad,spectral,surf,toa)
      deallocate(up_level,dn_level,direct_level)
      ECRAD_PROFILE_END
    end do
    !$omp end target data
  end subroutine solver_tripleclouds_sw_block_omp
#include "radiation_tripleclouds_omp_pack.h"
#include "radiation_tripleclouds_omp_diagnostics.h"
#endif
