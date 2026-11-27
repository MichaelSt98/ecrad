! (C) Copyright 2026- ECMWF.
! Licensed under the Apache Licence Version 2.0; see COPYING.
  ! Node-wide clock: SYSTEM_CLOCK epochs may differ across processes.
  subroutine benchmark_clock(count,rate)
    use iso_c_binding, only : c_int,c_long
    implicit none
    integer(int64), intent(out) :: count
    integer(int64), optional, intent(out) :: rate
    type, bind(c) :: timespec_type
      integer(c_long) :: seconds,nanoseconds
    end type timespec_type
    type(timespec_type) :: timestamp
    integer(c_int) :: status
    interface
      function benchmark_clock_gettime(clock_id,timestamp) bind(c,name='clock_gettime') result(status)
        import c_int,timespec_type
        integer(c_int), value :: clock_id
        type(timespec_type), intent(out) :: timestamp
        integer(c_int) :: status
      end function benchmark_clock_gettime
    end interface
    status=benchmark_clock_gettime(1_c_int,timestamp)
    if (status /= 0) error stop 'benchmark monotonic clock failed'
    count=int(timestamp%seconds,int64)*1000000000_int64+int(timestamp%nanoseconds,int64)
    if (present(rate)) rate=1000000000_int64
  end subroutine benchmark_clock

  ! Optional per-iteration barrier; the launcher supplies a fresh local directory.
  subroutine benchmark_barrier(iteration)
    use iso_c_binding, only : c_int
    implicit none
    integer, intent(in) :: iteration
    character(len=4096) :: directory,path
    character(len=32) :: rank_str,size_str
    integer :: status,rank,nrank,jrank,unit
    integer(int64) :: start,now,rate
    integer(c_int) :: sleep_status
    logical :: ready,exists
    interface
      function benchmark_usleep(microseconds) bind(c,name='usleep') result(result)
        import c_int
        integer(c_int), value :: microseconds
        integer(c_int) :: result
      end function benchmark_usleep
    end interface
    call get_environment_variable('ECRAD_BENCHMARK_BARRIER_DIR',directory,status=status)
    if (status /= 0 .or. len_trim(directory) == 0) return
    call get_environment_variable('ECRAD_BENCHMARK_RANK',rank_str,status=status)
    if (status /= 0) error stop 'benchmark rank missing'
    read(rank_str,*,iostat=status) rank
    if (status /= 0) error stop 'invalid benchmark rank'
    call get_environment_variable('ECRAD_BENCHMARK_SIZE',size_str,status=status)
    if (status /= 0) error stop 'benchmark size missing'
    read(size_str,*,iostat=status) nrank
    if (status /= 0) error stop 'invalid benchmark size'
    if (nrank < 1 .or. rank < 0 .or. rank >= nrank) error stop 'invalid benchmark process group'
    write(path,'(a,a,i0,a,i0)') trim(directory),'/iter-',iteration,'-rank-',rank
    open(newunit=unit,file=trim(path),status='new',action='write',iostat=status)
    if (status /= 0) error stop 'benchmark barrier path must be fresh and writable'
    close(unit)
    call benchmark_clock(start,rate)
    do
      ready=.true.
      do jrank=0,nrank-1
        write(path,'(a,a,i0,a,i0)') trim(directory),'/iter-',iteration,'-rank-',jrank
        inquire(file=trim(path),exist=exists)
        ready=ready.and.exists
      end do
      if (ready) exit
      call benchmark_clock(now)
      if (real(now-start,jprd)/real(rate,jprd) > 300.0_jprd) error stop 'benchmark barrier timeout'
      sleep_status=benchmark_usleep(100_c_int)
    end do
  end subroutine benchmark_barrier
