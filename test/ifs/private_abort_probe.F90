! (C) Copyright 2026- ECMWF.
! This software is licensed under the Apache Licence Version 2.0; see COPYING.
program private_abort_probe
  use iso_c_binding, only : c_int
  use radiation_io, only : radiation_abort, nulerr
  use radiation_flux, only : flux_type
  use radiation_config, only : config_type
  implicit none

  interface
    function c_raise(signal) bind(c, name='raise') result(status)
      import c_int
      integer(c_int), value :: signal
      integer(c_int) :: status
    end function c_raise
  end interface
  type(config_type) :: config
  type(flux_type) :: flux
  character(len=32) :: mode
  integer(c_int) :: signal_status

  call get_command_argument(1, mode)
  select case (mode)
  case ('noarg')
    call radiation_abort()
  case ('message')
    call radiation_abort('private abort control message')
  case ('flux')
    config%do_lw = .true.
    config%do_clear = .false.
    config%do_save_spectral_flux = .true.
    config%n_spec_lw = 0
    call flux%allocate(config, 1, 1, 1)
  ! Deliberate checker fixtures, not implementations of the abort routine.
  case ('fake-zero')
    write(nulerr,'(a)') 'Error in radiation scheme'
    stop 0
  case ('fake-wrong')
    write(nulerr,'(a)') 'wrong diagnostic'
    stop 1
  case ('fake-crash')
    write(nulerr,'(a)') 'Error in radiation scheme'
    flush(nulerr)
    signal_status = c_raise(11_c_int) ! POSIX SIGSEGV on the Linux-only private backend
    stop 93
  case ('fake-good')
    write(nulerr,'(a)') 'Error in radiation scheme'
    stop 1
  case ('fake-launch')
    write(nulerr,'(a)') 'Error in radiation scheme'
    write(nulerr,'(a)') 'launch CUDA kernel (synthetic notification)'
    stop 1
  case default
    stop 94
  end select
  write(nulerr,'(a)') 'UNEXPECTED ABORT RETURN'
  stop 92
end program private_abort_probe
