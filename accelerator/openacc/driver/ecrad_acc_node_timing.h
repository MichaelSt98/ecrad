! (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.
! Adapted from driver/ecrad_benchmark.h in the RRTMG/McICA donor.

  ! Linux CLOCK_MONOTONIC provides a common epoch for all ranks on a node.
  subroutine node_clock(count, rate)
    use iso_c_binding, only : c_int, c_long
    integer(int64), intent(out) :: count
    integer(int64), optional, intent(out) :: rate
    type, bind(c) :: timespec_type
      integer(c_long) :: seconds, nanoseconds
    end type timespec_type
    type(timespec_type) :: timestamp
    interface
      integer(c_int) function gettime(clock_id, timestamp) bind(c, name='clock_gettime')
        import c_int, timespec_type
        integer(c_int), value :: clock_id
        type(timespec_type), intent(out) :: timestamp
      end function gettime
    end interface
    if (gettime(1_c_int, timestamp) /= 0) error stop 'Node benchmark clock failed'
    count = int(timestamp%seconds, int64)*1000000000_int64 + int(timestamp%nanoseconds, int64)
    if (present(rate)) rate = 1000000000_int64
  end subroutine node_clock

  ! One fresh node-local directory per process group; barriers are untimed.
  subroutine node_barrier(iteration)
    use iso_c_binding, only : c_int
    integer, intent(in) :: iteration
    character(len=4096) :: directory, path
    character(len=32) :: value
    integer :: status, rank, nrank, jrank, unit
    integer(int64) :: start, now, rate
    integer(c_int) :: sleep_status
    logical :: ready, exists
    interface
      integer(c_int) function usleep(microseconds) bind(c)
        import c_int
        integer(c_int), value :: microseconds
      end function usleep
    end interface
    call get_environment_variable('ECRAD_BENCHMARK_BARRIER_DIR', directory, status=status)
    if (status /= 0 .or. len_trim(directory) == 0) error stop 'Node benchmark barrier directory required'
    call get_environment_variable('ECRAD_BENCHMARK_RANK', value, status=status)
    if (status /= 0) error stop 'Node benchmark rank required'
    read(value, *, iostat=status) rank
    if (status /= 0) error stop 'Invalid node benchmark rank'
    call get_environment_variable('ECRAD_BENCHMARK_SIZE', value, status=status)
    if (status /= 0) error stop 'Node benchmark group size required'
    read(value, *, iostat=status) nrank
    if (status /= 0) error stop 'Invalid node benchmark group size'
    if (rank < 0 .or. rank >= nrank) error stop 'Node benchmark rank outside group'
    write(path, '(a,a,i0,a,i0)') trim(directory), '/iter-', iteration, '-rank-', rank
    open(newunit=unit, file=trim(path), status='new', action='write', iostat=status)
    if (status /= 0) error stop 'Node benchmark barrier marker already used or not writable'
    close(unit)
    call node_clock(start, rate)
    do
      ready = .true.
      do jrank = 0, nrank-1
        write(path, '(a,a,i0,a,i0)') trim(directory), '/iter-', iteration, '-rank-', jrank
        inquire(file=trim(path), exist=exists)
        ready = ready .and. exists
      end do
      if (ready) exit
      call node_clock(now)
      if (now-start > 300*rate) error stop 'Node benchmark barrier timed out'
      sleep_status = usleep(100_c_int)
    end do
  end subroutine node_barrier
