! Real-coefficient private ecCKD optical-depth and mapping comparison.
! (C) Copyright 2026 ECMWF. Licensed under Apache-2.0; see COPYING.
program private_ecckd_optics
  use, intrinsic :: ieee_arithmetic, only : ieee_is_finite, ieee_value, ieee_quiet_nan
  use openacc, only : acc_on_device, acc_device_host
  use parkind1, only : jprb
  use radiation_ecckd, only : ckd_model_type
  use radiation_ecckd_mapping_acc, only : enter_ecckd_model_acc, exit_ecckd_model_acc
  use radiation_ecckd_optics_acc, only : calc_optical_depth_acc
  use radiation_gas_constants, only : NMaxGases
  implicit none
  integer, parameter :: ncol=67,nlev=9,first=5,last=60
  real(jprb), parameter :: sentinel=-999.0_jprb, absfloor=1.0e-12_jprb
  type(ckd_model_type) :: model
  real(jprb) :: pressure(ncol,nlev+1), temp(first:last,nlev)
  real(jprb) :: mixing(ncol,nlev,NMaxGases), scaling(NMaxGases)
  real(jprb), allocatable :: host(:,:,:), device(:,:,:), hray(:,:,:), dray(:,:,:), corrupt(:,:,:)
  integer :: which,mode,jcol,jlev,on_host,unit
  character(len=1024) :: filename, sw_file, lw_file
  character(len=100) :: snapshot
  if (command_argument_count() == 1) then
    call get_command_argument(1,filename)
    if (trim(filename) /= 'controls') error stop 'unknown test mode'
    allocate(host(2,nlev,ncol),device(2,nlev,ncol),corrupt(2,nlev,ncol))
    host=sentinel
    host(:,:,first:last)=1.0_jprb
    device=host
    if (field_status(host,device) /= 0) error stop 'valid control rejected'
    call negative_controls(host,device)
    print *, 'OPTICS_CPU_CONTROLS_PASSED'
    stop 0
  end if
  if (command_argument_count() /= 2) error stop 'expected SW and LW coefficient files'
  call get_command_argument(1,sw_file)
  call get_command_argument(2,lw_file)
  do which=1,2
    if (which == 1) then
      filename=sw_file
    else
      filename=lw_file
    end if
    call model%read(trim(filename),0)
    if (model%is_sw .neqv. (which == 1)) error stop 'unexpected coefficient spectrum'
    allocate(host(model%ng,nlev,ncol),device(model%ng,nlev,ncol), &
         & hray(model%ng,nlev,ncol),dray(model%ng,nlev,ncol),corrupt(model%ng,nlev,ncol))
    do jlev=1,nlev+1
      do jcol=1,ncol
        pressure(jcol,jlev)=real(5000+18000*jlev+100*jcol,jprb)
      end do
    end do
    do jlev=1,nlev
      do jcol=first,last
        temp(jcol,jlev)=real(195+8*jlev,jprb)+0.125_jprb*real(jcol,jprb)
      end do
    end do
    mixing=1.0e-5_jprb
    do jcol=1,ncol
      mixing(jcol,:,:)=mixing(jcol,:,:)*(1.0_jprb+0.01_jprb*real(jcol,jprb))
    end do
    scaling=0.9_jprb
    device=sentinel
    dray=sentinel
    !$acc enter data copyin(pressure,temp,mixing,scaling,device,dray)
    call enter_ecckd_model_acc(model)
    !$acc serial copyout(on_host)
    on_host=0
    if (acc_on_device(acc_device_host)) on_host=1
    !$acc end serial
    if (on_host /= 0) error stop 'GPU required'
    do mode=1,2
      host=sentinel
      hray=sentinel
      device=sentinel
      dray=sentinel
      !$acc update device(device,dray) async(1)
      if (model%is_sw) then
        if (mode == 1) then
          call model%calc_optical_depth(ncol,nlev,first,last,NMaxGases,pressure,temp,mixing, &
               & host(:,:,first:last),rayleigh_od_fl=hray(:,:,first:last))
          call calc_optical_depth_acc(model,ncol,nlev,first,last,NMaxGases,pressure,temp,mixing, &
               & device(:,:,first:last),rayleigh_od_fl=dray(:,:,first:last))
        else
          call model%calc_optical_depth(ncol,nlev,first,last,NMaxGases,pressure,temp,mixing, &
               & host(:,:,first:last),rayleigh_od_fl=hray(:,:,first:last),concentration_scaling=scaling)
          call calc_optical_depth_acc(model,ncol,nlev,first,last,NMaxGases,pressure,temp,mixing, &
               & device(:,:,first:last),rayleigh_od_fl=dray(:,:,first:last),concentration_scaling=scaling)
        end if
      else
        if (mode == 1) then
          call model%calc_optical_depth(ncol,nlev,first,last,NMaxGases,pressure,temp,mixing,host(:,:,first:last))
          call calc_optical_depth_acc(model,ncol,nlev,first,last,NMaxGases,pressure,temp,mixing,device(:,:,first:last))
        else
          call model%calc_optical_depth(ncol,nlev,first,last,NMaxGases,pressure,temp,mixing, &
               & host(:,:,first:last),concentration_scaling=scaling)
          call calc_optical_depth_acc(model,ncol,nlev,first,last,NMaxGases,pressure,temp,mixing, &
               & device(:,:,first:last),concentration_scaling=scaling)
        end if
      end if
      !$acc update host(device,dray) async(1)
      !$acc wait(1)
      write(snapshot,'("capture-model",i1,"-mode",i1,".bin")') which,mode
      open(newunit=unit,file=trim(snapshot),access='stream',form='unformatted',status='replace')
      write(unit) host,device,hray,dray
      close(unit)
      write(*,*) 'model/mode',which,mode,' abs floor',absfloor,' tolerance',100.0_jprb*epsilon(1.0_jprb)
      call report('absorption',host,device)
      if (field_status(host,device) /= 0) error stop 'absorption check failed'
      call negative_controls(host,device)
      if (model%is_sw) then
        call report('Rayleigh',hray,dray)
        if (field_status(hray,dray) /= 0) error stop 'Rayleigh check failed'
        call negative_controls(hray,dray)
      end if
    end do
    call exit_ecckd_model_acc(model)
    !$acc exit data delete(pressure,temp,mixing,scaling,device,dray)
    deallocate(host,device,hray,dray,corrupt)
    block
      type(ckd_model_type) :: empty
      model=empty
    end block
  end do
  print *, 'PASS active-only comparison and corrupt controls'
contains
  integer function field_status(ref,got) result(status)
    real(jprb), intent(in) :: ref(:,:,:),got(:,:,:)
    real(jprb) :: maxerr,scale
    status=0
    if (.not. all(ieee_is_finite(ref)) .or. .not. all(ieee_is_finite(got))) then
      status=1
      return
    end if
    if (any(ref(:,:,1:first-1)/=sentinel) .or. any(ref(:,:,last+1:ncol)/=sentinel) .or. &
         & any(got(:,:,1:first-1)/=sentinel) .or. any(got(:,:,last+1:ncol)/=sentinel)) then
      status=2
      return
    end if
    maxerr=maxval(abs(got(:,:,first:last)-ref(:,:,first:last)))
    ! Compare the active region only. The floor is in optical-depth units;
    ! it prevents division by zero without admitting the inactive sentinel.
    scale=max(absfloor,maxval(abs(ref(:,:,first:last))))
    if (maxerr > 100.0_jprb*epsilon(1.0_jprb)*scale) status=3
  end function field_status
  subroutine report(label,ref,got)
    character(len=*), intent(in) :: label
    real(jprb), intent(in) :: ref(:,:,:),got(:,:,:)
    real(jprb) :: maxerr,scale,elemrel
    maxerr=maxval(abs(got(:,:,first:last)-ref(:,:,first:last)))
    scale=max(absfloor,maxval(abs(ref(:,:,first:last))))
    elemrel=maxval(abs(got(:,:,first:last)-ref(:,:,first:last)) / &
         & max(absfloor,abs(ref(:,:,first:last))))
    print *, trim(label),' max_abs=',maxerr,' active_max=',scale,' normalized=',maxerr/scale,' pointwise=',elemrel
  end subroutine report
  subroutine negative_controls(ref,got)
    real(jprb), intent(in) :: ref(:,:,:),got(:,:,:)
    real(jprb) :: bump
    corrupt=got
    bump=0.1_jprb*max(absfloor,maxval(abs(ref(:,:,first:last))))
    corrupt(1,1,first)=ref(1,1,first)+bump
    if (field_status(ref,corrupt) /= 3) error stop 'active corruption control not rejected'
    corrupt=got
    corrupt(1,1,first)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (field_status(ref,corrupt) /= 1) error stop 'active NaN control not rejected'
    corrupt=got
    corrupt(1,1,1)=0.0_jprb
    if (field_status(ref,corrupt) /= 2) error stop 'inactive corruption control not rejected'
    corrupt=got
    corrupt(1,1,1)=ieee_value(0.0_jprb,ieee_quiet_nan)
    if (field_status(ref,corrupt) /= 1) error stop 'inactive NaN control not rejected'
    print *, 'PASS active perturbation, active/inactive NaN and inactive sentinel controls'
  end subroutine negative_controls
end program private_ecckd_optics
