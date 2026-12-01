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

ecbuild_add_test(
    TARGET ecrad_${PREC}_seed_host
    SOURCES seed_host.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_seed_host PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/seed-host-module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_gas_allocate_host
    SOURCES gas_allocate_host.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_gas_allocate_host PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/gas-allocate-host-module" )

ecbuild_add_test(
    TARGET ecrad_${PREC}_cloud_helper_runtime
    SOURCES cloud_helper_runtime.F90
    LIBS ecrad.${PREC} ecrad_base.${PREC}
)
set_target_properties( ecrad_${PREC}_cloud_helper_runtime PROPERTIES
    Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cloud-helper-runtime-module" )

if( HAVE_CPU_RRTMG_COEXISTENCE AND CMAKE_Fortran_COMPILER_ID MATCHES "NVHPC|PGI" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_cloud_generator_host
        SOURCES cloud_generator_host.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cloud_generator_host PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cloud-generator-host-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_cloud_crop_host
        SOURCES cloud_crop_host.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cloud_crop_host PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cloud-crop-host-module" )
endif()

if( HAVE_CPU_RRTMG_COEXISTENCE )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_laytrop_host
        SOURCES laytrop_host.F90
        LIBS ifsrrtm.${PREC} ecrad_base.${PREC} ecrad_ifsaux.${PREC} ecrad_utilities.${PREC}
    )
    set_target_properties( ecrad_${PREC}_laytrop_host PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/laytrop-host-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_gpu_host_gas_optics
        SOURCES gpu_host_gas_optics.F90
        ARGS "${PROJECT_SOURCE_DIR}/data"
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_gpu_host_gas_optics PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/gpu-host-gas-optics-module" )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_rrtmg_coexistence
        SOURCES rrtmg_coexistence.F90
        LIBS ifsrrtm_cpu.${PREC} ifsrrtm.${PREC} ecrad_base.${PREC}
             ecrad_ifsaux.${PREC} ecrad_utilities.${PREC}
    )
    set_target_properties( ecrad_${PREC}_rrtmg_coexistence PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/rrtmg-coexistence-module" )
endif()

if( NOT HAVE_GPU OR HAVE_CPU_RRTMG_COEXISTENCE )
    ecbuild_add_test(
        TARGET ecrad_${PREC}_cpu_gas_optics
        SOURCES cpu_gas_optics.F90
        ARGS "${PROJECT_SOURCE_DIR}/data"
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cpu_gas_optics PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cpu-gas-optics-module" )

    ecbuild_add_test(
        TARGET ecrad_${PREC}_cpu_ifs_setup
        SOURCES cpu_ifs_setup.F90
        ARGS "${PROJECT_SOURCE_DIR}/test/ifs/configCY50R1.nam"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}/test/ifs"
        LIBS ifs.${PREC} ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cpu_ifs_setup PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cpu-ifs-setup-module" )

    ecbuild_add_test(
        TARGET ecrad_${PREC}_cpu_overlap
        SOURCES cpu_overlap.F90
        LIBS ifs.${PREC} ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cpu_overlap PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cpu-overlap-module" )

    ecbuild_add_test(
        TARGET ecrad_${PREC}_cpu_surface_mapping
        SOURCES cpu_surface_mapping.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cpu_surface_mapping PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cpu-surface-mapping-module" )

    ecbuild_add_test(
        TARGET ecrad_${PREC}_cpu_flux_mapping
        SOURCES cpu_flux_mapping.F90
        LIBS ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cpu_flux_mapping PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cpu-flux-mapping-module" )

    ecbuild_add_test(
        TARGET ecrad_${PREC}_cpu_radiation_flow
        SOURCES cpu_radiation_flow.F90
        ARGS "${PROJECT_SOURCE_DIR}/test/ifs/configCY50R1.nam" "${TEST_IFS_INPUT}"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}/test/ifs"
        LIBS driver_lib.${PREC} ecrad.${PREC} ecrad_base.${PREC}
    )
    set_target_properties( ecrad_${PREC}_cpu_radiation_flow PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/cpu-radiation-flow-module" )
endif()

set( TEST_IFS_CONFIG "${CMAKE_CURRENT_SOURCE_DIR}/configCY50R1.nam" )
set( TEST_ECCKD_CONFIG "${CMAKE_CURRENT_SOURCE_DIR}/configCY50R1_ecckd.nam" )

# Positive device regression from PR #122 (4c120ce). The correction itself
# is already present through the original OMP-baseline commit 57a7d34.
if( HAVE_GPU AND HAVE_ACC )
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
            DEPENDS config_${_PAR_NAME}_${PREC} ${PROJECT_SOURCE_DIR}/test/common/change_namelist.sh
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

if( HAVE_CPU_RRTMG_COEXISTENCE )
    add_dependencies( ecrad_ifs_cpu_${PREC} config_default_${PREC}_net )
    ecbuild_add_test(
        TARGET ecrad_ifs_cpu_${PREC}_default_net
        COMMAND ecrad_ifs_cpu_${PREC}
        ARGS "${CMAKE_CURRENT_BINARY_DIR}/config_default_net.nam" "${TEST_IFS_INPUT}"
             "output_ecrad_ifs_cpu_${PREC}_default_net.nc"
    )
    if( HAVE_BITIDENTITY_TESTING )
        set( switch_config "${CMAKE_CURRENT_BINARY_DIR}/config_switch_gpu.nam" )
        set( switch_cpu_config "${CMAKE_CURRENT_BINARY_DIR}/config_switch_cpu.nam" )
        add_custom_command(
            OUTPUT "${switch_config}"
            COMMAND change_namelist.sh "${CMAKE_CURRENT_BINARY_DIR}/config_default_net.nam" "${switch_config}"
                    "sw_solver_name=\"McICA ACC\"" "lw_solver_name=\"McICA ACC\""
                    "istartcol=5" "iendcol=29" "nblocksize=7"
            DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/config_default_net.nam"
                    "${PROJECT_SOURCE_DIR}/test/common/change_namelist.sh"
            VERBATIM
        )
        add_custom_command(
            OUTPUT "${switch_cpu_config}"
            COMMAND change_namelist.sh "${CMAKE_CURRENT_BINARY_DIR}/config_default_net.nam" "${switch_cpu_config}"
                    "istartcol=5" "iendcol=29" "nblocksize=7"
            DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/config_default_net.nam"
                    "${PROJECT_SOURCE_DIR}/test/common/change_namelist.sh"
            VERBATIM
        )
        add_custom_target( config_switch_${PREC} DEPENDS "${switch_config}" "${switch_cpu_config}" )
        ecbuild_add_test(
            TARGET ecrad_ifs_${PREC}_backend_switch
            SOURCES "${PROJECT_SOURCE_DIR}/driver/ecrad_ifs_driver_gpu.F90"
            ARGS "${switch_config}" "${TEST_IFS_INPUT}" "output_switch_${PREC}.nc"
                 "${switch_cpu_config}"
            LIBS ifs.${PREC} driver_lib.${PREC}
        )
        target_compile_definitions( ecrad_ifs_${PREC}_backend_switch PRIVATE ECRAD_SWITCH_TEST )
        set_target_properties( ecrad_ifs_${PREC}_backend_switch PROPERTIES
            Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/backend-switch-module" )
        add_dependencies( ecrad_ifs_${PREC}_backend_switch config_switch_${PREC} )
        set_tests_properties( ecrad_ifs_${PREC}_backend_switch PROPERTIES
            ENVIRONMENT "OMP_NUM_THREADS=1;ECRAD_FULL_BATCH_SIZE=0" )
        set( gpu_host_test_dir "${CMAKE_CURRENT_BINARY_DIR}/gpu-host-test" )
        file( MAKE_DIRECTORY "${gpu_host_test_dir}" )
        file( CREATE_LINK "${PROJECT_SOURCE_DIR}/data" "${gpu_host_test_dir}/data" SYMBOLIC )
        ecbuild_add_test(
            TARGET ecrad_ifs_${PREC}_gpu_host_switch
            SOURCES "${PROJECT_SOURCE_DIR}/driver/ecrad_ifs_driver_gpu.F90"
            ARGS "${switch_config}" "${TEST_IFS_INPUT}" "output_gpu_host_${PREC}.nc"
            WORKING_DIRECTORY "${gpu_host_test_dir}"
            LIBS ifs.${PREC} driver_lib.${PREC}
        )
        target_compile_definitions( ecrad_ifs_${PREC}_gpu_host_switch PRIVATE ECRAD_SWITCH_TEST ECRAD_GPU_HOST_TEST )
        set_target_properties( ecrad_ifs_${PREC}_gpu_host_switch PROPERTIES
            Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/gpu-host-switch-module" )
        add_dependencies( ecrad_ifs_${PREC}_gpu_host_switch config_switch_${PREC} )
        set_tests_properties( ecrad_ifs_${PREC}_gpu_host_switch PROPERTIES
            ENVIRONMENT "OMP_NUM_THREADS=1;ECRAD_FULL_BATCH_SIZE=0" )

        # A separate host-only process verifies both setup and the complete
        # GPU algorithm without a usable accelerator or device mappings.
        set( host_driver_source "${PROJECT_SOURCE_DIR}/driver/ecrad_ifs_driver.F90" )
        set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${host_driver_source}" )
        file( READ "${host_driver_source}" host_driver_text )
        set( host_input_end "       &          gas, cloud, aerosol)" )
        string( FIND "${host_driver_text}" "${host_input_end}" host_input_end_pos )
        if( host_input_end_pos LESS 0 )
            message( FATAL_ERROR "Unable to initialise absent gases in GPU host-only driver" )
        endif()
        string( REPLACE "${host_input_end}" "${host_input_end}\n  do gpu_host_jgas=1,size(gas%is_present)\n    if (.not. gas%is_present(gpu_host_jgas)) gas%mixing_ratio(:,:,gpu_host_jgas)=0.0_jprb\n  end do"
                        host_driver_text "${host_driver_text}" )
        string( REPLACE "  integer :: jrepeat" "  integer :: gpu_host_jgas\n  integer :: jrepeat"
                        host_driver_text "${host_driver_text}" )
        string( REPLACE "call setup_radiation_scheme(yradiation, .true., file_name=file_name)"
                        "call setup_radiation_scheme(yradiation, .true., file_name=file_name, lacc=.false.)"
                        host_driver_text "${host_driver_text}" )
        string( REPLACE "  use radiation_constants,"
                        "  use radiation_scheme_dispatch_mod, only : radiation_scheme_gpu_lacc\n  use radiation_constants,"
                        host_driver_text "${host_driver_text}" )
        string( REPLACE "#include \"radiation_scheme.intfb.h\"" ""
                        host_driver_text "${host_driver_text}" )
        string( REPLACE "call radiation_scheme(yradiation,"
                        "call radiation_scheme_gpu_lacc(.false., yradiation,"
                        host_driver_text "${host_driver_text}" )
        set( host_driver "${CMAKE_CURRENT_BINARY_DIR}/gpu_host_only_driver.F90" )
        file( GENERATE OUTPUT "${host_driver}" CONTENT
              "${host_driver_text}" )
        set( host_only_test_dir "${CMAKE_CURRENT_BINARY_DIR}/gpu-host-only-test" )
        file( MAKE_DIRECTORY "${host_only_test_dir}" )
        file( CREATE_LINK "${PROJECT_SOURCE_DIR}/data" "${host_only_test_dir}/data" SYMBOLIC )
        ecbuild_add_test(
            TARGET ecrad_ifs_${PREC}_gpu_host_only
            SOURCES "${host_driver}"
            ARGS "${switch_config}" "${TEST_IFS_INPUT}" "output_gpu_host_only_${PREC}.nc"
            WORKING_DIRECTORY "${host_only_test_dir}"
            LIBS ifs.${PREC} driver_lib.${PREC}
        )
        set_target_properties( ecrad_ifs_${PREC}_gpu_host_only PROPERTIES
            Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/gpu-host-only-module" )
        add_dependencies( ecrad_ifs_${PREC}_gpu_host_only config_switch_${PREC} )
        set_tests_properties( ecrad_ifs_${PREC}_gpu_host_only PROPERTIES
            ENVIRONMENT "OMP_NUM_THREADS=1;CUDA_VISIBLE_DEVICES=-1;ACC_DEVICE_TYPE=nvidia;OMP_TARGET_OFFLOAD=MANDATORY" )
        if( TARGET nccmp )
            ecbuild_add_test(
                TARGET ecrad_ifs_${PREC}_gpu_host_flux_comparison
                COMMAND "${PROJECT_BINARY_DIR}/test/common/nccmp_venv/bin/python"
                ARGS "${PROJECT_SOURCE_DIR}/test/ifs/check_gpu_host_flux.py"
                     "${host_only_test_dir}/output_gpu_host_only_${PREC}.nc"
                     "${gpu_host_test_dir}/output_gpu_host_${PREC}.nc" "${PREC}"
            )
            set_tests_properties( ecrad_ifs_${PREC}_gpu_host_flux_comparison PROPERTIES
                DEPENDS "ecrad_ifs_${PREC}_gpu_host_only;ecrad_ifs_${PREC}_gpu_host_switch" )
        endif()
    endif()
endif()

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
