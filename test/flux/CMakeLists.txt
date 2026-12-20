# (C) Copyright 2026- ECMWF.
# Licensed under the Apache Licence Version 2.0.

ecbuild_add_test(
    TARGET ecrad_${PREC}_flux_lifecycle
    SOURCES flux_lifecycle.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_flux_lifecycle PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )
file( MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )
