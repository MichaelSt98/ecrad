SUBROUTINE COMPUTE_LAYTROP_MIN_MAX(KIDIA,KFDIA,LAYTROP,laytrop_min,laytrop_max,lacc)
  USE PARKIND1  ,ONLY : JPIM
  IMPLICIT NONE
  INTEGER(KIND=JPIM),INTENT(IN)    :: KIDIA
  INTEGER(KIND=JPIM),INTENT(IN)    :: KFDIA
  INTEGER(KIND=JPIM),INTENT(IN)    :: LAYTROP(KIDIA:KFDIA)
  INTEGER(KIND=JPIM),INTENT(INOUT) :: laytrop_min, laytrop_max
  LOGICAL, OPTIONAL, INTENT(IN) :: lacc
  INTEGER(KIND=JPIM) :: iplon
  LOGICAL :: llacc

  llacc = .true.
  if (present(lacc)) llacc = lacc
  
#if defined(_OPENACC) || defined(OMPGPU)
  laytrop_min = HUGE(laytrop_min)
  laytrop_max = -HUGE(laytrop_max)
  !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO REDUCTION(min:laytrop_min) REDUCTION(max:laytrop_max) &
  !$OMP& MAP(TOFROM: laytrop_min, laytrop_max) IF(llacc)
  !$ACC PARALLEL DEFAULT(PRESENT) ASYNC(1) IF(llacc)
  !$ACC LOOP GANG VECTOR REDUCTION(min:laytrop_min) REDUCTION(max:laytrop_max)
  do iplon = KIDIA,KFDIA
     laytrop_min = MIN(laytrop_min, laytrop(iplon))
     laytrop_max = MAX(laytrop_max, laytrop(iplon))
  end do
  !$ACC END PARALLEL
  !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO
  if (llacc) then
    !$ACC WAIT
  end if
#else
  laytrop_min = MINVAL(laytrop(KIDIA:KFDIA))
  laytrop_max = MAXVAL(laytrop(KIDIA:KFDIA))
#endif

END SUBROUTINE COMPUTE_LAYTROP_MIN_MAX
  
