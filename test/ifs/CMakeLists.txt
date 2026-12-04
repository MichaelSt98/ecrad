# (C) Copyright 2014- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

set( TEST_IFS_INPUT "${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian.nc" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_minstd_integer
    SOURCES minstd_integer.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_minstd_integer PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/minstd-module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_mix_initialization
    SOURCES mix_initialization.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_mix_initialization PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/mix-module" )
set( TEST_IFS_CONFIG "${CMAKE_CURRENT_SOURCE_DIR}/configCY50R1.nam" )
set( TEST_ECCKD_CONFIG "${CMAKE_CURRENT_SOURCE_DIR}/configCY50R1_ecckd.nam" )

if( HAVE_GPU AND GPU_OFFLOAD STREQUAL "OMP" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_omp_ecckd_planck
        SOURCES omp_ecckd_planck.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_omp_ecckd_planck PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-ecckd-planck-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_omp_ecckd_absorption
        SOURCES omp_ecckd_absorption.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_omp_ecckd_absorption PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-ecckd-absorption-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_omp_tripleclouds_regions
        SOURCES omp_tripleclouds_regions.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_omp_tripleclouds_regions PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-tripleclouds-regions-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_omp_tripleclouds_lw
        SOURCES omp_tripleclouds_lw.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_omp_tripleclouds_lw PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-tripleclouds-lw-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_omp_tripleclouds_sw
        SOURCES omp_tripleclouds_sw.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_omp_tripleclouds_sw PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-tripleclouds-sw-module" )
    if( ECRAD_Fortran_FLAGS MATCHES "ECRAD_EXPERIMENTAL_OMP_TC_LW_BLOCK|ECRAD_OMPGPU_ECCKD_TC" )
        ecbuild_add_test(
            TARGET ecrad_${PREC}_omp_tripleclouds_lw_block
            SOURCES omp_tripleclouds_lw_block.F90
            LIBS ecrad.${PREC} ecrad_base.${PREC}
        )
        set_target_properties( ecrad_${PREC}_omp_tripleclouds_lw_block PROPERTIES
            Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-tripleclouds-lw-block-module" )
    endif()
    if( ECRAD_Fortran_FLAGS MATCHES "ECRAD_EXPERIMENTAL_OMP_TRIPLECLOUDS_SW|ECRAD_OMPGPU_ECCKD_TC" )
        ecbuild_add_test(
            TARGET ecrad_${PREC}_omp_tripleclouds_sw_block
            SOURCES omp_tripleclouds_sw_block_experimental.F90
            LIBS ecrad.${PREC} ecrad_base.${PREC}
        )
        set_target_properties( ecrad_${PREC}_omp_tripleclouds_sw_block PROPERTIES
            Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/omp-tripleclouds-sw-block-module" )
    endif()
endif()

# Positive device regression from PR #122 (4c120ce). The correction itself
# is already present through the original OMP-baseline commit 57a7d34.
if( HAVE_GPU AND HAVE_ACC )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_tripleclouds_block_sw
        SOURCES acc_tripleclouds_block_sw.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_tripleclouds_block_sw PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tripleclouds-block-sw-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_tripleclouds_clear_sw
        SOURCES acc_tripleclouds_clear_sw.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_tripleclouds_clear_sw PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tripleclouds-clear-sw-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_tripleclouds_adding_lw
        SOURCES acc_tripleclouds_adding_lw.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_tripleclouds_adding_lw PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tripleclouds-adding-lw-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_tripleclouds_clear_lw
        SOURCES acc_tripleclouds_clear_lw.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_tripleclouds_clear_lw PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tripleclouds-clear-lw-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_tripleclouds_overlap
        SOURCES acc_tripleclouds_overlap.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_tripleclouds_overlap PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tripleclouds-overlap-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_cloud_host_sync
        SOURCES acc_cloud_host_sync.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_cloud_host_sync PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cloud-host-sync-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_tripleclouds_regions
        SOURCES acc_tripleclouds_regions.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_tripleclouds_regions PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/tripleclouds-regions-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_general_cloud_optics
        SOURCES acc_general_cloud_optics.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_general_cloud_optics PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/general-cloud-optics-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_general_cloud_interface
        SOURCES acc_general_cloud_interface.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_general_cloud_interface PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/general-cloud-interface-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_general_cloud_tables
        SOURCES acc_general_cloud_tables.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_general_cloud_tables PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/general-cloud-tables-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_ecckd_real
        SOURCES acc_ecckd_real.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_ecckd_real PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/ecckd-real-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_ecckd_interface_planck
        SOURCES acc_ecckd_interface_planck.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_ecckd_interface_planck PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/ecckd-interface-planck-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_ecckd_absorption
        SOURCES acc_ecckd_absorption.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_ecckd_absorption PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/ecckd-absorption-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_ecckd_tables
        SOURCES acc_ecckd_tables.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_ecckd_tables PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/ecckd-tables-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_gas_metadata
        SOURCES acc_gas_metadata.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_gas_metadata PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/gas-metadata-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_acc_flux_ranges
        SOURCES acc_flux_ranges.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_acc_flux_ranges PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/flux-ranges-module" )
endif()

if( "${PREC}" STREQUAL "sp" )
    set( TEST_IFS_REFERENCE_LW_THRESHOLD 0.5 )
    set( TEST_IFS_REFERENCE_SW_THRESHOLD 0.5 )
else()
    set( TEST_IFS_REFERENCE_LW_THRESHOLD 0.001 )
    set( TEST_IFS_REFERENCE_SW_THRESHOLD 0.1 )
endif()

# Create symbolic link to test data
file( CREATE_LINK "${PROJECT_SOURCE_DIR}/data" "${CMAKE_CURRENT_BINARY_DIR}/data" SYMBOLIC )

function( add_ecrad_nccmp_test )
    # Utility function to validate output from a test against a reference file

    set( options ENABLED XFAIL_VALIDATION )
    set( oneValueArgs NAME REFERENCE_NAME REFERENCE_FILE TEST_NAME LW_THRESHOLD SW_THRESHOLD )
    set( multiValueArgs VALIDATION_DEPENDS )
    cmake_parse_arguments( _P "${options}" "${oneValueArgs}" "${multiValueArgs}" ${ARGN} )

    if( TARGET nccmp )

        if( _P_REFERENCE_FILE )
            if( _P_REFERENCE_NAME )
                ecbuild_error( "Options REFERENCE_NAME and REFERENCE_FILE are mutually exclusive" )
            endif()
        else()
            set( _P_REFERENCE_FILE output_${_P_REFERENCE_NAME}.nc )
        endif()

        set( DEPS ${_P_TEST_NAME} )
        if( _P_REFERENCE_NAME )
            list( APPEND DEPS ${_P_REFERENCE_NAME} )
        endif()
        if( _P_VALIDATION_DEPENDS )
            list( APPEND DEPS ${_P_VALIDATION_DEPENDS} )
        endif()

        ecbuild_add_test(
            TARGET nccmp_${_P_TEST_NAME}
            COMMAND nccmp
            ARGS
                --longwave-threshold=${_P_LW_THRESHOLD}
                --shortwave-threshold=${_P_SW_THRESHOLD}
                ${_P_REFERENCE_FILE}
                output_${_P_TEST_NAME}.nc
            TEST_DEPENDS ${DEPS}
        )

        if( ${_P_XFAIL_VALIDATION} )
            set_property( TEST nccmp_${_P_TEST_NAME} PROPERTY WILL_FAIL true )
        endif()

    endif()

endfunction( add_ecrad_nccmp_test )

function( add_ecrad_ifs_test )
    # Utility function to add tests for a specified configuration,
    # taking CONFIG_FILE as a template and modifying entries
    # using the provided NAMELIST_OPTIONS.
    #
    # If CONFIG FILE is not provided, it defaults to ${TEST_IFS_CONFIG}.
    #
    # This creates four tests for each configuration:
    #  1. Using ecrad.${PREC}
    #  2. Using ecrad.${PREC} with net flux outputs
    #  3. Using ecrad_ifs.${PREC} with net flux outputs
    #  4. Using ecrad_ifs_blocked.${PREC} with net flux outputs

    set( options ENABLED XFAIL_VALIDATION )
    set( oneValueArgs NAME CONFIG_FILE REFERENCE_FILE DP_LW_THRESHOLD DP_SW_THRESHOLD SP_LW_THRESHOLD SP_SW_THRESHOLD )
    set( multiValueArgs NAMELIST_OPTIONS )
    cmake_parse_arguments( _PAR "${options}" "${oneValueArgs}" "${multiValueArgs}" ${ARGN} )

    if( ${_PAR_ENABLED} )
        # Setup namelist file for the test, either by overwriting options
        # or by copying the original file
        if( NOT _PAR_CONFIG_FILE )
            set( _PAR_CONFIG_FILE ${TEST_IFS_CONFIG} )
        endif()
        set( CONFIG_NAM "${CMAKE_CURRENT_BINARY_DIR}/config_${_PAR_NAME}.nam" )
        list( APPEND _PAR_NAMELIST_OPTIONS "directory_name=\\\"data\\\"" )
        list( APPEND _PAR_NAMELIST_OPTIONS "nblocksize=15" )
        add_custom_command(
            OUTPUT ${CONFIG_NAM}
            COMMAND
                change_namelist.sh ${_PAR_CONFIG_FILE} ${CONFIG_NAM} ${_PAR_NAMELIST_OPTIONS}
            DEPENDS ${_PAR_CONFIG_FILE} ${PROJECT_SOURCE_DIR}/test/common/change_namelist.sh
        )
        add_custom_target( config_${_PAR_NAME}_${PREC} DEPENDS ${CONFIG_NAM} )

        # Create second namelist file with net fluxes enabled
        set( CONFIG_NET_NAM "${CMAKE_CURRENT_BINARY_DIR}/config_${_PAR_NAME}_net.nam" )
        add_custom_command(
            OUTPUT ${CONFIG_NET_NAM}
            COMMAND
                change_namelist.sh ${CONFIG_NAM} ${CONFIG_NET_NAM}
                    do_save_net_fluxes=true do_write_double_precision=true
            DEPENDS config_${_PAR_NAME}_${PREC} ${CONFIG_NAM} ${PROJECT_SOURCE_DIR}/test/common/change_namelist.sh
        )
        add_custom_target( config_${_PAR_NAME}_${PREC}_net DEPENDS ${CONFIG_NET_NAM} )

        # Run default driver test
        ecbuild_add_test(
            TARGET ecrad_${PREC}_${_PAR_NAME}
            COMMAND ecrad_${PREC}
            ARGS
                ${CONFIG_NAM}
                ${TEST_IFS_INPUT}
                output_ecrad_${PREC}_${_PAR_NAME}.nc
            DEPENDS config_${_PAR_NAME}_${PREC}
        )

        # Validate default driver output against reference file, if provided
        if( _PAR_REFERENCE_FILE )
            add_ecrad_nccmp_test(
                REFERENCE_FILE ${_PAR_REFERENCE_FILE}
                TEST_NAME ecrad_${PREC}_${_PAR_NAME}
                LW_THRESHOLD ${TEST_IFS_REFERENCE_LW_THRESHOLD}
                SW_THRESHOLD ${TEST_IFS_REFERENCE_SW_THRESHOLD}
            )
        endif()

        # Run all drivers with net flux outputs
        foreach( binary ecrad_${PREC} ecrad_ifs_${PREC} ecrad_ifs_blocked_${PREC} ecrad_ifs_field_api_${PREC} )

            if( TARGET ${binary} )
                ecbuild_add_test(
                    TARGET ${binary}_${_PAR_NAME}_net
                    COMMAND ${binary}
                    ARGS
                        ${CONFIG_NET_NAM}
                        ${TEST_IFS_INPUT}
                        output_${binary}_${_PAR_NAME}_net.nc
                    DEPENDS config_${_PAR_NAME}_${PREC}_net
                )
                endif()

        endforeach()

        # When bit-identity testing is enabled, we can check the output against the
        # net flux output from the default standalone driver
        if( HAVE_BITIDENTITY_TESTING )

            if( "${PREC}" STREQUAL "sp" )
                if( _PAR_SP_LW_THRESHOLD )
                    set( LW_THRESHOLD ${_PAR_SP_LW_THRESHOLD} )
                else()
                    set( LW_THRESHOLD 2e-4 )
                endif()
                if( _PAR_SP_SW_THRESHOLD )
                    set( SW_THRESHOLD ${_PAR_SP_SW_THRESHOLD} )
                else()
                    set( SW_THRESHOLD 1e-6 )
                endif()
            else()
                if( _PAR_DP_LW_THRESHOLD )
                    set( LW_THRESHOLD ${_PAR_DP_LW_THRESHOLD} )
                else()
                    set( LW_THRESHOLD 0.0 )
                endif()
                if( _PAR_DP_SW_THRESHOLD )
                    set( SW_THRESHOLD ${_PAR_DP_SW_THRESHOLD} )
                else()
                    set( SW_THRESHOLD 0.0 )
                endif()
            endif()

            set( NCCMP_OPTIONS )
            if( _PAR_XFAIL_VALIDATION )
                list( APPEND NCCMP_OPTIONS XFAIL_VALIDATION )
            endif()

            if( _PAR_REFERENCE_FILE )
                list( APPEND NCCMP_OPTIONS VALIDATION_DEPENDS ecrad_${PREC}_${_PAR_NAME} )
            endif()

            foreach( binary ecrad_ifs_${PREC} ecrad_ifs_blocked_${PREC} ecrad_ifs_field_api_${PREC} )

                if( TARGET ${binary} )
                    add_ecrad_nccmp_test(
                        REFERENCE_NAME ecrad_${PREC}_${_PAR_NAME}_net
                        TEST_NAME ${binary}_${_PAR_NAME}_net
                        LW_THRESHOLD ${LW_THRESHOLD}
                        SW_THRESHOLD ${SW_THRESHOLD}
                        ${NCCMP_OPTIONS}
                    )
                endif()

            endforeach()

        endif()

    endif()
endfunction( add_ecrad_ifs_test )

##############################################################################
# Tests of CY50R1 configuration with RRTMG gas optics model and
# various solvers, using ${TEST_IFS_CONFIG} config file

# IFS default: McICA solver with exponential-exponential overlap
add_ecrad_ifs_test(
    NAME default
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_default_out_REFERENCE.nc
)

if( NOT HAVE_GPU )
    # The accelerator sampler has its own per-g-point random streams. Its
    # CPU execution is the matched numerical reference for offload builds,
    # rather than native McICA's different Monte Carlo realization.
    add_ecrad_ifs_test(
        NAME mcica_acc
        NAMELIST_OPTIONS
            "sw_solver_name=\\\"McICA ACC\\\""
            "lw_solver_name=\\\"McICA ACC\\\""
        ENABLED ON
    )
endif()

# Turn off aerosols
add_ecrad_ifs_test(
    NAME noaer
    NAMELIST_OPTIONS "use_aerosols=false"
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_noaer_out_REFERENCE.nc
)

# FIXME: Single-precision noaer test shows large result deviations
if( "${PREC}" STREQUAL "sp" AND TEST nccmp_ecrad_sp_noaer )
    set_property( TEST nccmp_ecrad_sp_noaer PROPERTY WILL_FAIL true )
endif()

# Older exponential-exponential overlap
add_ecrad_ifs_test(
    NAME expexp
    NAMELIST_OPTIONS "overlap_scheme_name=\\\"Exp-Exp\\\""
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_expexp_out_REFERENCE.nc
)

# Tripleclouds solver with exponential-random overlap
add_ecrad_ifs_test(
    NAME tripleclouds
	NAMELIST_OPTIONS
        "sw_solver_name=\\\"Tripleclouds\\\""
        "lw_solver_name=\\\"Tripleclouds\\\""
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_tripleclouds_out_REFERENCE.nc
)

# Longwave scattering; since 46R1 this is the default
add_ecrad_ifs_test(
    NAME lwscat
    NAMELIST_OPTIONS "do_lw_cloud_scattering=true"
    ENABLED ON
)

# 3D radiative transfer
add_ecrad_ifs_test(
    NAME spartacus
    NAMELIST_OPTIONS
		"sw_solver_name=\\\"SPARTACUS\\\""
        "lw_solver_name=\\\"SPARTACUS\\\""
		"do_3d_effects=true"
		"do_sw_delta_scaling_with_gases=false"
    ENABLED ON
    XFAIL_VALIDATION
)

# 3D radiative transfer using the older "maximum entrapment"
add_ecrad_ifs_test(
    NAME spartacus_maxentr
    NAMELIST_OPTIONS
		"sw_solver_name=\\\"SPARTACUS\\\""
        "lw_solver_name=\\\"SPARTACUS\\\""
		"do_3d_effects=true"
		"sw_entrapment_name=\\\"Maximum\\\""
		"do_sw_delta_scaling_with_gases=false"
    ENABLED ON
    XFAIL_VALIDATION
)

# "Cloudless" solver
add_ecrad_ifs_test(
    NAME cloudless
    NAMELIST_OPTIONS
	    "use_aerosols=false"
		"sw_solver_name=\\\"Cloudless\\\""
        "lw_solver_name=\\\"Cloudless\\\""
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_cloudless_out_REFERENCE.nc
)

# Exponential-random overlap with "vectorizable" cloud generator
add_ecrad_ifs_test(
    NAME vec
    NAMELIST_OPTIONS "use_vectorizable_generator=true"
    ENABLED ON
)

##############################################################################
# The following targets use the ${TEST_ECCKD_CONFIG} configuration file

# ecCKD gas optics scheme (note that default solver is Tripleclouds)
add_ecrad_ifs_test(
    NAME ecckd_mcica
    CONFIG_FILE "${TEST_ECCKD_CONFIG}"
    NAMELIST_OPTIONS
        "sw_solver_name=\\\"McICA\\\""
        "lw_solver_name=\\\"McICA\\\""
    DP_SW_THRESHOLD 1e-10
    DP_LW_THRESHOLD 1e-10
    SP_SW_THRESHOLD 0.002
    SP_LW_THRESHOLD 2.5e-4
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_ecckd_mcica_out_REFERENCE.nc
)

# ecCKD with Tripleclouds solver (default)
add_ecrad_ifs_test(
    NAME ecckd_tc
    CONFIG_FILE "${TEST_ECCKD_CONFIG}"
    DP_SW_THRESHOLD 1e-10
    DP_LW_THRESHOLD 1e-10
    SP_SW_THRESHOLD 0.002
    SP_LW_THRESHOLD 2.5e-4
    ENABLED ON
    REFERENCE_FILE ${CMAKE_CURRENT_SOURCE_DIR}/ecrad_meridian_ecckd_tc_out_REFERENCE.nc
)

# Exercise the general cloud-optics absorption-only longwave path.
add_ecrad_ifs_test(
    NAME ecckd_tc_no_lw_scattering
    CONFIG_FILE "${TEST_ECCKD_CONFIG}"
    NAMELIST_OPTIONS "do_lw_cloud_scattering=false"
    DP_SW_THRESHOLD 1e-10
    DP_LW_THRESHOLD 1e-10
    SP_SW_THRESHOLD 0.002
    SP_LW_THRESHOLD 2.5e-4
    ENABLED ON
)

# Cloud and aerosol properties can also be provided per band rather than
# per g-point; exercise their spectral indexing with ecCKD and Tripleclouds.
add_ecrad_ifs_test(
    NAME ecckd_tc_bands
    CONFIG_FILE "${TEST_ECCKD_CONFIG}"
    NAMELIST_OPTIONS
        "do_cloud_aerosol_per_sw_g_point=false"
        "do_cloud_aerosol_per_lw_g_point=false"
    DP_SW_THRESHOLD 1e-10
    DP_LW_THRESHOLD 1e-10
    SP_SW_THRESHOLD 0.002
    SP_LW_THRESHOLD 2.5e-4
    ENABLED ON
)

# ecCKD with no aerosols
add_ecrad_ifs_test(
    NAME ecckd_noaer
    CONFIG_FILE "${TEST_ECCKD_CONFIG}"
    NAMELIST_OPTIONS "use_aerosols=false"
    DP_SW_THRESHOLD 1e-10
    DP_LW_THRESHOLD 1e-10
    SP_SW_THRESHOLD 0.002
    SP_LW_THRESHOLD 2.5e-4
    ENABLED ON
)

if( HAVE_GPU AND GPU_OFFLOAD STREQUAL "OMP" AND ECRAD_Fortran_FLAGS MATCHES "ECRAD_OMPGPU_ECCKD_TC" )
    set( tc_minimal_options "do_clear=false" "do_sw_direct=false"
         "do_save_spectral_flux=false" "do_lw_derivatives=false" )
    set( tc_mixed_sw_options "sw_gas_model_name=\\\"RRTMG-IFS\\\"" )
    set( tc_mixed_lw_options "lw_gas_model_name=\\\"RRTMG-IFS\\\"" )
    set( tc_lw_fallback_options "do_lw_aerosol_scattering=true" )
    foreach( mode IN ITEMS minimal mixed_sw mixed_lw lw_fallback )
        add_ecrad_ifs_test(
            NAME ecckd_tc_${mode}
            CONFIG_FILE "${TEST_ECCKD_CONFIG}"
            NAMELIST_OPTIONS ${tc_${mode}_options}
            DP_SW_THRESHOLD 1e-10
            DP_LW_THRESHOLD 1e-10
            SP_SW_THRESHOLD 0.002
            SP_LW_THRESHOLD 2.5e-4
            ENABLED ON
        )
    endforeach()
endif()

# ecCKD gas optics with SPARTACUS solver (not currently correct)
add_ecrad_ifs_test(
    NAME ecckd_spartacus
    CONFIG_FILE "${TEST_ECCKD_CONFIG}"
    NAMELIST_OPTIONS
        "sw_solver_name=\\\"SPARTACUS\\\""
        "lw_solver_name=\\\"SPARTACUS\\\""
        "do_3d_effects=true"
    ENABLED ON
    XFAIL_VALIDATION
)
