  ! Like the OpenMP McICA port, pass plain arrays to the target kernels.
  ! Check optional flux fields on the host: AFAR cannot reliably lower
  ! PRESENT on an absent array in a target region.
  subroutine pack_tc_profiles(first,last,nh,nfield,source,up,dn,up_clear,dn_clear,direct,direct_clear)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nfield
    real(jprb), intent(in) :: source(nfield,nh,first:last)
    real(jprb), intent(inout) :: up(:,:),dn(:,:)
    real(jprb), optional, intent(inout) :: up_clear(:,:),dn_clear(:,:),direct(:,:),direct_clear(:,:)
    integer :: nc,clear_offset
    nc=size(up,1)
    clear_offset=nfield/2+1
    call pack_tc_profile_pair(first,last,nh,nfield,source,1,nc,up,dn)
    if (present(up_clear) .and. present(dn_clear)) &
         & call pack_tc_profile_pair(first,last,nh,nfield,source,clear_offset,nc,up_clear,dn_clear)
    if (present(direct)) call pack_tc_profile(first,last,nh,nfield,source,3,nc,direct)
    if (present(direct_clear)) call pack_tc_profile(first,last,nh,nfield,source,nfield,nc,direct_clear)
  end subroutine pack_tc_profiles

  subroutine pack_tc_profile_pair(first,last,nh,nfield,source,slot,nc,up,dn)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nfield,slot,nc
    real(jprb), intent(in) :: source(nfield,nh,first:last)
    real(jprb), intent(inout) :: up(nc,nh),dn(nc,nh)
    integer :: jc,jl
    !$omp target teams distribute parallel do collapse(2) map(present, alloc:source,up,dn)
    do jl=1,nh
      do jc=first,last
        up(jc,jl)=source(slot,jl,jc)
        dn(jc,jl)=source(slot+1,jl,jc)
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_profile_pair

  subroutine pack_tc_profile(first,last,nh,nfield,source,slot,nc,dst)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nfield,slot,nc
    real(jprb), intent(in) :: source(nfield,nh,first:last)
    real(jprb), intent(inout) :: dst(nc,nh)
    integer :: jc,jl
    !$omp target teams distribute parallel do collapse(2) map(present, alloc:source,dst)
    do jl=1,nh
      do jc=first,last
        dst(jc,jl)=source(slot,jl,jc)
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_profile

  subroutine pack_tc_edges(first,last,ng,nfield,source,field1,field2,field3,field4)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,ng,nfield
    real(jprb), intent(in) :: source(nfield,ng,first:last)
    real(jprb), intent(inout) :: field1(:,:),field2(:,:)
    real(jprb), optional, intent(inout) :: field3(:,:),field4(:,:)
    integer :: nc
    nc=size(field1,2)
    call pack_tc_edge_pair(first,last,ng,nfield,source,1,nc,field1,field2)
    if (present(field3)) then
      if (present(field4)) then
        call pack_tc_edge_pair(first,last,ng,nfield,source,3,nc,field3,field4)
      else
        call pack_tc_edge(first,last,ng,nfield,source,3,nc,field3)
      end if
    end if
  end subroutine pack_tc_edges

  subroutine pack_tc_edge_pair(first,last,ng,nfield,source,slot,nc,field1,field2)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,ng,nfield,slot,nc
    real(jprb), intent(in) :: source(nfield,ng,first:last)
    real(jprb), intent(inout) :: field1(ng,nc),field2(ng,nc)
    integer :: jc,jg
    !$omp target teams distribute parallel do collapse(2) map(present, alloc:source,field1,field2)
    do jc=first,last
      do jg=1,ng
        field1(jg,jc)=source(slot,jg,jc)
        field2(jg,jc)=source(slot+1,jg,jc)
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_edge_pair

  subroutine pack_tc_edge(first,last,ng,nfield,source,slot,nc,dst)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,ng,nfield,slot,nc
    real(jprb), intent(in) :: source(nfield,ng,first:last)
    real(jprb), intent(inout) :: dst(ng,nc)
    integer :: jc,jg
    !$omp target teams distribute parallel do collapse(2) map(present, alloc:source,dst)
    do jc=first,last
      do jg=1,ng
        dst(jg,jc)=source(slot,jg,jc)
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_edge

  subroutine pack_tc_spectral(first,last,nh,nspec,nfield,source,up,dn,up_clear,dn_clear,direct,direct_clear)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nspec,nfield
    real(jprb), intent(in) :: source(nfield,nspec,nh,first:last)
    real(jprb), intent(inout) :: up(:,:,:),dn(:,:,:)
    real(jprb), optional, intent(inout) :: up_clear(:,:,:),dn_clear(:,:,:),direct(:,:,:),direct_clear(:,:,:)
    integer :: nc,clear_offset
    nc=size(up,2)
    clear_offset=nfield/2+1
    call pack_tc_band_pair(first,last,nh,nspec,nfield,source,1,nc,up,dn)
    if (present(up_clear) .and. present(dn_clear)) &
         & call pack_tc_band_pair(first,last,nh,nspec,nfield,source,clear_offset,nc,up_clear,dn_clear)
    if (present(direct)) call pack_tc_band(first,last,nh,nspec,nfield,source,3,nc,direct)
    if (present(direct_clear)) call pack_tc_band(first,last,nh,nspec,nfield,source,nfield,nc,direct_clear)
  end subroutine pack_tc_spectral

  subroutine pack_tc_band_pair(first,last,nh,nspec,nfield,source,slot,nc,up,dn)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nspec,nfield,slot,nc
    real(jprb), intent(in) :: source(nfield,nspec,nh,first:last)
    real(jprb), intent(inout) :: up(nspec,nc,nh),dn(nspec,nc,nh)
    integer :: jc,jl,js
    !$omp target teams distribute parallel do collapse(3) map(present, alloc:source,up,dn)
    do jl=1,nh
      do jc=first,last
        do js=1,nspec
          up(js,jc,jl)=source(slot,js,jl,jc)
          dn(js,jc,jl)=source(slot+1,js,jl,jc)
        end do
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_band_pair

  subroutine pack_tc_band(first,last,nh,nspec,nfield,source,slot,nc,dst)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: first,last,nh,nspec,nfield,slot,nc
    real(jprb), intent(in) :: source(nfield,nspec,nh,first:last)
    real(jprb), intent(inout) :: dst(nspec,nc,nh)
    integer :: jc,jl,js
    !$omp target teams distribute parallel do collapse(3) map(present, alloc:source,dst)
    do jl=1,nh
      do jc=first,last
        do js=1,nspec
          dst(js,jc,jl)=source(slot,js,jl,jc)
        end do
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine pack_tc_band
