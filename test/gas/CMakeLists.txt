# (C) Copyright 2026- ECMWF.
# Licensed under the Apache Licence Version 2.0.

ecbuild_add_test(
    TARGET ecrad_${PREC}_gas_assert_units
    SOURCES gas_assert_units.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)

set_target_properties( ecrad_${PREC}_gas_assert_units PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )
file( MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_ecckd_planck
    SOURCES ecckd_planck.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_ecckd_planck PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

foreach( mode all_units all_scale single_units single_scale )
    add_test( NAME ecrad_${PREC}_gas_abort_${mode}
        COMMAND ${CMAKE_COMMAND}
            -DPROGRAM=$<TARGET_FILE:ecrad_${PREC}_gas_assert_units>
            -DMODE=${mode}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/check_abort.cmake )
endforeach()
