# (C) Copyright 2014- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

include( ecrad_source_file_compile_flags )

ecbuild_add_library(
    TARGET driver_lib.${PREC}
    TYPE OBJECT
    SOURCES
        ecrad_driver_read_input.F90
        ecrad_driver_config.F90
        print_matrix_mod.F90
    PUBLIC_INCLUDES
        "$<BUILD_INTERFACE:${CMAKE_CURRENT_BINARY_DIR}/module_driver_lib>"
    PUBLIC_DEFINITIONS
        $<$<NOT:${HAVE_OMP}>:NO_OPENMP>
    PUBLIC_LIBS
        ecrad.${PREC}
        ecrad_base.${PREC}
        $<${HAVE_OMP}:OpenMP::OpenMP_Fortran>
)
set_target_properties( driver_lib.${PREC}
    PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module_driver_lib"
)

ecbuild_add_executable(
    TARGET ecrad_${PREC}
    SOURCES
        ecrad_driver.F90
    LIBS
        driver_lib.${PREC}
    LINKER_LANGUAGE Fortran
)

ecbuild_add_executable(
    TARGET ecrad_ifs_${PREC}
    SOURCES
        ecrad_ifs_driver.F90
    LIBS
        ifs.${PREC}
        driver_lib.${PREC}
    LINKER_LANGUAGE Fortran
)

# Experimental flat IFS coexistence only. The optional accelerator library
# must hide every symbol except the private C entry. No native sources or
# flags change in either the standard build or this driver's native path.
set( ECRAD_PRIVATE_ACC_LIBRARY_DIR "" CACHE PATH "Directory of experimental private IFS OpenACC libraries" )
if( TARGET ecrad_private_acc.${PREC} AND ECRAD_PRIVATE_ACC_LIBRARY_DIR )
    message( FATAL_ERROR "Select either the in-tree or an external private IFS OpenACC library, not both" )
endif()
if( TARGET ecrad_private_acc.${PREC} OR ECRAD_PRIVATE_ACC_LIBRARY_DIR )
    if( NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" )
        message( FATAL_ERROR "The private IFS OpenACC driver currently requires Linux" )
    endif()
    if( NOT CMAKE_Fortran_COMPILER_ID STREQUAL "NVHPC" )
        message( FATAL_ERROR "The private IFS OpenACC driver currently requires NVHPC" )
    endif()
    if( TARGET ecrad_private_acc.${PREC} )
        set( private_acc_library ecrad_private_acc.${PREC} )
    else()
        set( private_acc_library "${ECRAD_PRIVATE_ACC_LIBRARY_DIR}/libecrad_private_acc.${PREC}.so" )
        if( NOT EXISTS "${private_acc_library}" )
            message( FATAL_ERROR "Missing private IFS OpenACC library: ${private_acc_library}" )
        endif()
    endif()
    set( native_driver "${CMAKE_CURRENT_SOURCE_DIR}/ecrad_ifs_driver.F90" )
    set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${native_driver}" )
    file( READ "${native_driver}" native_driver_text )
    if( NOT native_driver_text MATCHES "\nprogram ecrad_ifs_driver\n"
        OR NOT native_driver_text MATCHES "\nend program ecrad_ifs_driver" )
        message( FATAL_ERROR "Cannot find native IFS driver entry to wrap" )
    endif()
    string( REPLACE "\nprogram ecrad_ifs_driver\n" "\nsubroutine ecrad_native_ifs_run()\n"
            native_driver_text "${native_driver_text}" )
    string( REPLACE "\nend program ecrad_ifs_driver" "\nend subroutine ecrad_native_ifs_run"
            native_driver_text "${native_driver_text}" )
    set( native_driver_wrapper "${CMAKE_CURRENT_BINARY_DIR}/ecrad_native_ifs_run.F90" )
    file( GENERATE OUTPUT "${native_driver_wrapper}" CONTENT "${native_driver_text}" )
    # Scan and compile the wrapper against native modules before linking
    # the private image. Both images contain identically named modules.
    ecbuild_add_library(
        TARGET ecrad_native_ifs.${PREC}
        TYPE OBJECT
        SOURCES "${native_driver_wrapper}"
        PRIVATE_LIBS ifs.${PREC} driver_lib.${PREC}
        NOINSTALL
    )
    ecbuild_add_executable(
        TARGET ecrad_ifs_select_${PREC}
        SOURCES ecrad_ifs_select_execution.F90 "$<TARGET_OBJECTS:ecrad_native_ifs.${PREC}>"
        LIBS ifs.${PREC} driver_lib.${PREC} "${private_acc_library}"
        LINKER_LANGUAGE Fortran
        NOINSTALL
    )
    # ecbuild sets bin/ only for installed targets by default.
    set_target_properties( ecrad_ifs_select_${PREC} PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin" )
    # NVHPC's executable-side OpenACC startup is required even when all
    # device code lives in the shared library. This is a link option only.
    target_link_options( ecrad_ifs_select_${PREC} PRIVATE -acc )
endif()

ecbuild_add_executable(
    TARGET ecrad_ifs_blocked_${PREC}
    SOURCES
        ecrad_ifs_driver_blocked.F90
    LIBS
        ifs.${PREC}
        driver_lib.${PREC}
    LINKER_LANGUAGE Fortran
)


if( HAVE_FIELD_API )
    ecbuild_add_executable(
        TARGET ecrad_ifs_field_api_${PREC}
        SOURCES
            ecrad_ifs_driver_field_api.F90
        LIBS
            ifs_field_api.${PREC}
            driver_lib.${PREC}
        LINKER_LANGUAGE Fortran
    )
endif()

# Create a symlink for each driver without the precision suffix.
# The default is to link to the double precision version if it is built,
# and single precision otherwise.
if ( "${PREC}" STREQUAL "dp" OR NOT HAVE_DOUBLE_PRECISION )
    foreach( tgt ecrad ecrad_ifs ecrad_ifs_blocked ecrad_ifs_field_api )
        if( TARGET ${tgt}_${PREC} )
            add_custom_command(
                TARGET ${tgt}_${PREC}
                POST_BUILD
                COMMAND
                    "${CMAKE_COMMAND}" -E create_symlink ${tgt}_${PREC} ${tgt}
                BYPRODUCTS "${CMAKE_BINARY_DIR}/bin/${tgt}"
                WORKING_DIRECTORY
                    "${CMAKE_BINARY_DIR}/bin"
                COMMENT "Creating symbolic link from ${tgt} to ${tgt}_${PREC}"
            )
            install(
                FILES ${CMAKE_BINARY_DIR}/bin/${tgt}
                DESTINATION bin
            )
        endif()
    endforeach()
endif()
