! Private ecCKD optical-depth component adapted from ecCKD by Robin Hogan
! and OpenACC donor 1bd375f9 by Michael Staneker.
! (C) Copyright 2020- ECMWF. Licensed under Apache-2.0; see COPYING.
module radiation_ecckd_optics_acc
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_gas_constants, only : AirMolarMass
  use radiation_ecckd_gas, only : IConcDependenceLinear, IConcDependenceRelativeLinear, &
       & IConcDependenceNone, IConcDependenceLUT
  implicit none
  private
  public :: calc_optical_depth_acc
contains
  ! The caller owns and attaches the model and all allocated coefficient
  ! children, inputs and outputs. Execution is asynchronous on queue 1.
  subroutine calc_optical_depth_acc(this, ncol, nlev, istartcol, iendcol, nmaxgas, &
       & pressure_hl, temperature_fl, mole_fraction_fl, optical_depth_fl, &
       & rayleigh_od_fl, concentration_scaling)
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
end module radiation_ecckd_optics_acc
