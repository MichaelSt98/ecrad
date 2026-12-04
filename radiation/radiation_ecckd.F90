! radiation_ecckd.F90 - ecCKD generalized gas optics model
!
! (C) Copyright 2020- ECMWF.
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
! License: see the COPYING file for details
!

#include "ecrad_config.h"

module radiation_ecckd

  use parkind1, only : jprb
  use radiation_gas_constants
  use radiation_ecckd_gas
  use radiation_spectral_definition, only : spectral_definition_type

  implicit none

  public

  !---------------------------------------------------------------------
  ! This derived type contains all the data needed to describe a
  ! correlated k-distribution gas optics model created using the ecCKD
  ! tool
  type ckd_model_type

    ! Gas information

    ! Number of gases
    integer :: ngas = 0
    ! Array of individual-gas data objects
    type(ckd_gas_type), allocatable :: single_gas(:)
    ! Mapping from the "gas codes" in the radiation_gas_constants
    ! module to an index to the single_gas array, where zero means gas
    ! not present (or part of a composite gas)
    integer :: i_gas_mapping(0:NMaxGases)

    ! Coordinates of main look-up table for absorption coeffts

    ! Number of pressure and temperature points
    integer :: npress = 0
    integer :: ntemp  = 0
    ! Natural logarithm of first (lowest) pressure (Pa) and increment
    real(jprb) :: log_pressure1, d_log_pressure
    ! First temperature profile (K), dimensioned (npress)
    real(jprb), allocatable :: temperature1(:)
    ! Temperature increment (K)
    real(jprb) :: d_temperature

    ! Look-up table for Planck function

    ! Number of entries
    integer :: nplanck = 0
    ! Temperature of first element of look-up table and increment (K)
    real(jprb) :: temperature1_planck
    real(jprb) :: d_temperature_planck
    ! Planck function (black body flux into a horizontal plane) in W
    ! m-2, dimensioned (ng,nplanck)
    real(jprb), allocatable :: planck_function(:,:)

    ! Normalized solar irradiance in each g point, dimensioned (ng)
    real(jprb), allocatable :: norm_solar_irradiance(:)

    ! Normalized amplitude of variations in the solar irradiance
    ! through the solar cycle in each g point, dimensioned (ng).
    ! Since the user always provides the solar irradiance SI
    ! integrated across the spectrum, this variable must sum to zero:
    ! this ensures that the solar irradiance in each g-point is
    ! SSI=SI*(norm_solar_irradiance +
    ! A*norm_amplitude_solar_irradiance) for any A, where A denotes
    ! the amplitude of deviations from the mean solar spectrum,
    ! typically between -1.0 and 1.0 and provided by
    ! single_level%solar_spectral_multiplier.
    real(jprb), allocatable :: norm_amplitude_solar_irradiance(:)
    
    ! Rayleigh molar scattering coefficient in m2 mol-1 in each g
    ! point
    real(jprb), allocatable :: rayleigh_molar_scat(:)

    ! ! Spectral mapping of g points

    ! ! Number of wavenumber intervals
    ! integer :: nwav = 0

    ! Number of k terms / g points
    integer :: ng   = 0

    ! Spectral definition describing bands and g points
    type(spectral_definition_type) :: spectral_def

    ! Shortwave: true, longwave: false
    logical :: is_sw

#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
    ! Immutable packed coefficient storage, owned by create/delete_device.
    ! A running table offset replaces device traversal of allocatable
    ! components of single_gas(:); g-point remains the contiguous dimension.
    real(jprb), allocatable :: omp_abs(:,:,:,:), omp_gas_parameters(:,:), omp_ray(:)
    integer, allocatable :: omp_gas_indices(:,:)
#endif

  contains

    procedure :: read => read_ckd_model
    procedure :: read_spectral_solar_cycle
! Vectorized version of the optical depth look-up performs better on
! NEC, but slower on x86
#ifdef DWD_VECTOR_OPTIMIZATIONS
    procedure :: calc_optical_depth => calc_optical_depth_ckd_model_vec
#else
    procedure :: calc_optical_depth => calc_optical_depth_ckd_model
#endif
    procedure :: print => print_ckd_model
    procedure :: calc_planck_function
    procedure :: calc_planck_function_acc
    procedure :: calc_planck_function_omp
    procedure :: calc_incoming_sw_acc
    procedure :: calc_optical_depth_acc
    procedure :: calc_optical_depth_omp
#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
    procedure, private :: pack_omp_tables
    procedure :: calc_optical_depth_resident_omp
    procedure :: calc_planck_resident_omp
    procedure :: calc_solar_resident_omp
#endif
    procedure :: calc_incoming_sw
    procedure :: create_device => create_device_ckd_model
    procedure :: delete_device => delete_device_ckd_model
!    procedure :: deallocate => deallocate_ckd_model

  end type ckd_model_type


contains

#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
  subroutine calc_optical_depth_resident_omp(this,ncol,nlev,first,last,nmaxgas, &
       & pressure,temperature,mixing,scaling,depth,do_rayleigh,rayleigh)
    use radiation_constants, only : AccelDueToGravity
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: ncol,nlev,first,last,nmaxgas
    real(jprb), intent(in) :: pressure(ncol,nlev+1),temperature(first:last,nlev)
    real(jprb), intent(in) :: mixing(ncol,nlev,nmaxgas),scaling(nmaxgas)
    real(jprb), intent(out) :: depth(this%ng,nlev,first:last)
    logical, intent(in) :: do_rayleigh
    ! LW supplies a mapped one-element placeholder. AFAR can try to map the
    ! full explicit extent of an absent optional dummy, even behind PRESENT.
    real(jprb), intent(out) :: rayleigh(:,:,first:)
    real(jprb), parameter :: multiplier0=1.0_jprb/(AccelDueToGravity*0.001_jprb*AirMolarMass)
    integer :: ng,ngas,np,nt,jc,jl,jg,jgas,ig,ip,it,ic,k,nc,mode
    real(jprb) :: lp,dp,dt,pidx,tidx,cidx,pw1,pw2,tw1,tw2,cw1,cw2,concentration
    real(jprb) :: p1,p2,amount,scaled,base,od
    ng=this%ng
    ngas=this%ngas
    np=this%npress
    nt=this%ntemp
    lp=this%log_pressure1
    dp=this%d_log_pressure
    dt=this%d_temperature
    associate(table=>this%omp_abs, indices=>this%omp_gas_indices, &
         & params=>this%omp_gas_parameters, tref=>this%temperature1, ray=>this%omp_ray)
      ! This mirrors the OpenACC per-cell gas loop. No per-gas launches or
      ! intermediate optical depth transfers, including the SW Rayleigh sum.
      !$omp target teams distribute parallel do collapse(3) &
      !$omp& map(present, alloc:pressure,temperature,mixing,table,indices,params,tref,depth,ray,rayleigh) &
      !$omp& map(to:scaling) private(jgas,ig,ip,it,ic,k,nc,mode,pidx,tidx,cidx,pw1,pw2,tw1,tw2,cw1,cw2, &
      !$omp& concentration,p1,p2,amount,scaled,base,od)
      do jc=first,last
        do jl=1,nlev
          do jg=1,ng
            p1=pressure(jc,jl)
            p2=pressure(jc,jl+1)
            pidx=1.0_jprb+max(0.0_jprb,min((log(0.5_jprb*(p1+p2))-lp)/dp,np-1.0001_jprb))
            ip=int(pidx)
            pw2=pidx-ip
            pw1=1.0_jprb-pw2
            tidx=(temperature(jc,jl)-(pw1*tref(ip)+pw2*tref(ip+1)))/dt
            tidx=1.0_jprb+max(0.0_jprb,min(tidx,nt-1.0001_jprb))
            it=int(tidx)
            tw2=tidx-it
            tw1=1.0_jprb-tw2
            base=multiplier0*(p2-p1)
            od=0.0_jprb
            do jgas=1,ngas
              ig=indices(1,jgas)
              mode=indices(2,jgas)
              k=indices(3,jgas)
              nc=indices(4,jgas)
              amount=base
              if (ig > 0) then
                concentration=mixing(jc,jl,ig)
                scaled=concentration*scaling(ig)
                select case(mode)
                case(IConcDependenceLinear,IConcDependenceLUT)
                  amount=base*concentration*scaling(ig)
                case(IConcDependenceRelativeLinear)
                  amount=base*(scaled-params(1,jgas))
                end select
              end if
              if (mode == IConcDependenceLUT) then
                cidx=(log(max(scaled,exp(params(2,jgas))))-params(2,jgas))/params(3,jgas)
                cidx=1.0_jprb+max(0.0_jprb,min(cidx,nc-1.0001_jprb))
                ic=int(cidx)
                cw2=cidx-ic
                cw1=1.0_jprb-cw2
                k=k+ic-1
                od=od+amount*((cw1*tw1*pw1)*table(jg,ip,it,k) &
                     &       +(cw1*tw1*pw2)*table(jg,ip+1,it,k) &
                     &       +(cw1*tw2*pw1)*table(jg,ip,it+1,k) &
                     &       +(cw1*tw2*pw2)*table(jg,ip+1,it+1,k) &
                     &       +(cw2*tw1*pw1)*table(jg,ip,it,k+1) &
                     &       +(cw2*tw1*pw2)*table(jg,ip+1,it,k+1) &
                     &       +(cw2*tw2*pw1)*table(jg,ip,it+1,k+1) &
                     &       +(cw2*tw2*pw2)*table(jg,ip+1,it+1,k+1))
              else
                od=od+amount*(tw1*(pw1*table(jg,ip,it,k)+pw2*table(jg,ip+1,it,k)) &
                     &       +tw2*(pw1*table(jg,ip,it+1,k)+pw2*table(jg,ip+1,it+1,k)))
              end if
            end do
            od=max(0.0_jprb,od)
            if (do_rayleigh) then
              amount=base*ray(jg)
              od=od+amount
              rayleigh(jg,jl,jc)=amount/od
            end if
            depth(jg,jl,jc)=od
          end do
        end do
      end do
      !$omp end target teams distribute parallel do
    end associate
  end subroutine calc_optical_depth_resident_omp

  subroutine calc_planck_resident_omp(this,ncol,nlev,first,last,temperature,skin,albedo,planck,emission)
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: ncol,nlev,first,last
    real(jprb), intent(in) :: temperature(ncol,nlev+1),skin(ncol),albedo(this%ng,first:last)
    real(jprb), intent(out) :: planck(this%ng,nlev+1,first:last),emission(this%ng,first:last)
    integer :: jc,jl,jg,it,ng,nt
    real(jprb) :: t0,inv_dt,t,idx,w,value
    ng=this%ng
    nt=this%nplanck
    t0=this%temperature1_planck
    inv_dt=1.0_jprb/this%d_temperature_planck
    associate(table=>this%planck_function)
      !$omp target teams distribute parallel do collapse(3) &
      !$omp& map(present, alloc:temperature,skin,albedo,table,planck,emission) private(t,idx,it,w,value)
      do jc=first,last
        do jl=1,nlev+2
          do jg=1,ng
            if (jl <= nlev+1) then
              t=temperature(jc,jl)
            else
              t=skin(jc)
            end if
            idx=(t-t0)*inv_dt
            if (idx >= 0.0_jprb) then
              idx=1.0_jprb+idx
              it=min(int(idx),nt-1)
              w=idx-it
              value=(1.0_jprb-w)*table(jg,it)+w*table(jg,it+1)
            else
              value=table(jg,1)*(t/t0)
            end if
            if (jl <= nlev+1) then
              planck(jg,jl,jc)=value
            else
              emission(jg,jc)=value*(1.0_jprb-albedo(jg,jc))
            end if
          end do
        end do
      end do
      !$omp end target teams distribute parallel do
    end associate
  end subroutine calc_planck_resident_omp

  subroutine calc_solar_resident_omp(this,ncol,solar,multiplier,incoming)
    use radiation_io, only : radiation_abort
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: ncol
    real(jprb), intent(in) :: solar,multiplier
    real(jprb), intent(out) :: incoming(this%ng,ncol)
    integer :: jc,jg,ng
    ng=this%ng
    associate(norm=>this%norm_solar_irradiance,amplitude=>this%norm_amplitude_solar_irradiance)
      if (multiplier == 0.0_jprb) then
        !$omp target teams distribute parallel do collapse(2) map(present, alloc:norm,incoming)
        do jc=1,ncol
          do jg=1,ng
            incoming(jg,jc)=solar*norm(jg)
          end do
        end do
        !$omp end target teams distribute parallel do
      else
        if (.not. allocated(this%norm_amplitude_solar_irradiance)) &
             & call radiation_abort('ecCKD solar cycle coefficients are missing')
        !$omp target teams distribute parallel do collapse(2) map(present, alloc:norm,amplitude,incoming)
        do jc=1,ncol
          do jg=1,ng
            incoming(jg,jc)=solar*(norm(jg)+multiplier*amplitude(jg))
          end do
        end do
        !$omp end target teams distribute parallel do
      end if
    end associate
  end subroutine calc_solar_resident_omp
#endif

  !---------------------------------------------------------------------
  ! Compute ecCKD absorption with independent column/layer/g-point work.
  ! All arrays and the coefficient tables must already be present on device.
  ! Accumulation over gases remains sequential and in the same order as the
  ! host implementation; the vertical grid is not assumed to start at 1.
  subroutine calc_optical_depth_acc(this, ncol, nlev, istartcol, iendcol, nmaxgas, &
       &  pressure_hl, temperature_fl, mole_fraction_fl, optical_depth_fl, &
       &  rayleigh_od_fl, concentration_scaling)
    use radiation_constants, only : AccelDueToGravity
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: ncol, nlev, istartcol, iendcol, nmaxgas
    real(jprb), intent(in) :: pressure_hl(ncol,nlev+1)
    real(jprb), intent(in) :: temperature_fl(istartcol:iendcol,nlev)
    real(jprb), intent(in) :: mole_fraction_fl(ncol,nlev,nmaxgas)
    real(jprb), intent(out) :: optical_depth_fl(this%ng,nlev,istartcol:iendcol)
    real(jprb), optional, intent(out) :: rayleigh_od_fl(this%ng,nlev,istartcol:iendcol)
    real(jprb), optional, intent(in) :: concentration_scaling(nmaxgas)
    real(jprb) :: global_multiplier, pindex, tindex, cindex
    real(jprb) :: pw1, pw2, tw1, tw2, cw1, cw2, temperature1
    real(jprb) :: simple_multiplier, multiplier, scaling, log_conc, od
    integer :: jcol, jlev, jg, jgas, igascode, ip, it, ic
    logical :: do_rayleigh, do_scaling

    global_multiplier = 1.0_jprb / (AccelDueToGravity * 0.001_jprb * AirMolarMass)
    do_rayleigh = this%is_sw .and. present(rayleigh_od_fl)
    do_scaling = present(concentration_scaling)

    !$acc parallel loop collapse(3) default(present) async(1) &
    !$acc private(pindex,tindex,cindex,pw1,pw2,tw1,tw2,cw1,cw2,temperature1, &
    !$acc         simple_multiplier,multiplier,scaling,log_conc,od,igascode,ip,it,ic,jgas)
    do jcol = istartcol,iendcol
      do jlev = 1,nlev
        do jg = 1,this%ng
          pindex = (log(0.5_jprb * (pressure_hl(jcol,jlev)+pressure_hl(jcol,jlev+1))) &
               &    - this%log_pressure1) / this%d_log_pressure
          pindex = 1.0_jprb + max(0.0_jprb, min(pindex, this%npress-1.0001_jprb))
          ip = int(pindex)
          pw2 = pindex - ip
          pw1 = 1.0_jprb - pw2
          temperature1 = pw1*this%temperature1(ip) + pw2*this%temperature1(ip+1)
          tindex = (temperature_fl(jcol,jlev)-temperature1) / this%d_temperature
          tindex = 1.0_jprb + max(0.0_jprb, min(tindex, this%ntemp-1.0001_jprb))
          it = int(tindex)
          tw2 = tindex - it
          tw1 = 1.0_jprb - tw2
          simple_multiplier = global_multiplier * (pressure_hl(jcol,jlev+1)-pressure_hl(jcol,jlev))
          od = 0.0_jprb
          !$acc loop seq
          do jgas = 1,this%ngas
            igascode = this%single_gas(jgas)%i_gas_code
            scaling = 1.0_jprb
            if (do_scaling .and. igascode > 0) scaling = concentration_scaling(igascode)
            select case (this%single_gas(jgas)%i_conc_dependence)
            case (IConcDependenceLinear)
              multiplier = simple_multiplier * mole_fraction_fl(jcol,jlev,igascode)
              multiplier = multiplier * scaling
              od = od + multiplier * (tw1 * (pw1 * this%single_gas(jgas)%molar_abs(jg,ip,it) &
                   &                         +pw2 * this%single_gas(jgas)%molar_abs(jg,ip+1,it)) &
                   &                 +tw2 * (pw1 * this%single_gas(jgas)%molar_abs(jg,ip,it+1) &
                   &                         +pw2 * this%single_gas(jgas)%molar_abs(jg,ip+1,it+1)))
            case (IConcDependenceRelativeLinear)
              multiplier = simple_multiplier * (mole_fraction_fl(jcol,jlev,igascode)*scaling &
                   &                           - this%single_gas(jgas)%reference_mole_frac)
              od = od + multiplier * (tw1 * (pw1 * this%single_gas(jgas)%molar_abs(jg,ip,it) &
                   &                         +pw2 * this%single_gas(jgas)%molar_abs(jg,ip+1,it)) &
                   &                 +tw2 * (pw1 * this%single_gas(jgas)%molar_abs(jg,ip,it+1) &
                   &                         +pw2 * this%single_gas(jgas)%molar_abs(jg,ip+1,it+1)))
            case (IConcDependenceNone)
              od = od + simple_multiplier * (tw1 * (pw1 * this%single_gas(jgas)%molar_abs(jg,ip,it) &
                   &                                +pw2 * this%single_gas(jgas)%molar_abs(jg,ip+1,it)) &
                   &                        +tw2 * (pw1 * this%single_gas(jgas)%molar_abs(jg,ip,it+1) &
                   &                                +pw2 * this%single_gas(jgas)%molar_abs(jg,ip+1,it+1)))
            case (IConcDependenceLUT)
              log_conc = log(max(mole_fraction_fl(jcol,jlev,igascode)*scaling, &
                   &               exp(this%single_gas(jgas)%log_mole_frac1)))
              cindex = (log_conc-this%single_gas(jgas)%log_mole_frac1) / this%single_gas(jgas)%d_log_mole_frac
              cindex = 1.0_jprb + max(0.0_jprb, min(cindex, this%single_gas(jgas)%n_mole_frac-1.0001_jprb))
              ic = int(cindex)
              cw2 = cindex - ic
              cw1 = 1.0_jprb - cw2
              od = od + (simple_multiplier * mole_fraction_fl(jcol,jlev,igascode) * scaling) * ( &
                   & (cw1*tw1*pw1) * this%single_gas(jgas)%molar_abs_conc(jg,ip,it,ic) &
                   & +(cw1*tw1*pw2) * this%single_gas(jgas)%molar_abs_conc(jg,ip+1,it,ic) &
                   & +(cw1*tw2*pw1) * this%single_gas(jgas)%molar_abs_conc(jg,ip,it+1,ic) &
                   & +(cw1*tw2*pw2) * this%single_gas(jgas)%molar_abs_conc(jg,ip+1,it+1,ic) &
                   & +(cw2*tw1*pw1) * this%single_gas(jgas)%molar_abs_conc(jg,ip,it,ic+1) &
                   & +(cw2*tw1*pw2) * this%single_gas(jgas)%molar_abs_conc(jg,ip+1,it,ic+1) &
                   & +(cw2*tw2*pw1) * this%single_gas(jgas)%molar_abs_conc(jg,ip,it+1,ic+1) &
                   & +(cw2*tw2*pw2) * this%single_gas(jgas)%molar_abs_conc(jg,ip+1,it+1,ic+1))
            end select
          end do
          optical_depth_fl(jg,jlev,jcol) = max(0.0_jprb, od)
          if (do_rayleigh) then
            rayleigh_od_fl(jg,jlev,jcol) = global_multiplier &
                 &  * (pressure_hl(jcol,jlev+1)-pressure_hl(jcol,jlev)) * this%rayleigh_molar_scat(jg)
          end if
        end do
      end do
    end do
    !$acc end parallel loop
  end subroutine calc_optical_depth_acc

  ! Experimental OpenMP absorption stage. The caller may keep all arrays and
  ! individual gas tables resident using target data mappings. Map clauses do
  ! not refresh already-present mappings: update inputs/tables explicitly and
  ! update outputs from the device before reading them on the host. Model and
  ! gas metadata are captured from the host on each call. Synchronous kernels
  ! preserve gas accumulation order; this is not yet a production fast path.
  subroutine calc_optical_depth_omp(this,ncol,nlev,istartcol,iendcol,nmaxgas, &
       & pressure_hl,temperature_fl,mole_fraction_fl,optical_depth_fl,rayleigh_od_fl,concentration_scaling)
    use radiation_constants, only : AccelDueToGravity
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: ncol,nlev,istartcol,iendcol,nmaxgas
    real(jprb), intent(in) :: pressure_hl(ncol,nlev+1),temperature_fl(istartcol:iendcol,nlev)
    real(jprb), intent(in) :: mole_fraction_fl(ncol,nlev,nmaxgas)
    real(jprb), intent(out) :: optical_depth_fl(this%ng,nlev,istartcol:iendcol)
    real(jprb), optional, intent(out) :: rayleigh_od_fl(this%ng,nlev,istartcol:iendcol)
    real(jprb), optional, intent(in) :: concentration_scaling(nmaxgas)
    real(jprb) :: dummy3(1,1,1),dummy4(1,1,1,1),scale,global_multiplier
    integer :: jgas,jcol,jlev,jg,ng,code,dependence,nconc,npress,ntemp
    real(jprb) :: lp,dp,dt,ref,lc,dc

    ng=this%ng
    npress=this%npress
    ntemp=this%ntemp
    lp=this%log_pressure1
    dp=this%d_log_pressure
    dt=this%d_temperature
    global_multiplier=1.0_jprb/(AccelDueToGravity*0.001_jprb*AirMolarMass)
    dummy3=0.0_jprb
    dummy4=0.0_jprb
    !$omp target teams distribute parallel do collapse(3) map(from:optical_depth_fl) firstprivate(ng)
    do jcol=istartcol,iendcol
      do jlev=1,nlev
        do jg=1,ng
          optical_depth_fl(jg,jlev,jcol)=0.0_jprb
        end do
      end do
    end do
    !$omp end target teams distribute parallel do

    do jgas=1,this%ngas
      code=this%single_gas(jgas)%i_gas_code
      dependence=this%single_gas(jgas)%i_conc_dependence
      scale=1.0_jprb
      if (present(concentration_scaling)) then
        if (code > 0) scale=concentration_scaling(code)
      end if
      ref=this%single_gas(jgas)%reference_mole_frac
      lc=this%single_gas(jgas)%log_mole_frac1
      dc=this%single_gas(jgas)%d_log_mole_frac
      nconc=this%single_gas(jgas)%n_mole_frac
      if (dependence == IConcDependenceLUT) then
        call add_gas(dummy3,this%single_gas(jgas)%molar_abs_conc,this%temperature1)
      else
        call add_gas(this%single_gas(jgas)%molar_abs,dummy4,this%temperature1)
      end if
    end do
    !$omp target teams distribute parallel do collapse(3) map(tofrom:optical_depth_fl) firstprivate(ng)
    do jcol=istartcol,iendcol
      do jlev=1,nlev
        do jg=1,ng
          optical_depth_fl(jg,jlev,jcol)=max(0.0_jprb,optical_depth_fl(jg,jlev,jcol))
        end do
      end do
    end do
    !$omp end target teams distribute parallel do
    if (this%is_sw .and. present(rayleigh_od_fl)) then
      associate(rayleigh => this%rayleigh_molar_scat)
        !$omp target teams distribute parallel do collapse(3) map(to:pressure_hl,rayleigh) &
        !$omp& map(from:rayleigh_od_fl) firstprivate(ng,global_multiplier)
        do jcol=istartcol,iendcol
          do jlev=1,nlev
            do jg=1,ng
              rayleigh_od_fl(jg,jlev,jcol)=global_multiplier &
                   & *(pressure_hl(jcol,jlev+1)-pressure_hl(jcol,jlev))*rayleigh(jg)
            end do
          end do
        end do
        !$omp end target teams distribute parallel do
      end associate
    end if
  contains
    subroutine add_gas(table,table_conc,temperature_table)
      real(jprb), intent(in) :: table(:,:,:),table_conc(:,:,:,:),temperature_table(:)
      real(jprb) :: pindex,tindex,cindex,pw1,pw2,tw1,tw2,cw1,cw2,tbase,mult,log_conc,contribution
      integer :: ip,it,ic,jcol,jlev,jg
      !$omp target teams distribute parallel do collapse(3) &
      !$omp& map(to:pressure_hl,temperature_fl,mole_fraction_fl,table,table_conc,temperature_table) &
      !$omp& map(tofrom:optical_depth_fl) &
      !$omp& firstprivate(ng,npress,ntemp,lp,dp,dt,global_multiplier,code,dependence,scale,ref,lc,dc,nconc) &
      !$omp& private(pindex,tindex,cindex,pw1,pw2,tw1,tw2,cw1,cw2,tbase,mult,log_conc,contribution,ip,it,ic)
      do jcol=istartcol,iendcol
        do jlev=1,nlev
          do jg=1,ng
            pindex=(log(0.5_jprb*(pressure_hl(jcol,jlev)+pressure_hl(jcol,jlev+1)))-lp)/dp
            pindex=1.0_jprb+max(0.0_jprb,min(pindex,npress-1.0001_jprb))
            ip=int(pindex)
            pw2=pindex-ip
            pw1=1.0_jprb-pw2
            tbase=pw1*temperature_table(ip)+pw2*temperature_table(ip+1)
            tindex=(temperature_fl(jcol,jlev)-tbase)/dt
            tindex=1.0_jprb+max(0.0_jprb,min(tindex,ntemp-1.0001_jprb))
            it=int(tindex)
            tw2=tindex-it
            tw1=1.0_jprb-tw2
            mult=global_multiplier*(pressure_hl(jcol,jlev+1)-pressure_hl(jcol,jlev))
            contribution=0.0_jprb
            select case(dependence)
            case(IConcDependenceLinear,IConcDependenceRelativeLinear,IConcDependenceNone)
              if (dependence == IConcDependenceLinear) then
                mult=mult*mole_fraction_fl(jcol,jlev,code)
                mult=mult*scale
              else if (dependence == IConcDependenceRelativeLinear) then
                mult=mult*(mole_fraction_fl(jcol,jlev,code)*scale-ref)
              end if
              contribution=mult*(tw1*(pw1*table(jg,ip,it)+pw2*table(jg,ip+1,it)) &
                   & +tw2*(pw1*table(jg,ip,it+1)+pw2*table(jg,ip+1,it+1)))
            case(IConcDependenceLUT)
              log_conc=log(max(mole_fraction_fl(jcol,jlev,code)*scale,exp(lc)))
              cindex=(log_conc-lc)/dc
              cindex=1.0_jprb+max(0.0_jprb,min(cindex,nconc-1.0001_jprb))
              ic=int(cindex)
              cw2=cindex-ic
              cw1=1.0_jprb-cw2
              contribution=(mult*mole_fraction_fl(jcol,jlev,code)*scale)*( &
                   & (cw1*tw1*pw1)*table_conc(jg,ip,it,ic) &
                   & +(cw1*tw1*pw2)*table_conc(jg,ip+1,it,ic) &
                   & +(cw1*tw2*pw1)*table_conc(jg,ip,it+1,ic) &
                   & +(cw1*tw2*pw2)*table_conc(jg,ip+1,it+1,ic) &
                   & +(cw2*tw1*pw1)*table_conc(jg,ip,it,ic+1) &
                   & +(cw2*tw1*pw2)*table_conc(jg,ip+1,it,ic+1) &
                   & +(cw2*tw2*pw1)*table_conc(jg,ip,it+1,ic+1) &
                   & +(cw2*tw2*pw2)*table_conc(jg,ip+1,it+1,ic+1))
            end select
            optical_depth_fl(jg,jlev,jcol)=optical_depth_fl(jg,jlev,jcol)+contribution
          end do
        end do
      end do
      !$omp end target teams distribute parallel do
    end subroutine add_gas
  end subroutine calc_optical_depth_omp

  !---------------------------------------------------------------------
  ! The coefficient tables are read during setup and remain immutable during
  ! radiation calls. The enclosing ckd_model_type must already be present.
  subroutine create_device_ckd_model(this)
    class(ckd_model_type), intent(inout) :: this
#if defined(_OPENACC)
    integer :: jgas
    select type (this)
    type is (ckd_model_type)
      !$ACC ENTER DATA COPYIN(this%temperature1) IF(allocated(this%temperature1)) ASYNC(1)
      !$ACC ENTER DATA COPYIN(this%planck_function) IF(allocated(this%planck_function)) ASYNC(1)
      !$ACC ENTER DATA COPYIN(this%norm_solar_irradiance) IF(allocated(this%norm_solar_irradiance)) ASYNC(1)
      !$ACC ENTER DATA COPYIN(this%norm_amplitude_solar_irradiance) &
      !$ACC   IF(allocated(this%norm_amplitude_solar_irradiance)) ASYNC(1)
      !$ACC ENTER DATA COPYIN(this%rayleigh_molar_scat) IF(allocated(this%rayleigh_molar_scat)) ASYNC(1)
      if (allocated(this%single_gas)) then
        !$ACC ENTER DATA COPYIN(this%single_gas) ASYNC(1)
        do jgas = 1,size(this%single_gas)
          if (allocated(this%single_gas(jgas)%molar_abs)) then
            !$ACC ENTER DATA COPYIN(this%single_gas(jgas)%molar_abs) ASYNC(1)
          end if
          if (allocated(this%single_gas(jgas)%molar_abs_conc)) then
            !$ACC ENTER DATA COPYIN(this%single_gas(jgas)%molar_abs_conc) ASYNC(1)
          end if
        end do
      end if
    end select
#elif defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
    call map_omp_ckd_tables(this,.true.)
#endif
  end subroutine create_device_ckd_model

  ! Delete children before their descriptors and the enclosing model.
  subroutine delete_device_ckd_model(this)
    class(ckd_model_type), intent(inout) :: this
#if defined(_OPENACC)
    integer :: jgas
    select type (this)
    type is (ckd_model_type)
      if (allocated(this%single_gas)) then
        do jgas = 1,size(this%single_gas)
          if (allocated(this%single_gas(jgas)%molar_abs)) then
            !$ACC EXIT DATA DELETE(this%single_gas(jgas)%molar_abs) ASYNC(1)
          end if
          if (allocated(this%single_gas(jgas)%molar_abs_conc)) then
            !$ACC EXIT DATA DELETE(this%single_gas(jgas)%molar_abs_conc) ASYNC(1)
          end if
        end do
        !$ACC EXIT DATA DELETE(this%single_gas) ASYNC(1)
      end if
      !$ACC EXIT DATA DELETE(this%temperature1) IF(allocated(this%temperature1)) ASYNC(1)
      !$ACC EXIT DATA DELETE(this%planck_function) IF(allocated(this%planck_function)) ASYNC(1)
      !$ACC EXIT DATA DELETE(this%norm_solar_irradiance) IF(allocated(this%norm_solar_irradiance)) ASYNC(1)
      !$ACC EXIT DATA DELETE(this%norm_amplitude_solar_irradiance) &
      !$ACC   IF(allocated(this%norm_amplitude_solar_irradiance)) ASYNC(1)
      !$ACC EXIT DATA DELETE(this%rayleigh_molar_scat) IF(allocated(this%rayleigh_molar_scat)) ASYNC(1)
    end select
#elif defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
    call map_omp_ckd_tables(this,.false.)
#endif
  end subroutine delete_device_ckd_model

#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
  subroutine map_omp_ckd_tables(this,create)
    class(ckd_model_type), intent(inout) :: this
    logical, intent(in) :: create
    ! Map payloads through explicit-shape arguments. Mapping a component
    ! directly can map its parent descriptor, making a later IFS mapping
    ! of the enclosing configuration only partially present.
    call map_real(size(this%omp_abs),this%omp_abs)
    call map_real(size(this%omp_gas_parameters),this%omp_gas_parameters)
    call map_indices(size(this%omp_gas_indices),this%omp_gas_indices)
    call map_real(size(this%omp_ray),this%omp_ray)
    call map_real(size(this%temperature1),this%temperature1)
    if (allocated(this%planck_function)) call map_real(size(this%planck_function),this%planck_function)
    if (allocated(this%norm_solar_irradiance)) &
         & call map_real(size(this%norm_solar_irradiance),this%norm_solar_irradiance)
    if (allocated(this%norm_amplitude_solar_irradiance)) &
         & call map_real(size(this%norm_amplitude_solar_irradiance),this%norm_amplitude_solar_irradiance)
  contains
    subroutine map_real(n,array)
      integer, intent(in) :: n
      real(jprb), intent(in) :: array(n)
      if (create) then
        !$omp target enter data map(to:array)
      else
        !$omp target exit data map(release:array)
      end if
    end subroutine map_real
    subroutine map_indices(n,array)
      integer, intent(in) :: n,array(n)
      if (create) then
        !$omp target enter data map(to:array)
      else
        !$omp target exit data map(release:array)
      end if
    end subroutine map_indices
  end subroutine map_omp_ckd_tables

  ! Build once when loading the model. Only immutable lookup data is cached,
  ! never atmospheric fields or values computed from them.
  subroutine pack_omp_tables(this)
    class(ckd_model_type), intent(inout) :: this
    integer :: jgas,n,k,ntable
    ntable=0
    do jgas=1,this%ngas
      ntable=ntable+max(1,this%single_gas(jgas)%n_mole_frac)
    end do
    allocate(this%omp_abs(this%ng,this%npress,this%ntemp,max(1,ntable)), &
         & this%omp_gas_parameters(3,max(1,this%ngas)),this%omp_gas_indices(4,max(1,this%ngas)),this%omp_ray(this%ng))
    k=1
    do jgas=1,this%ngas
      associate(gas=>this%single_gas(jgas))
        n=max(1,gas%n_mole_frac)
        this%omp_gas_indices(:,jgas)=[gas%i_gas_code,gas%i_conc_dependence,k,n]
        this%omp_gas_parameters(:,jgas)=[gas%reference_mole_frac,gas%log_mole_frac1,gas%d_log_mole_frac]
        if (gas%i_conc_dependence == IConcDependenceLUT) then
          this%omp_abs(:,:,:,k:k+n-1)=gas%molar_abs_conc
        else
          this%omp_abs(:,:,:,k)=gas%molar_abs
        end if
        k=k+n
      end associate
    end do
    this%omp_ray=0.0_jprb
    if (allocated(this%rayleigh_molar_scat)) this%omp_ray=this%rayleigh_molar_scat
  end subroutine pack_omp_tables
#endif

  !---------------------------------------------------------------------
  ! Read a complete ecCKD gas optics model from a NetCDF file
  ! "filename"
  subroutine read_ckd_model(this, filename, iverbose)

#ifdef EASY_NETCDF_READ_MPI
    use easy_netcdf_read_mpi, only : netcdf_file
#else
    use easy_netcdf,          only : netcdf_file
#endif
    !use radiation_io, only : nulerr, radiation_abort
    use yomhook,              only : lhook, dr_hook, jphook

    class(ckd_model_type), intent(inout) :: this
    character(len=*),      intent(in)    :: filename
    integer, optional,     intent(in)    :: iverbose

    type(netcdf_file) :: file

    real(jprb), allocatable :: pressure_lut(:)
    real(jprb), allocatable :: temperature_full(:,:)
    real(jprb), allocatable :: temperature_planck(:)

    character(len=512) :: constituent_id

    integer :: iverbose_local

    ! Loop counters
    integer :: jgas, jjgas

    integer :: istart, inext, nchar, i_gas_code

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_ecckd:read_ckd_model',0,hook_handle)

    if (present(iverbose)) then
      iverbose_local = iverbose
    else
      iverbose_local = 3
    end if

    call file%open(trim(filename), iverbose=iverbose_local)

    ! Read temperature and pressure coordinate variables
    call file%get('pressure', pressure_lut)
    this%log_pressure1 = log(pressure_lut(1))
    this%npress = size(pressure_lut)
    this%d_log_pressure = log(pressure_lut(2)) - this%log_pressure1
    call file%get('temperature', temperature_full)
    allocate(this%temperature1(this%npress));
    this%temperature1 = temperature_full(:,1)
    this%d_temperature = temperature_full(1,2)-temperature_full(1,1)
    this%ntemp = size(temperature_full,2)
    deallocate(temperature_full)
    
    ! Read Planck function, or solar irradiance and Rayleigh
    ! scattering coefficient
    if (file%exists('solar_irradiance')) then
      this%is_sw = .true.
      call file%get('solar_irradiance', this%norm_solar_irradiance)
      this%norm_solar_irradiance = this%norm_solar_irradiance &
           &  / sum(this%norm_solar_irradiance)
      call file%get('rayleigh_molar_scattering_coeff', &
           &  this%rayleigh_molar_scat)
    else
      this%is_sw = .false.
      call file%get('temperature_planck', temperature_planck)
      this%nplanck = size(temperature_planck)
      this%temperature1_planck = temperature_planck(1)
      this%d_temperature_planck = temperature_planck(2) - temperature_planck(1)
      deallocate(temperature_planck)
      call file%get('planck_function', this%planck_function)
    end if

    ! Read the spectral definition information into a separate
    ! derived type
    call this%spectral_def%read(file);
    this%ng = this%spectral_def%ng

    ! Read gases
    call file%get('n_gases', this%ngas)
    allocate(this%single_gas(this%ngas))
    call file%get_global_attribute('constituent_id', constituent_id)
    nchar = len(trim(constituent_id))
    istart = 1
    this%i_gas_mapping = 0
    do jgas = 1, this%ngas
      if (jgas < this%ngas) then
        inext = istart + scan(constituent_id(istart:nchar), ' ')
      else
        inext = nchar+2
      end if
      ! Find gas code
      i_gas_code = 0
      do jjgas = 1, NMaxGases
        if (constituent_id(istart:inext-2) == trim(GasLowerCaseName(jjgas))) then
          i_gas_code = jjgas
          exit
        end if
      end do
      ! if (i_gas_code == 0) then
      !   write(nulerr,'(a,a,a)') '*** Error: Gas "', constituent_id(istart:inext-2), &
      !        & '" not understood'
      !   call radiation_abort('Radiation configuration error')
      ! end if
      this%i_gas_mapping(i_gas_code) = jgas;
      call this%single_gas(jgas)%read(file, constituent_id(istart:inext-2), i_gas_code)
      istart = inext
    end do

    call file%close()

    if (lhook) call dr_hook('radiation_ecckd:read_ckd_model',1,hook_handle)

#if defined(OMPGPU) && defined(ECRAD_OMPGPU_ECCKD_TC)
    call this%pack_omp_tables()
#endif
  end subroutine read_ckd_model

  !---------------------------------------------------------------------
  ! Print a description of the correlated k-distribution model to the
  ! "nulout" unit
  subroutine print_ckd_model(this)

    use radiation_io, only : nulout
    use radiation_gas_constants

    class(ckd_model_type), intent(in)  :: this

    integer :: jgas
    
    if (this%is_sw) then
      write(nulout,'(a)',advance='no') 'ecCKD shortwave gas optics model: '
    else
      write(nulout,'(a)',advance='no') 'ecCKD longwave gas optics model: '
    end if

    write(nulout,'(i0,a,i0,a,i0,a,i0,a)') &
         &  nint(this%spectral_def%wavenumber1(1)), '-', &
         &  nint(this%spectral_def%wavenumber2(size(this%spectral_def%wavenumber2))), &
         &  ' cm-1, ', this%ng, ' g-points in ', this%spectral_def%nband, ' bands'
    write(nulout,'(a,i0,a,i0,a,i0,a)') '  Look-up table sizes: ', this%npress, ' pressures, ', &
         &  this%ntemp, ' temperatures, ', this%nplanck, ' planck-function entries'
    write(nulout, '(a)') '  Gases:'
    do jgas = 1,this%ngas
      if (this%single_gas(jgas)%i_gas_code > 0) then
        write(nulout, '(a,a,a)', advance='no') '    ', &
             &  trim(GasName(this%single_gas(jgas)%i_gas_code)), ': '
      else
        write(nulout, '(a)', advance='no') '    Composite of well-mixed background gases: '
      end if
      select case (this%single_gas(jgas)%i_conc_dependence)
        case (IConcDependenceNone)
          write(nulout, '(a)') 'no concentration dependence'
        case (IConcDependenceLinear)
          write(nulout, '(a)') 'linear concentration dependence'
        case (IConcDependenceRelativeLinear)
          write(nulout, '(a,e14.6)') 'linear concentration dependence relative to a mole fraction of ', &
               &  this%single_gas(jgas)%reference_mole_frac
        case (IConcDependenceLUT)
          write(nulout, '(a,i0,a,e14.6,a,e13.6)') 'look-up table with ', this%single_gas(jgas)%n_mole_frac, &
               &  ' log-spaced mole fractions in range ', exp(this%single_gas(jgas)%log_mole_frac1), &
               &  ' to ', exp(this%single_gas(jgas)%log_mole_frac1 &
               &           + this%single_gas(jgas)%n_mole_frac*this%single_gas(jgas)%d_log_mole_frac)
      end select
    end do

  end subroutine print_ckd_model


  !---------------------------------------------------------------------
  ! Read the amplitude of the spectral variations associated with the
  ! solar cycle and map to g-points
  subroutine read_spectral_solar_cycle(this, filename, iverbose, use_updated_solar_spectrum)

#ifdef EASY_NETCDF_READ_MPI
    use easy_netcdf_read_mpi, only : netcdf_file
#else
    use easy_netcdf,          only : netcdf_file
#endif
    use radiation_io,         only : nulout, nulerr, radiation_abort
    use yomhook,              only : lhook, dr_hook, jphook

    ! Reference total solar irradiance (W m-2)
    real(jprb), parameter :: ReferenceTSI = 1361.0_jprb
   
    class(ckd_model_type), intent(inout) :: this
    character(len=*),      intent(in)    :: filename
    integer, optional,     intent(in)    :: iverbose
    ! Do we update the mean solar spectral irradiance for each g-point
    ! based on the contents of the file?
    logical, optional,     intent(in)    :: use_updated_solar_spectrum

    type(netcdf_file) :: file

    ! Solar spectral irradiance, its amplitude and wavenumber
    ! coordinate variable, read from NetCDF file
    real(jprb), allocatable :: wavenumber(:) ! cm-1
    real(jprb), allocatable :: ssi(:) ! W m-2 cm
    real(jprb), allocatable :: ssi_amplitude(:) ! W m-2 cm

    ! As above but on the wavenumber grid delimited by
    ! this%wavenumber1 and this%wavenumber2
    real(jprb), allocatable :: ssi_grid(:)
    real(jprb), allocatable :: ssi_amplitude_grid(:)
    real(jprb), allocatable :: wavenumber_grid(:)
    
    ! Old normalized solar irradiance in case it gets changed and we
    ! need to report the amplitude of the change
    real(jprb), allocatable :: old_norm_solar_irradiance(:)
    
    real(jprb) :: dwav_grid
    
    ! Number of input wavenumbers, and number on ecCKD model's grid
    integer :: nwav, nwav_grid
    ! Corresponding loop indices
    integer :: jwav, jwav_grid, jg

    integer :: iband
    
    integer :: iverbose_local

    real(jphook) :: hook_handle
    
    if (lhook) call dr_hook('radiation_ecckd:read_spectral_solar_cycle',0,hook_handle)

    if (present(iverbose)) then
      iverbose_local = iverbose
    else
      iverbose_local = 3
    end if

    call file%open(trim(filename), iverbose=iverbose_local)

    call file%get('wavenumber', wavenumber)
    call file%get('mean_solar_spectral_irradiance', ssi)
    call file%get('ssi_solar_cycle_amplitude', ssi_amplitude)

    call file%close()

    nwav = size(wavenumber)
    
    nwav_grid = size(this%spectral_def%wavenumber1)
    allocate(ssi_grid(nwav_grid))
    allocate(ssi_amplitude_grid(nwav_grid))
    allocate(wavenumber_grid(nwav_grid))
    wavenumber_grid = 0.5_jprb * (this%spectral_def%wavenumber1+this%spectral_def%wavenumber2)
    dwav_grid = this%spectral_def%wavenumber2(1)-this%spectral_def%wavenumber1(1)
    
    ssi_grid = 0.0_jprb
    ssi_amplitude_grid = 0.0_jprb

    ! Interpolate input SSI to regular wavenumber grid
    do jwav_grid = 1,nwav_grid
      do jwav = 1,nwav-1
        if (wavenumber(jwav) < wavenumber_grid(jwav_grid) &
             &  .and. wavenumber(jwav+1) >= wavenumber_grid(jwav_grid)) then
          ! Linear interpolation - this is not perfect
          ssi_grid(jwav_grid) = (ssi(jwav)*(wavenumber(jwav+1)-wavenumber_grid(jwav_grid)) &
               &                +ssi(jwav+1)*(wavenumber_grid(jwav_grid)-wavenumber(jwav))) &
               &                * dwav_grid / (wavenumber(jwav+1)-wavenumber(jwav))
          ssi_amplitude_grid(jwav_grid) = (ssi_amplitude(jwav)*(wavenumber(jwav+1)-wavenumber_grid(jwav_grid)) &
               &                +ssi_amplitude(jwav+1)*(wavenumber_grid(jwav_grid)-wavenumber(jwav))) &
               &                * dwav_grid / (wavenumber(jwav+1)-wavenumber(jwav))
          exit
        end if
      end do
    end do

    ! Optionally update the solar irradiances in each g-point, and the
    ! spectral solar irradiance on the wavenumber grid corresponding
    ! to gpoint_fraction
    allocate(old_norm_solar_irradiance(nwav_grid))
    old_norm_solar_irradiance = this%norm_solar_irradiance
    if (present(use_updated_solar_spectrum)) then
      if (use_updated_solar_spectrum) then
        if (.not. allocated(this%spectral_def%solar_spectral_irradiance)) then
          write(nulerr,'(a)') 'Cannot use_updated_solar_spectrum unless gas optics model is from ecCKD >= 1.4'
          call radiation_abort()
        end if
        this%norm_solar_irradiance = old_norm_solar_irradiance &
             &  * matmul(ssi_grid,this%spectral_def%gpoint_fraction) &
             &  / matmul(this%spectral_def%solar_spectral_irradiance,this%spectral_def%gpoint_fraction)
        this%norm_solar_irradiance = this%norm_solar_irradiance / sum(this%norm_solar_irradiance)
        this%spectral_def%solar_spectral_irradiance = ssi_grid
      end if
    end if
    
    ! Map on to g-points
    this%norm_amplitude_solar_irradiance &
         &  = this%norm_solar_irradiance &
         &  * matmul(ssi_amplitude_grid, this%spectral_def%gpoint_fraction) &
         &  / matmul(ssi_grid,this%spectral_def%gpoint_fraction)
    
    ! Remove the mean from the solar-cycle fluctuations, since the
    ! user will scale with total solar irradiance
    this%norm_amplitude_solar_irradiance &
         &  = (this%norm_solar_irradiance+this%norm_amplitude_solar_irradiance) &
         &  / sum(this%norm_solar_irradiance+this%norm_amplitude_solar_irradiance) &
         &  - this%norm_solar_irradiance

    ! Print the spectral solar irradiance per g point, and solar cycle amplitude 
    if (iverbose_local >= 2) then
      write(nulout,'(a,f6.1,a)') 'G-point, solar irradiance for nominal TSI = ', &
           &  ReferenceTSI, ' W m-2, solar cycle amplitude (at solar maximum), update to original solar irradiance'
      iband = 0
      do jg = 1,this%ng
        if (this%spectral_def%i_band_number(jg) > iband) then
          iband = this%spectral_def%i_band_number(jg)
          write(nulout, '(i2,f10.4,f7.3,a,f8.4,a,i2,a,f7.1,a,f7.1,a)') &
               &  jg, ReferenceTSI*this%norm_solar_irradiance(jg), &
               &  100.0_jprb * this%norm_amplitude_solar_irradiance(jg) &
               &  / this%norm_solar_irradiance(jg), '% ', &
               &  100.0_jprb * (this%norm_solar_irradiance(jg) &
               &  / old_norm_solar_irradiance(jg) - 1.0_jprb), '% Band ', iband, ': ', &
               &  this%spectral_def%wavenumber1_band(iband), '-', &
               &  this%spectral_def%wavenumber2_band(iband), ' cm-1'
        else
          write(nulout, '(i2,f10.4,f7.3,a,f8.4,a)') jg, ReferenceTSI*this%norm_solar_irradiance(jg), &
               &  100.0_jprb * this%norm_amplitude_solar_irradiance(jg) &
               &  / this%norm_solar_irradiance(jg), '% ', &
               &  100.0_jprb * (this%norm_solar_irradiance(jg) &
               &  / old_norm_solar_irradiance(jg) - 1.0_jprb), '%'
        end if
      end do
    end if
    
    if (lhook) call dr_hook('radiation_ecckd:read_spectral_solar_cycle',1,hook_handle)
    
  end subroutine read_spectral_solar_cycle
  

  !---------------------------------------------------------------------
  ! Compute layerwise optical depth for each g point for ncol columns
  ! at nlev layers
  subroutine calc_optical_depth_ckd_model(this, ncol, nlev, istartcol, iendcol, nmaxgas, &
       &  pressure_hl, temperature_fl, mole_fraction_fl, &
       &  optical_depth_fl, rayleigh_od_fl, concentration_scaling)

    use yomhook,             only : lhook, dr_hook, jphook
    use radiation_constants, only : AccelDueToGravity

    ! Input variables

    class(ckd_model_type), intent(in), target  :: this
    ! Number of columns, levels and input gases
    integer,               intent(in)  :: ncol, nlev, nmaxgas, istartcol, iendcol
    ! Pressure at half levels (Pa), dimensioned (ncol,nlev+1)
    real(jprb),            intent(in)  :: pressure_hl(ncol,nlev+1)
    ! Temperature at full levels (K), dimensioned (ncol,nlev)
    real(jprb),            intent(in)  :: temperature_fl(istartcol:iendcol,nlev)
    ! Gas mole fractions at full levels (mol mol-1), dimensioned (ncol,nlev,nmaxgas)
    real(jprb),            intent(in)  :: mole_fraction_fl(ncol,nlev,nmaxgas)
    ! Optional concentration scaling of each gas
    real(jprb), optional,  intent(in)  :: concentration_scaling(nmaxgas)
    
    ! Output variables

    ! Layer absorption optical depth for each g point
    real(jprb),            intent(out) :: optical_depth_fl(this%ng,nlev,istartcol:iendcol)
    ! In the shortwave only, the Rayleigh scattering optical depth
    real(jprb),  optional, intent(out) :: rayleigh_od_fl(this%ng,nlev,istartcol:iendcol)

    ! Local variables

    real(jprb), pointer :: molar_abs(:,:,:), molar_abs_conc(:,:,:,:)

    ! Natural logarithm of pressure at full levels
    real(jprb) :: log_pressure_fl(nlev)

    ! Optical depth of single gas at one point in space versus
    ! spectral interval
    !real(jprb) :: od_single_gas(this%ng)

    real(jprb) :: multiplier(nlev), simple_multiplier(nlev), global_multiplier, temperature1
    real(jprb) :: scaling
    real(jprb) :: local_concentration_scaling(nmaxgas)

    ! Indices and weights in temperature, pressure and concentration interpolation
    real(jprb) :: pindex1, tindex1, cindex1
    real(jprb) :: pw1(nlev), pw2(nlev), tw1(nlev), tw2(nlev), cw1(nlev), cw2(nlev)
    integer    :: ip1(nlev), it1(nlev), ic1(nlev)

    ! Natural logarithm of mole fraction at one point
    real(jprb) :: log_conc

    ! Minimum mole fraction in look-up-table
    real(jprb) :: mole_frac1

    integer :: jcol, jlev, jgas, igascode

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_ecckd:calc_optical_depth',0,hook_handle)

    global_multiplier = 1.0_jprb / (AccelDueToGravity * 0.001_jprb * AirMolarMass)
    local_concentration_scaling = 1.0_jprb
    if (present(concentration_scaling)) local_concentration_scaling = concentration_scaling

    do jcol = istartcol,iendcol

      log_pressure_fl = log(0.5_jprb * (pressure_hl(jcol,1:nlev)+pressure_hl(jcol,2:nlev+1)))

      do jlev = 1,nlev
        ! Find interpolation points in pressure
        pindex1 = (log_pressure_fl(jlev)-this%log_pressure1) &
             &    / this%d_log_pressure
        pindex1 = 1.0_jprb + max(0.0_jprb, min(pindex1, this%npress-1.0001_jprb))
        ip1(jlev) = int(pindex1)
        pw2(jlev) = pindex1 - ip1(jlev)
        pw1(jlev) = 1.0_jprb - pw2(jlev)

        ! Find interpolation points in temperature
        temperature1 = pw1(jlev)*this%temperature1(ip1(jlev)) &
             &       + pw2(jlev)*this%temperature1(ip1(jlev)+1)
        tindex1 = (temperature_fl(jcol,jlev) - temperature1) &
             &    / this%d_temperature
        tindex1 = 1.0_jprb + max(0.0_jprb, min(tindex1, this%ntemp-1.0001_jprb))
        it1(jlev) = int(tindex1)
        tw2(jlev) = tindex1 - it1(jlev)
        tw1(jlev) = 1.0_jprb - tw2(jlev)

        ! Concentration multiplier
        simple_multiplier(jlev) = global_multiplier &
             &  * (pressure_hl(jcol,jlev+1) - pressure_hl(jcol,jlev))
      end do

      optical_depth_fl(:,:,jcol) = 0.0_jprb
      
      do jgas = 1,this%ngas

        associate (single_gas => this%single_gas(jgas))
          igascode = this%single_gas(jgas)%i_gas_code
          
          select case (single_gas%i_conc_dependence)
            
          case (IConcDependenceLinear)
            molar_abs => this%single_gas(jgas)%molar_abs
            multiplier = simple_multiplier * mole_fraction_fl(jcol,:,igascode)

            multiplier = multiplier * local_concentration_scaling(igascode)
            do jlev = 1,nlev
              optical_depth_fl(:,jlev,jcol) = optical_depth_fl(:,jlev,jcol) &
                   &   + multiplier(jlev) * ((tw1(jlev)) * (pw1(jlev) * molar_abs(:,ip1(jlev),it1(jlev)) &
                   &                                       +pw2(jlev) * molar_abs(:,ip1(jlev)+1,it1(jlev))) &
                   &                        +(tw2(jlev)) * (pw1(jlev) * molar_abs(:,ip1(jlev),it1(jlev)+1) &
                   &                                       +pw2(jlev) * molar_abs(:,ip1(jlev)+1,it1(jlev)+1)))
            end do

          case (IConcDependenceRelativeLinear)
            molar_abs => this%single_gas(jgas)%molar_abs

            multiplier = simple_multiplier &
                   &  * (mole_fraction_fl(jcol,:,igascode)*local_concentration_scaling(igascode) &
                   &     - single_gas%reference_mole_frac)
            
            do jlev = 1,nlev
              optical_depth_fl(:,jlev,jcol) = optical_depth_fl(:,jlev,jcol) &
                   &     + multiplier(jlev) * ((tw1(jlev)) * (pw1(jlev) * molar_abs(:,ip1(jlev),it1(jlev)) &
                   &                                         +pw2(jlev) * molar_abs(:,ip1(jlev)+1,it1(jlev))) &
                   &                         + (tw2(jlev)) * (pw1(jlev) * molar_abs(:,ip1(jlev),it1(jlev)+1) &
                   &                                         +pw2(jlev) * molar_abs(:,ip1(jlev)+1,it1(jlev)+1)))
            end do

          case (IConcDependenceNone)
            ! Composite gases
            molar_abs => this%single_gas(jgas)%molar_abs
            do jlev = 1,nlev
              optical_depth_fl(:,jlev,jcol) = optical_depth_fl(:,jlev,jcol) &
                   &   + simple_multiplier(jlev) * ((tw1(jlev)) * (pw1(jlev) * molar_abs(:,ip1(jlev),it1(jlev)) &
                   &                                              +pw2(jlev) * molar_abs(:,ip1(jlev)+1,it1(jlev))) &
                   &                              + (tw2(jlev)) * (pw1(jlev) * molar_abs(:,ip1(jlev),it1(jlev)+1) &
                   &                                              +pw2(jlev) * molar_abs(:,ip1(jlev)+1,it1(jlev)+1)))
            end do

          case (IConcDependenceLUT)

            scaling = local_concentration_scaling(igascode)
            
            ! Logarithmic interpolation in concentration space
            molar_abs_conc => this%single_gas(jgas)%molar_abs_conc
            mole_frac1 = exp(single_gas%log_mole_frac1)
            do jlev = 1,nlev
              ! Take care of mole_fraction == 0
              log_conc = log(max(mole_fraction_fl(jcol,jlev,igascode)*scaling, mole_frac1))
              cindex1  = (log_conc - single_gas%log_mole_frac1) / single_gas%d_log_mole_frac
              cindex1  = 1.0_jprb + max(0.0_jprb, min(cindex1, single_gas%n_mole_frac-1.0001_jprb))
              ic1(jlev) = int(cindex1)
              cw2(jlev) = cindex1 - ic1(jlev)
              cw1(jlev) = 1.0_jprb - cw2(jlev)
            end do
              ! od_single_gas = cw1 * (tw1 * (pw1 * molar_abs_conc(:,ip1,it1,ic1) &
              !      &                       +pw2 * molar_abs_conc(:,ip1+1,it1,ic1)) &
              !      &                +tw2 * (pw1 * molar_abs_conc(:,ip1,it1+1,ic1) &
              !      &                       +pw2 * molar_abs_conc(:,ip1+1,it1+1,ic1))) &
              !      &         +cw2 * (tw1 * (pw1 * molar_abs_conc(:,ip1,it1,ic1+1) &
              !      &                       +pw2 * molar_abs_conc(:,ip1+1,it1,ic1+1)) &
              !      &                +tw2 * (pw1 * molar_abs_conc(:,ip1,it1+1,ic1+1) &
              !      &                       +pw2 * molar_abs_conc(:,ip1+1,it1+1,ic1+1)))
            do jlev = 1,nlev
              optical_depth_fl(:,jlev,jcol) = optical_depth_fl(:,jlev,jcol) &
                   &  + (simple_multiplier(jlev) * mole_fraction_fl(jcol,jlev,igascode) * scaling) * ( &
                   &      (cw1(jlev) * tw1(jlev) * pw1(jlev)) * molar_abs_conc(:,ip1(jlev),it1(jlev),ic1(jlev)) &
                   &     +(cw1(jlev) * tw1(jlev) * pw2(jlev)) * molar_abs_conc(:,ip1(jlev)+1,it1(jlev),ic1(jlev)) &
                   &     +(cw1(jlev) * tw2(jlev) * pw1(jlev)) * molar_abs_conc(:,ip1(jlev),it1(jlev)+1,ic1(jlev)) &
                   &     +(cw1(jlev) * tw2(jlev) * pw2(jlev)) * molar_abs_conc(:,ip1(jlev)+1,it1(jlev)+1,ic1(jlev)) &
                   &     +(cw2(jlev) * tw1(jlev) * pw1(jlev)) * molar_abs_conc(:,ip1(jlev),it1(jlev),ic1(jlev)+1) &
                   &     +(cw2(jlev) * tw1(jlev) * pw2(jlev)) * molar_abs_conc(:,ip1(jlev)+1,it1(jlev),ic1(jlev)+1) &
                   &     +(cw2(jlev) * tw2(jlev) * pw1(jlev)) * molar_abs_conc(:,ip1(jlev),it1(jlev)+1,ic1(jlev)+1) &
                   &     +(cw2(jlev) * tw2(jlev) * pw2(jlev)) * molar_abs_conc(:,ip1(jlev)+1,it1(jlev)+1,ic1(jlev)+1))
            end do
          end select
            
        end associate

      end do

      ! Ensure the optical depth is not negative
      optical_depth_fl(:,:,jcol) = max(0.0_jprb, optical_depth_fl(:,:,jcol))

      ! Rayleigh scattering
      if (this%is_sw .and. present(rayleigh_od_fl)) then
        do jlev = 1,nlev
          rayleigh_od_fl(:,jlev,jcol) = global_multiplier &
               &  * (pressure_hl(jcol,jlev+1) - pressure_hl(jcol,jlev)) * this%rayleigh_molar_scat
        end do
      end if

    end do

    if (lhook) call dr_hook('radiation_ecckd:calc_optical_depth',1,hook_handle)

  end subroutine calc_optical_depth_ckd_model


  !---------------------------------------------------------------------
  ! Vectorized variant of above routine
  subroutine calc_optical_depth_ckd_model_vec(this, ncol, nlev, istartcol, iendcol, nmaxgas, &
       &  pressure_hl, temperature_fl, mole_fraction_fl, &
       &  optical_depth_fl, rayleigh_od_fl, concentration_scaling)

    use yomhook,             only : lhook, dr_hook, jphook
    use radiation_constants, only : AccelDueToGravity

    ! Input variables

    class(ckd_model_type), intent(in), target  :: this
    ! Number of columns, levels and input gases
    integer,               intent(in)  :: ncol, nlev, nmaxgas, istartcol, iendcol
    ! Pressure at half levels (Pa), dimensioned (ncol,nlev+1)
    real(jprb),            intent(in)  :: pressure_hl(ncol,nlev+1)
    ! Temperature at full levels (K), dimensioned (ncol,nlev)
    real(jprb),            intent(in)  :: temperature_fl(istartcol:iendcol,nlev)
    ! Gas mole fractions at full levels (mol mol-1), dimensioned (ncol,nlev,nmaxgas)
    real(jprb),            intent(in)  :: mole_fraction_fl(ncol,nlev,nmaxgas)
    ! Optional concentration scaling of each gas
    real(jprb), optional,  intent(in)  :: concentration_scaling(nmaxgas)
    
    ! Output variables

    ! Layer absorption optical depth for each g point
    real(jprb),            intent(out) :: optical_depth_fl(this%ng,nlev,istartcol:iendcol)
    ! In the shortwave only, the Rayleigh scattering optical depth
    real(jprb),  optional, intent(out) :: rayleigh_od_fl(this%ng,nlev,istartcol:iendcol)

    ! Local variables

    real(jprb), pointer :: molar_abs(:,:,:), molar_abs_conc(:,:,:,:)

    ! Natural logarithm of pressure at full levels
    real(jprb) :: log_pressure_fl

    ! Optical depth of single gas at one point in space versus
    ! spectral interval
    !real(jprb) :: od_single_gas(this%ng)

    real(jprb) :: multiplier, simple_multiplier(ncol,nlev), global_multiplier, temperature1
    real(jprb) :: scaling
    real(jprb) :: local_concentration_scaling(nmaxgas)

    ! Indices and weights in temperature, pressure and concentration interpolation
    real(jprb) :: pindex1, tindex1, cindex1
    real(jprb) :: pw1(ncol,nlev), pw2(ncol,nlev), tw1(ncol,nlev), tw2(ncol,nlev), cw1(ncol,nlev), cw2(ncol,nlev)
    integer    :: ip1(ncol,nlev), it1(ncol,nlev), ic1(ncol,nlev)

    ! Natural logarithm of mole fraction at one point
    real(jprb) :: log_conc

    ! Minimum mole fraction in look-up-table
    real(jprb) :: mole_frac1

    ! Layer absorption optical depth for each g point (memory layout adjusted to vectorization)
    real(jprb) :: od_fl(ncol,this%ng,nlev)

    integer :: jcol, jlev, jgas, igascode, jg

    real(jphook) :: hook_handle

    if (lhook) call dr_hook('radiation_ecckd:calc_optical_depth_vec',0,hook_handle)

    global_multiplier = 1.0_jprb / (AccelDueToGravity * 0.001_jprb * AirMolarMass)
    local_concentration_scaling = 1._jprb
    if (present(concentration_scaling)) local_concentration_scaling = concentration_scaling

    od_fl(:,:,:) = 0.0_jprb

    do jlev = 1,nlev
      do jcol = istartcol,iendcol

        log_pressure_fl = log(0.5_jprb * (pressure_hl(jcol,jlev)+pressure_hl(jcol,jlev+1)))

        ! Find interpolation points in pressure
        pindex1 = (log_pressure_fl-this%log_pressure1) &
             &    / this%d_log_pressure
        pindex1 = 1.0_jprb + max(0.0_jprb, min(pindex1, this%npress-1.0001_jprb))
        ip1(jcol,jlev) = int(pindex1)
        pw2(jcol,jlev) = pindex1 - ip1(jcol,jlev)
        pw1(jcol,jlev) = 1.0_jprb - pw2(jcol,jlev)

        ! Find interpolation points in temperature
        temperature1 = pw1(jcol,jlev)*this%temperature1(ip1(jcol,jlev)) &
             &       + pw2(jcol,jlev)*this%temperature1(ip1(jcol,jlev)+1)
        tindex1 = (temperature_fl(jcol,jlev) - temperature1) &
             &    / this%d_temperature
        tindex1 = 1.0_jprb + max(0.0_jprb, min(tindex1, this%ntemp-1.0001_jprb))
        it1(jcol,jlev) = int(tindex1)
        tw2(jcol,jlev) = tindex1 - it1(jcol,jlev)
        tw1(jcol,jlev) = 1.0_jprb - tw2(jcol,jlev)

        ! Concentration multiplier
        simple_multiplier(jcol,jlev) = global_multiplier &
             &  * (pressure_hl(jcol,jlev+1) - pressure_hl(jcol,jlev))
      end do
    end do

    do jgas = 1,this%ngas

      associate (single_gas => this%single_gas(jgas))
        igascode = this%single_gas(jgas)%i_gas_code
          
        select case (single_gas%i_conc_dependence)
            
        case (IConcDependenceLinear)
          molar_abs => this%single_gas(jgas)%molar_abs

          do jlev = 1,nlev
            do jg = 1, this%ng
              do jcol = istartcol,iendcol
                multiplier = simple_multiplier(jcol,jlev) * mole_fraction_fl(jcol,jlev,igascode) &
                   &                * local_concentration_scaling(igascode)

                od_fl(jcol,jg,jlev) = od_fl(jcol,jg,jlev) &
                   &        + (multiplier*tw1(jcol,jlev)) * (pw1(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev),it1(jcol,jlev)) &
                   &                +pw2(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev)+1,it1(jcol,jlev))) &
                   &        + (multiplier*tw2(jcol,jlev)) * (pw1(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev),it1(jcol,jlev)+1) &
                   &                +pw2(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev)+1,it1(jcol,jlev)+1))
              end do
            end do
          end do

        case (IConcDependenceRelativeLinear)
          molar_abs => this%single_gas(jgas)%molar_abs

          do jlev = 1,nlev
            do jg = 1, this%ng
              do jcol = istartcol,iendcol
                 multiplier = simple_multiplier(jcol,jlev)  * (mole_fraction_fl(jcol,jlev,igascode) &
                   & * local_concentration_scaling(igascode) &
                   & - single_gas%reference_mole_frac)

                od_fl(jcol,jg,jlev) = od_fl(jcol,jg,jlev) &
                   &        + (multiplier*tw1(jcol,jlev)) * (pw1(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev),it1(jcol,jlev)) &
                   &                +pw2(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev)+1,it1(jcol,jlev))) &
                   &        + (multiplier*tw2(jcol,jlev)) * (pw1(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev),it1(jcol,jlev)+1) &
                   &                +pw2(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev)+1,it1(jcol,jlev)+1))
              end do
            end do
          end do

        case (IConcDependenceNone)
          ! Composite gases
          molar_abs => this%single_gas(jgas)%molar_abs

          do jlev = 1,nlev
            do jg = 1, this%ng
              do jcol = istartcol,iendcol
                od_fl(jcol,jg,jlev) = od_fl(jcol,jg,jlev) &
                   &        + (simple_multiplier(jcol,jlev)*tw1(jcol,jlev)) *   &
                   &                (pw1(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev),it1(jcol,jlev)) &
                   &                +pw2(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev)+1,it1(jcol,jlev))) &
                   &        + (simple_multiplier(jcol,jlev)*tw2(jcol,jlev)) *   &
                   &                (pw1(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev),it1(jcol,jlev)+1) &
                   &                +pw2(jcol,jlev) * molar_abs(jg,ip1(jcol,jlev)+1,it1(jcol,jlev)+1))
              end do
            end do
          end do

          case (IConcDependenceLUT)
            scaling = local_concentration_scaling(igascode)
            ! Logarithmic interpolation in concentration space
            molar_abs_conc => this%single_gas(jgas)%molar_abs_conc
            mole_frac1 = exp(single_gas%log_mole_frac1)

            do jlev = 1,nlev
              do jcol = istartcol,iendcol
                ! Take care of mole_fraction == 0
                log_conc = log(max(mole_fraction_fl(jcol,jlev,igascode)*scaling, mole_frac1))
                cindex1  = (log_conc - single_gas%log_mole_frac1) / single_gas%d_log_mole_frac
                cindex1  = 1.0_jprb + max(0.0_jprb, min(cindex1, single_gas%n_mole_frac-1.0001_jprb))
                ic1(jcol,jlev) = int(cindex1)
                cw2(jcol,jlev) = cindex1 - ic1(jcol,jlev)
                cw1(jcol,jlev) = 1.0_jprb - cw2(jcol,jlev)
              end do
            end do

          do jlev = 1,nlev
            do jg = 1, this%ng
!NEC$ select_vector
              do jcol = istartcol,iendcol

                od_fl(jcol,jg,jlev) = od_fl(jcol,jg,jlev) &
                   &  + (simple_multiplier(jcol,jlev) * mole_fraction_fl(jcol,jlev,igascode) *scaling) * ( &
                   &      (cw1(jcol,jlev) * tw1(jcol,jlev) * pw1(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev),it1(jcol,jlev),ic1(jcol,jlev)) &
                   &     +(cw1(jcol,jlev) * tw1(jcol,jlev) * pw2(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev)+1,it1(jcol,jlev),ic1(jcol,jlev)) &
                   &     +(cw1(jcol,jlev) * tw2(jcol,jlev) * pw1(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev),it1(jcol,jlev)+1,ic1(jcol,jlev)) &
                   &     +(cw1(jcol,jlev) * tw2(jcol,jlev) * pw2(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev)+1,it1(jcol,jlev)+1,ic1(jcol,jlev)) &
                   &     +(cw2(jcol,jlev) * tw1(jcol,jlev) * pw1(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev),it1(jcol,jlev),ic1(jcol,jlev)+1) &
                   &     +(cw2(jcol,jlev) * tw1(jcol,jlev) * pw2(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev)+1,it1(jcol,jlev),ic1(jcol,jlev)+1) &
                   &     +(cw2(jcol,jlev) * tw2(jcol,jlev) * pw1(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev),it1(jcol,jlev)+1,ic1(jcol,jlev)+1) &
                   &     +(cw2(jcol,jlev) * tw2(jcol,jlev) * pw2(jcol,jlev)) * &
                   &      molar_abs_conc(jg,ip1(jcol,jlev)+1,it1(jcol,jlev)+1,ic1(jcol,jlev)+1))
              end do
            end do
          end do
        end select
            
      end associate

      ! Ensure the optical depth is not negative
      do jcol = istartcol,iendcol
        do jlev = 1,nlev
          do jg = 1, this%ng
            optical_depth_fl(jg,jlev,jcol) = max(0.0_jprb, od_fl(jcol,jg,jlev))
          end do
        end do
      end do

      ! Rayleigh scattering
      if (this%is_sw .and. present(rayleigh_od_fl)) then
        do jcol = istartcol,iendcol
          do jlev = 1,nlev
            do jg = 1, this%ng
              rayleigh_od_fl(jg,jlev,jcol) = global_multiplier &
               &  * (pressure_hl(jcol,jlev+1) - pressure_hl(jcol,jlev)) * this%rayleigh_molar_scat(jg)
            end do
          end do
        end do
      end if

    end do

    if (lhook) call dr_hook('radiation_ecckd:calc_optical_depth_vec',1,hook_handle)

  end subroutine calc_optical_depth_ckd_model_vec

  
  !---------------------------------------------------------------------
  ! Calculate the Planck function integrated across each of the g
  ! points of this correlated k-distribution model, for a given
  ! temperature, where Planck function is defined as the flux emitted
  ! by a black body (rather than radiance)
  subroutine calc_planck_function(this, nt, temperature, planck)

    class(ckd_model_type), intent(in)  :: this
    integer,    intent(in)  :: nt
    real(jprb), intent(in)  :: temperature(:) ! K
    real(jprb), intent(out) :: planck(this%ng,nt) ! W m-2

    real(jprb) :: tindex1, tw1, tw2
    integer    :: it1, jt

    do jt = 1,nt
      tindex1 = (temperature(jt) - this%temperature1_planck) &
           &   * (1.0_jprb / this%d_temperature_planck)
      if (tindex1 >= 0) then
        ! Normal interpolation, and extrapolation for high temperatures
        tindex1 = 1.0_jprb + tindex1
        it1 = min(int(tindex1), this%nplanck-1)
        tw2 = tindex1 - it1
        tw1 = 1.0_jprb - tw2
        planck(:,jt) = tw1 * this%planck_function(:,it1) &
             &       + tw2 * this%planck_function(:,it1+1)
      else
        ! Interpolate linearly to zero
        planck(:,jt) = this%planck_function(:,1) &
             &       * (temperature(jt)/this%temperature1_planck)
      end if
    end do

  end subroutine calc_planck_function


  !---------------------------------------------------------------------
  ! Device-resident counterpart of calc_planck_function. The model and its
  ! coefficient tables, input temperatures and output array must be present.
  ! Keep this separate from the host entry point so callers can explicitly
  ! manage the lifetime of intermediate arrays.
  subroutine calc_planck_function_acc(this, nt, temperature, planck)
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: nt
    real(jprb), intent(in) :: temperature(:)
    real(jprb), intent(out) :: planck(this%ng,nt)
    real(jprb) :: tindex1, tw1, tw2
    integer :: it1, jt, jg

    !$acc parallel loop collapse(2) default(present) async(1) private(tindex1,tw1,tw2,it1)
    do jt = 1,nt
      do jg = 1,this%ng
        tindex1 = (temperature(jt) - this%temperature1_planck) &
             &   * (1.0_jprb / this%d_temperature_planck)
        if (tindex1 >= 0) then
          tindex1 = 1.0_jprb + tindex1
          it1 = min(int(tindex1), this%nplanck-1)
          tw2 = tindex1 - it1
          tw1 = 1.0_jprb - tw2
          planck(jg,jt) = tw1 * this%planck_function(jg,it1) &
               &        + tw2 * this%planck_function(jg,it1+1)
        else
          planck(jg,jt) = this%planck_function(jg,1) &
               &        * (temperature(jt)/this%temperature1_planck)
        end if
      end do
    end do
    !$acc end parallel loop
  end subroutine calc_planck_function_acc

  ! Independent OpenMP-target stepping stone. This host-input/host-output
  ! interface deliberately transfers current values on every call; it does not
  ! yet implement the resident-storage contract of the OpenACC routine.
  subroutine calc_planck_function_omp(this, nt, temperature, planck)
    class(ckd_model_type), intent(in) :: this
    integer, intent(in) :: nt
    real(jprb), intent(in) :: temperature(:)
    real(jprb), intent(out) :: planck(this%ng,nt)
    integer :: ng, nplanck, it1, jt, jg
    real(jprb) :: temperature1, delta_temperature, tindex1, tw1, tw2

    ng = this%ng
    nplanck = this%nplanck
    temperature1 = this%temperature1_planck
    delta_temperature = this%d_temperature_planck
    associate(table => this%planck_function)
      !$omp target teams distribute parallel do collapse(2) &
      !$omp& map(to:temperature,table) map(from:planck) &
      !$omp& firstprivate(ng,nplanck,temperature1,delta_temperature) private(tindex1,tw1,tw2,it1)
      do jt = 1,nt
        do jg = 1,ng
          tindex1 = (temperature(jt)-temperature1) * (1.0_jprb/delta_temperature)
          if (tindex1 >= 0) then
            tindex1 = 1.0_jprb + tindex1
            it1 = min(int(tindex1),nplanck-1)
            tw2 = tindex1-it1
            tw1 = 1.0_jprb-tw2
            planck(jg,jt) = tw1*table(jg,it1) + tw2*table(jg,it1+1)
          else
            planck(jg,jt) = table(jg,1) * (temperature(jt)/temperature1)
          endif
        enddo
      enddo
      !$omp end target teams distribute parallel do
    end associate
  end subroutine calc_planck_function_omp
  

  !---------------------------------------------------------------------
  ! Return the spectral solar irradiance integrated over each g point
  ! of a solar correlated k-distribution model, given the
  ! total_solar_irradiance
  subroutine calc_incoming_sw(this, total_solar_irradiance, &
       &                      spectral_solar_irradiance, &
       &                      solar_spectral_multiplier)

    use radiation_io, only : nulerr, radiation_abort

    class(ckd_model_type), intent(in)    :: this
    real(jprb),            intent(in)    :: total_solar_irradiance ! W m-2
    real(jprb),            intent(inout) :: spectral_solar_irradiance(:,:) ! W m-2
    real(jprb), optional,  intent(in)    :: solar_spectral_multiplier

    if (.not. present(solar_spectral_multiplier)) then
      spectral_solar_irradiance &
           &  = spread(total_solar_irradiance * this%norm_solar_irradiance, &
           &           2, size(spectral_solar_irradiance,2))
    else if (allocated(this%norm_amplitude_solar_irradiance)) then
      spectral_solar_irradiance &
           &  = spread(total_solar_irradiance * (this%norm_solar_irradiance &
           &   + solar_spectral_multiplier*this%norm_amplitude_solar_irradiance), &
           &           2, size(spectral_solar_irradiance,2))
    else if (solar_spectral_multiplier == 0.0_jprb) then
      spectral_solar_irradiance &
           &  = spread(total_solar_irradiance * this%norm_solar_irradiance, &
           &           2, size(spectral_solar_irradiance,2))
    else
      write(nulerr, '(a)') '*** Error in calc_incoming_sw: no information present on solar cycle'
      call radiation_abort()
    end if

  end subroutine calc_incoming_sw

  ! Device counterpart; the model, coefficient tables and output are present.
  subroutine calc_incoming_sw_acc(this,total_solar_irradiance,spectral_solar_irradiance,solar_spectral_multiplier)
    use radiation_io, only : nulerr, radiation_abort
    class(ckd_model_type), intent(in) :: this
    real(jprb), intent(in) :: total_solar_irradiance,solar_spectral_multiplier
    real(jprb), intent(out) :: spectral_solar_irradiance(:,:)
    integer :: jg,jcol
    if (solar_spectral_multiplier /= 0.0_jprb .and. .not. allocated(this%norm_amplitude_solar_irradiance)) then
      write(nulerr, '(a)') '*** Error in calc_incoming_sw: no information present on solar cycle'
      call radiation_abort()
    end if
    if (solar_spectral_multiplier == 0.0_jprb) then
      !$acc parallel loop collapse(2) default(present) async(1)
      do jcol=1,size(spectral_solar_irradiance,2)
        do jg=1,this%ng
          spectral_solar_irradiance(jg,jcol)=total_solar_irradiance*this%norm_solar_irradiance(jg)
        end do
      end do
      !$acc end parallel loop
    else
      !$acc parallel loop collapse(2) default(present) async(1)
      do jcol=1,size(spectral_solar_irradiance,2)
        do jg=1,this%ng
          spectral_solar_irradiance(jg,jcol)=total_solar_irradiance*(this%norm_solar_irradiance(jg) &
               & +solar_spectral_multiplier*this%norm_amplitude_solar_irradiance(jg))
        end do
      end do
      !$acc end parallel loop
    end if
  end subroutine calc_incoming_sw_acc

end module radiation_ecckd
