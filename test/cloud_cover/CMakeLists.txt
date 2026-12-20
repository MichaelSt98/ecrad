# (C) Copyright 2026- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

ecbuild_add_test(
    TARGET ecrad_${PREC}_cloud_cover_ranges
    SOURCES cloud_cover_ranges.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)

# Keep the last precision from the top-level build loop out of NVHPC's
# module search path: its module output directory takes precedence over -I.
set_target_properties( ecrad_${PREC}_cloud_cover_ranges PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )
file( MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_tripleclouds_sw_night_toa
    SOURCES tripleclouds_sw_night_toa.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_tripleclouds_sw_night_toa PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_overlap_cover_blocks
    SOURCES overlap_cover_blocks.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_overlap_cover_blocks PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_reverse_cloud_cover
    SOURCES reverse_cloud_cover.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
    WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
)
set_target_properties( ecrad_${PREC}_reverse_cloud_cover PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_lw_derivative_helpers
    SOURCES lw_derivative_helpers.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_lw_derivative_helpers PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_lw_derivative_blocks
    SOURCES lw_derivative_blocks.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
    WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
)
set_target_properties( ecrad_${PREC}_lw_derivative_blocks PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_native_cover_solver_blocks
    SOURCES native_cover_solver_blocks.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
    WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
)
set_target_properties( ecrad_${PREC}_native_cover_solver_blocks PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_reverse_gas
    SOURCES reverse_gas.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_reverse_gas PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_reverse_ecckd
    SOURCES reverse_ecckd.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
    WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
)
set_target_properties( ecrad_${PREC}_reverse_ecckd PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module" )

# Ordinary unwaived regression for the surface g-point copy-back.
add_test( NAME ecrad_${PREC}_reverse_ecckd_spectral_output
    COMMAND $<TARGET_FILE:ecrad_${PREC}_reverse_ecckd> spectral )
set_tests_properties( ecrad_${PREC}_reverse_ecckd_spectral_output PROPERTIES
    WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
    ENVIRONMENT "OMP_NUM_THREADS=1"
    LABELS "ecrad;executable" )
