  ! Build stable g-point lists so spectral diagnostics visit just their own
  ! bin, in the same order as the unfiltered serial sums.
  subroutine tc_spectral_indices(ng,nspec,spec,offset,points)
    implicit none
    integer, intent(in) :: ng,nspec,spec(ng)
    integer, intent(out) :: offset(nspec+1),points(ng)
    integer :: js,jg,k
    k=1
    points=0
    do js=1,nspec
      offset(js)=k
      do jg=1,ng
        if (spec(jg) /= js) cycle
        points(k)=jg
        k=k+1
      end do
    end do
    offset(nspec+1)=k
  end subroutine tc_spectral_indices

  ! Scratch only: the solver sweeps write g-point-contiguous data, whereas
  ! each diagnostic lane sums across g-points for a single level. Transpose
  ! rectangular tiles so both sides of the copy have some adjacent lanes.
  subroutine tc_transpose_profiles(ng,nreg,nh,first,last,up,dn,up_level,dn_level,direct,direct_level)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nreg,nh,first,last
    real(jprb), intent(in) :: up(ng,nreg,nh,first:last),dn(ng,nreg,nh,first:last)
    real(jprb), intent(out) :: up_level(nh,ng,nreg,first:last),dn_level(nh,ng,nreg,first:last)
    real(jprb), optional, intent(in) :: direct(:,:,:,:)
    real(jprb), optional, intent(out) :: direct_level(:,:,:,:)
    integer, parameter :: Tile=8
    integer :: jc,jr,jlt,jgt,jcell,jl,jg
    !$omp target teams distribute parallel do collapse(5) &
    !$omp& map(present, alloc:up,dn,up_level,dn_level) private(jl,jg)
    do jc=first,last
      do jr=1,nreg
        do jlt=0,(nh-1)/Tile
          do jgt=0,(ng-1)/Tile
            do jcell=0,Tile*Tile-1
              jg=jgt*Tile+mod(jcell,Tile)+1
              jl=jlt*Tile+jcell/Tile+1
              if (jl > nh .or. jg > ng) cycle
              up_level(jl,jg,jr,jc)=up(jg,jr,jl,jc)
              dn_level(jl,jg,jr,jc)=dn(jg,jr,jl,jc)
            end do
          end do
        end do
      end do
    end do
    !$omp end target teams distribute parallel do
    if (present(direct) .and. present(direct_level)) &
         & call tc_transpose_direct(ng,nreg,nh,first,last,direct,direct_level)
  end subroutine tc_transpose_profiles

  subroutine tc_transpose_direct(ng,nreg,nh,first,last,direct,direct_level)
    use parkind1, only : jprb
    implicit none
    integer, intent(in) :: ng,nreg,nh,first,last
    real(jprb), intent(in) :: direct(ng,nreg,nh,first:last)
    real(jprb), intent(out) :: direct_level(nh,ng,nreg,first:last)
    integer, parameter :: Tile=8
    integer :: jc,jr,jlt,jgt,jcell,jl,jg
    !$omp target teams distribute parallel do collapse(5) &
    !$omp& map(present, alloc:direct,direct_level) private(jl,jg)
    do jc=first,last
      do jr=1,nreg
        do jlt=0,(nh-1)/Tile
          do jgt=0,(ng-1)/Tile
            do jcell=0,Tile*Tile-1
              jg=jgt*Tile+mod(jcell,Tile)+1
              jl=jlt*Tile+jcell/Tile+1
              if (jl > nh .or. jg > ng) cycle
              direct_level(jl,jg,jr,jc)=direct(jg,jr,jl,jc)
            end do
          end do
        end do
      end do
    end do
    !$omp end target teams distribute parallel do
  end subroutine tc_transpose_direct
