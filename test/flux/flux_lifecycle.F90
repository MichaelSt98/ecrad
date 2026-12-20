! (C) Copyright 2026- ECMWF. Licensed under the Apache Licence Version 2.0.
program flux_lifecycle
  use parkind1, only : jprb
  use radiation_config, only : config_type
  use radiation_flux, only : flux_type
  implicit none

  type(config_type) :: config
  type(flux_type) :: flux
  integer :: icase, iclear, iwave, failures, first, last
  logical :: do_lw, do_sw

  failures = 0
  config%n_g_lw = 3
  config%n_g_sw = 4
  config%do_save_spectral_flux = .false.
  config%do_surface_sw_spectral_flux = .false.
  config%do_lw_derivatives = .false.
  config%do_canopy_fluxes_lw = .false.
  config%do_canopy_fluxes_sw = .false.

  ! Both waves first, so the parent reports all five still-associated targets.
  do iwave = 1, 4
    do_lw = iwave == 1 .or. iwave == 2
    do_sw = iwave == 1 .or. iwave == 3
    do iclear = 1, 2
      config%do_lw = do_lw
      config%do_sw = do_sw
      config%do_clear = iclear == 1
      do icase = 1, 4
        ! Restore A exactly after B, then exercise a different shape in C.
        config%do_toa_spectral_flux = icase /= 2
        select case (icase)
        case (1, 3) ! A: one band, columns 2:5
          config%n_bands_lw = 1
          config%n_bands_sw = 1
          first = 2
          last = 5
        case (2) ! B: bands disabled, columns 3:6
          config%n_bands_lw = 2
          config%n_bands_sw = 3
          first = 3
          last = 6
        case (4) ! C: different band counts and column bounds
          config%n_bands_lw = 3
          config%n_bands_sw = 5
          first = 4
          last = 7
        end select
        call flux%allocate(config, first, last, 3)
        if (icase == 2 .and. failures /= 0) print *, 'checking B after explicit deallocation of A'
        call check_fields(config%do_toa_spectral_flux, first, last)
        call flux%deallocate()
        call check_fields(.false., first, last)
        call flux%deallocate()
        call check_fields(.false., first, last)
        ! The parent reaches B with defined, still-associated pointers;
        ! stop before reallocating them in the final A.
        if (icase >= 2 .and. failures /= 0) error stop 'flux lifecycle: stale association through B'
      end do
    end do
  end do

  ! Each target must be released independently, not only under a companion.
  allocate(flux%lw_up_toa_band(1,1))
  call flux%deallocate()
  call check_fields(.false., 1, 1)
  allocate(flux%lw_up_toa_clear_band(1,1))
  call flux%deallocate()
  call check_fields(.false., 1, 1)
  allocate(flux%sw_dn_toa_band(1,1))
  call flux%deallocate()
  call check_fields(.false., 1, 1)
  allocate(flux%sw_up_toa_band(1,1))
  call flux%deallocate()
  call check_fields(.false., 1, 1)
  allocate(flux%sw_up_toa_clear_band(1,1))
  call flux%deallocate()
  call check_fields(.false., 1, 1)
  if (failures /= 0) error stop 'flux lifecycle: independent deallocation'
  print *, 'flux lifecycle passed'

contains

  subroutine check_fields(do_bands, first, last)
    logical, intent(in) :: do_bands
    integer, intent(in) :: first, last
    call check_pointer(flux%lw_up_toa_band, do_bands.and.do_lw, config%n_bands_lw, first, last, 'lw_up')
    call check_pointer(flux%lw_up_toa_clear_band, do_bands.and.do_lw.and.config%do_clear, &
         & config%n_bands_lw, first, last, 'lw_clear')
    call check_pointer(flux%sw_dn_toa_band, do_bands.and.do_sw, config%n_bands_sw, first, last, 'sw_dn')
    call check_pointer(flux%sw_up_toa_band, do_bands.and.do_sw, config%n_bands_sw, first, last, 'sw_up')
    call check_pointer(flux%sw_up_toa_clear_band, do_bands.and.do_sw.and.config%do_clear, &
         & config%n_bands_sw, first, last, 'sw_clear')
  end subroutine check_fields

  subroutine check_pointer(array, expected, nbands, first, last, name)
    real(jprb), pointer, intent(inout) :: array(:,:)
    logical, intent(in) :: expected
    integer, intent(in) :: nbands, first, last
    character(*), intent(in) :: name
    if (associated(array) .neqv. expected) then
      print *, 'unexpected association: ', name, ' expected ', expected
      failures = failures + 1
    else if (expected) then
      if (any(shape(array) /= [nbands,last-first+1]) .or. &
          & any(lbound(array) /= [1,first]) .or. any(ubound(array) /= [nbands,last])) then
        print *, 'unexpected bounds: ', name
        failures = failures + 1
      else
        array = real(nbands + first, jprb)
        if (any(array /= real(nbands + first, jprb))) error stop 'flux storage not writable'
      end if
    end if
  end subroutine check_pointer
end program flux_lifecycle
