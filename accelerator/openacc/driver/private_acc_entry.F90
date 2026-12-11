subroutine ecrad_private_acc_run_mode(mode) bind(c)
  use iso_c_binding, only : c_int
  use openacc, only : acc_init, acc_shutdown, acc_device_nvidia, acc_get_num_devices, acc_on_device
  implicit none
  integer(c_int), value, intent(in) :: mode
  logical :: on_device
#ifdef ECRAD_ACC_REENTRY_TEST
  integer :: offset, nargs
#endif
  external :: ecrad_private_acc_driver, ecrad_private_acc_host_driver

  if (mode == 0_c_int) then
    call ecrad_private_acc_host_driver()
    return
  end if
  if (mode /= 1_c_int) error stop 'Invalid private OpenACC mode'
  if (acc_get_num_devices(acc_device_nvidia) == 0) error stop 'No NVIDIA device for private OpenACC mode'
  call acc_init(acc_device_nvidia)
  on_device = .false.
  !$acc parallel copyout(on_device) num_gangs(1) vector_length(1)
  on_device = acc_on_device(acc_device_nvidia)
  !$acc end parallel
  if (.not. on_device) error stop 'Private OpenACC mode did not execute on a NVIDIA device'
#ifdef ECRAD_ACC_REENTRY_TEST
  nargs = command_argument_count()
  if (nargs /= 3 .and. nargs /= 9) error stop 'Supply either one or three config/input/output triples'
  do offset = 0, nargs-3, 3
    write(*,'(a,i0)') 'Private setup/run/teardown cycle ', offset/3+1
    call ecrad_private_acc_driver(offset)
  end do
  write(*,'(a)') 'Private cycles completed before runtime shutdown'
#else
  call ecrad_private_acc_driver(0)
#endif
  ! This experimental executable owns the runtime for a single invocation.
  ! Shutdown releases its process-lifetime coefficient mappings.
  call acc_shutdown(acc_device_nvidia)
end subroutine ecrad_private_acc_run_mode
