! Private OpenACC Tripleclouds component, based on donor 1bd375f9 and
! radiation_regions.F90 -- Properties of horizontal regions in Tripleclouds & SPARTACUS
!
! (C) Copyright 2016- ECMWF.
!
! This software is licensed under the terms of the Apache Licence Version 2.0
! which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
!
! In applying this licence, ECMWF does not waive the privileges and immunities
! granted to it by virtue of its status as an intergovernmental organisation
! nor does it submit to any jurisdiction.
!
! Author:  Robin Hogan
! Email:   r.j.hogan@ecmwf.int
!
! Modifications
!   2017-07-14  R. Hogan  Incorporate gamma distribution option
!   2018-10-06  R. Hogan  Merged from radiation_optical_depth_scaling.h and radiation_overlap.F90
module radiation_tripleclouds_regions_acc
  use parkind1, only : jprb
  implicit none
  private
  public :: calc_tripleclouds_cloud_flags_acc, calc_tripleclouds_regions_acc
contains
  ! Arrays are present; queue 1 owns the work. Cloud flags use zero,
  ! not the region-PDF threshold. Top/bottom are clear sentinels.
  subroutine calc_tripleclouds_cloud_flags_acc(nlev,first,last,fraction,clear,top)
    integer, intent(in) :: nlev,first,last
    real(jprb), intent(in) :: fraction(:,:)
    logical, intent(out) :: clear(0:nlev+1,first:last)
    integer, optional, intent(out) :: top(first:last)
    integer :: jcol,jlev,itop
    logical :: do_top
    do_top=present(top)
    !$acc parallel loop gang vector default(present) private(jlev,itop) async(1)
    do jcol=first,last
      clear(0,jcol)=.true.
      clear(nlev+1,jcol)=.true.
      itop=nlev+1
      !$acc loop seq
      do jlev=nlev,1,-1
        clear(jlev,jcol)=fraction(jcol,jlev) <= 0.0_jprb
        if (.not. clear(jlev,jcol)) itop=jlev
      end do
      if (do_top) top(jcol)=itop
    end do
    !$acc end parallel loop
  end subroutine calc_tripleclouds_cloud_flags_acc

  subroutine calc_tripleclouds_regions_acc(nlev,istartcol,iendcol,do_gamma, &
       & cloud_fraction,frac_std,reg_fracs,od_scaling,frac_threshold)
    integer, intent(in) :: nlev,istartcol,iendcol
    logical, intent(in) :: do_gamma
    real(jprb), intent(in) :: cloud_fraction(:,:),frac_std(:,:),frac_threshold
    real(jprb), intent(out) :: reg_fracs(3,nlev,istartcol:iendcol), od_scaling(2:3,nlev,istartcol:iendcol)
    real(jprb), parameter :: min_gamma_od=0.025_jprb, min_lower=0.5_jprb, max_lower=0.9_jprb
    real(jprb), parameter :: gradient=(max_lower-min_lower)/(3.725_jprb-1.5_jprb)
    real(jprb), parameter :: intercept=min_lower-1.5_jprb*gradient
    integer :: jcol,jlev
    !$acc parallel loop collapse(2) default(present) async(1)
    do jcol=istartcol,iendcol
      do jlev=1,nlev
        if (cloud_fraction(jcol,jlev) < frac_threshold) then
          reg_fracs(1,jlev,jcol)=1.0_jprb
          reg_fracs(2:3,jlev,jcol)=0.0_jprb
          od_scaling(2:3,jlev,jcol)=1.0_jprb
        else if (.not. do_gamma) then
          reg_fracs(1,jlev,jcol)=1.0_jprb-cloud_fraction(jcol,jlev)
          reg_fracs(2:3,jlev,jcol)=cloud_fraction(jcol,jlev)*0.5_jprb
          od_scaling(2,jlev,jcol)=exp(-sqrt(log(frac_std(jcol,jlev)**2+1))) &
               & / sqrt(frac_std(jcol,jlev)**2+1)
          od_scaling(3,jlev,jcol)=2.0_jprb-od_scaling(2,jlev,jcol)
        else
          reg_fracs(1,jlev,jcol)=1.0_jprb-cloud_fraction(jcol,jlev)
#ifdef OLD_GAMMA_REGION_BEHAVIOUR
          reg_fracs(2,jlev,jcol)=cloud_fraction(jcol,jlev)*0.5_jprb
          od_scaling(2,jlev,jcol)=exp(-frac_std(jcol,jlev)*(1.0_jprb+0.5_jprb*frac_std(jcol,jlev) &
               & *(1.0_jprb+0.5_jprb*frac_std(jcol,jlev))))
#else
          reg_fracs(2,jlev,jcol)=cloud_fraction(jcol,jlev) &
               & * max(min_lower,min(max_lower,intercept+frac_std(jcol,jlev)*gradient))
          od_scaling(2,jlev,jcol)=min_gamma_od+(1.0_jprb-min_gamma_od) &
               & * exp(-frac_std(jcol,jlev)*(1.0_jprb+0.5_jprb*frac_std(jcol,jlev) &
               & *(1.0_jprb+0.5_jprb*frac_std(jcol,jlev))))
#endif
          reg_fracs(3,jlev,jcol)=1.0_jprb-reg_fracs(1,jlev,jcol)-reg_fracs(2,jlev,jcol)
          od_scaling(3,jlev,jcol)=(cloud_fraction(jcol,jlev)-reg_fracs(2,jlev,jcol)*od_scaling(2,jlev,jcol)) &
               & / reg_fracs(3,jlev,jcol)
        end if
      end do
    end do
    !$acc end parallel loop
  end subroutine calc_tripleclouds_regions_acc
end module radiation_tripleclouds_regions_acc
