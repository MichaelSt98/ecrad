! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
! Original LW array formulation, shared with the per-cell OpenACC routine.
! ECRAD_LW_CELL maps a name to its array element or scalar argument.
      factor = (LwDiffusivityWP * 0.5_jprb) * ECRAD_LW_CELL(ssa)
      gamma1 = LwDiffusivityWP - factor*(1.0_jprb + ECRAD_LW_CELL(asymmetry))
      gamma2 = factor * (1.0_jprb - ECRAD_LW_CELL(asymmetry))
      k_exponent = sqrt(max((gamma1 - gamma2) * (gamma1 + gamma2), &
           1.0e-12_jprb))
      if (ECRAD_LW_CELL(od) > 1.0e-3_jprb) then
        exponential = exp(-k_exponent*ECRAD_LW_CELL(od))
        exponential2 = exponential*exponential
        reftrans_factor = 1.0_jprb / (k_exponent + gamma1 + (k_exponent - gamma1)*exponential2)
        ECRAD_LW_CELL(reflectance) = gamma2 * (1.0_jprb - exponential2) * reftrans_factor
        ECRAD_LW_CELL(transmittance) = 2.0_jprb * k_exponent * exponential * reftrans_factor
        ! Linear-in-optical-depth Planck source (Stackhouse and Stephens).
        coeff = (ECRAD_LW_CELL(planck_bot)-ECRAD_LW_CELL(planck_top)) &
             & / (ECRAD_LW_CELL(od)*(gamma1+gamma2))
        coeff_up_top  =  coeff + ECRAD_LW_CELL(planck_top)
        coeff_up_bot  =  coeff + ECRAD_LW_CELL(planck_bot)
        coeff_dn_top  = -coeff + ECRAD_LW_CELL(planck_top)
        coeff_dn_bot  = -coeff + ECRAD_LW_CELL(planck_bot)
        ECRAD_LW_CELL(source_up) = coeff_up_top - ECRAD_LW_CELL(reflectance) * coeff_dn_top &
             & - ECRAD_LW_CELL(transmittance) * coeff_up_bot
        ECRAD_LW_CELL(source_dn) = coeff_dn_bot - ECRAD_LW_CELL(reflectance) * coeff_up_bot &
             & - ECRAD_LW_CELL(transmittance) * coeff_dn_top
      else
        ECRAD_LW_CELL(reflectance) = gamma2 * ECRAD_LW_CELL(od)
        ECRAD_LW_CELL(transmittance) = (1.0_jprb - k_exponent*ECRAD_LW_CELL(od)) &
             & / (1.0_jprb + ECRAD_LW_CELL(od)*(gamma1-k_exponent))
        ! Preserve the historical array routine's thin-layer branch.
        ECRAD_LW_CELL(source_up) = (1.0_jprb - ECRAD_LW_CELL(reflectance) - ECRAD_LW_CELL(transmittance)) &
             & * 0.5 * (ECRAD_LW_CELL(planck_top) + ECRAD_LW_CELL(planck_bot))
        ECRAD_LW_CELL(source_dn) = ECRAD_LW_CELL(source_up)
      end if
