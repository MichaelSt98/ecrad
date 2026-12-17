# (C) Copyright 2026- ECMWF.
# Licensed under the Apache Licence Version 2.0.

# This directory can also be configured on its own to exercise the native
# no-FIAT sources without NetCDF, ecbuild, or a full radiation build.
if( CMAKE_SOURCE_DIR STREQUAL CMAKE_CURRENT_SOURCE_DIR )
    cmake_minimum_required( VERSION 3.20 )
    project( ecrad_abort_tests LANGUAGES Fortran )
    enable_testing()
    set( _abort_precisions dp sp )
    get_filename_component( _ecrad_source "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE )
    set( _abort_standalone ON )
else()
    set( _abort_precisions ${PREC} )
    set( _abort_standalone OFF )
endif()

foreach( _prec IN LISTS _abort_precisions )
    set( _target ecrad_${_prec}_abort_probe )
    if( _abort_standalone )
        add_executable( ${_target}
            "${_ecrad_source}/ifsaux/parkind1.F90"
            "${_ecrad_source}/ifsaux/yomlun_ecrad.F90"
            "${_ecrad_source}/drhook/yomhook_dummy.F90"
            "${_ecrad_source}/utilities/radiation_io.F90"
            "${_ecrad_source}/radiation/radiation_gas_constants.F90"
            "${_ecrad_source}/radiation/radiation_check.F90"
            "${_ecrad_source}/radiation/radiation_gas.F90"
            abort_probe.F90 )
        if( _prec STREQUAL sp )
            target_compile_definitions( ${_target} PRIVATE PARKIND1_SINGLE )
        endif()
    else()
        add_executable( ${_target} abort_probe.F90 )
        target_link_libraries( ${_target} PRIVATE ecrad.${_prec} ecrad_base.${_prec} )
        # ecbuild may default to install RPATHs; this executable runs in the
        # build tree and is not installed.
        set_target_properties( ${_target} PROPERTIES
            BUILD_WITH_INSTALL_RPATH FALSE
            BUILD_RPATH "$<TARGET_FILE_DIR:ecrad.${_prec}>" )
    endif()
    # NVHPC searches its module output directory before other include paths.
    set( _module_dir "${CMAKE_CURRENT_BINARY_DIR}/${_target}_modules" )
    file( MAKE_DIRECTORY "${_module_dir}" )
    set_target_properties( ${_target} PROPERTIES Fortran_MODULE_DIRECTORY "${_module_dir}" )

    foreach( _case IN ITEMS noarg message units_all units_single scale_all scale_single
                            status_units_all status_units_single status_scale_all status_scale_single
                            valid_all valid_single valid_nostatus_all valid_nostatus_single )
        add_test( NAME ecrad_${_prec}_abort_${_case}
            COMMAND ${CMAKE_COMMAND}
                "-DPROBE=$<TARGET_FILE:${_target}>" "-DCASE=${_case}"
                -P "${CMAKE_CURRENT_SOURCE_DIR}/check_abort.cmake" )
    endforeach()
endforeach()
