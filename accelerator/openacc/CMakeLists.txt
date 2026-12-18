# (C) Copyright 2026- ECMWF. Licensed under Apache-2.0; see COPYING.

# This image intentionally has its own Fortran objects and modules. Keep
# the native targets out of both its link graph and its module search path.
include( sources.cmake )
set( ECRAD_PRIVATE_OPENACC_ARCH "" CACHE STRING "NVHPC architecture for the private OpenACC image (e.g. cc80)" )
option( ECRAD_PRIVATE_OPENACC_REENTRY_TEST "Enable the private same-context device reentry probe" OFF )
option( ECRAD_PRIVATE_OPENACC_TILE_TEST "Build the experimental resident blocked-tile device test" OFF )
option( ECRAD_PRIVATE_OPENACC_BLOCKED_TEST "Enable the private blocked staging driver experiment" OFF )
option( ECRAD_PRIVATE_OPENACC_REGIONS_TEST "Build the private Tripleclouds region device test" OFF )
option( ECRAD_PRIVATE_OPENACC_TABLES_TEST "Build the private ecCKD tables device test" OFF )
option( ECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST "Build private ecCKD optical-depth and SW component tests" OFF )
option( ECRAD_PRIVATE_OPENACC_TC_LW_TEST "Build private Tripleclouds LW recurrence tests" OFF )
if( ECRAD_PRIVATE_OPENACC_TC_LW_TEST )
    list( APPEND acc_radiation_sources "radiation/radiation_tripleclouds_lw_acc.F90" )
endif()
if( ECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST )
    # Keep these experimental modules out of the default private image too.
    list( APPEND acc_radiation_sources
        "radiation/radiation_ecckd_mapping_acc.F90"
        "radiation/radiation_ecckd_optics_acc.F90"
        "radiation/radiation_ecckd_sw_acc.F90"
        "radiation/radiation_ecckd_sw_host_acc.F90" )
endif()
if( ECRAD_PRIVATE_OPENACC_BLOCKED_TEST )
    if( NOT HAVE_BITIDENTITY_TESTING )
        message( FATAL_ERROR "The private blocked driver experiment requires controlled BITIDENTITY_TESTING inputs" )
    endif()
    list( APPEND acc_ifs_sources "${PROJECT_SOURCE_DIR}/ifs/ifs_blocking.F90" )
endif()
set( acc_module "${CMAKE_CURRENT_BINARY_DIR}/module" )
set( ifs_module "${CMAKE_CURRENT_BINARY_DIR}/module_ifs" )
set( driver_module "${CMAKE_CURRENT_BINARY_DIR}/module_driver" )
file( MAKE_DIRECTORY "${acc_module}" "${ifs_module}" "${driver_module}" )

add_library( ecrad_acc_settings.${PREC} INTERFACE )
target_compile_definitions( ecrad_acc_settings.${PREC} INTERFACE ACCGPU NC_NETCDF4
    $<$<BOOL:${HAVE_BITIDENTITY_TESTING}>:BITIDENTITY_TESTING>
    $<$<STREQUAL:${PREC},sp>:PARKIND1_SINGLE> )
target_compile_options( ecrad_acc_settings.${PREC} INTERFACE -Mrecursive "$<$<CONFIG:Release>:-O3>" )
target_include_directories( ecrad_acc_settings.${PREC} INTERFACE
    "${CMAKE_CURRENT_SOURCE_DIR}/include" "${PROJECT_SOURCE_DIR}/include"
    "${PROJECT_SOURCE_DIR}/radiation" "${acc_module}" )
if( ECRAD_PRIVATE_OPENACC_ARCH )
    target_compile_options( ecrad_acc_settings.${PREC} INTERFACE "-gpu=${ECRAD_PRIVATE_OPENACC_ARCH}" )
    target_link_options( ecrad_acc_settings.${PREC} INTERFACE "-gpu=${ECRAD_PRIVATE_OPENACC_ARCH}" )
endif()

# The host-only guard uses Ninja graph queries and Python's standard library
# to verify target identity and Linux device/inode path identity. It does not
# add a Python or Ninja dependency to the installed private image.
if( HAVE_TESTS )
    if( NOT CMAKE_GENERATOR STREQUAL "Ninja" )
        message( FATAL_ERROR "Private test module guards require the single-config Ninja generator" )
    endif()
    find_package( Python3 3.6 REQUIRED COMPONENTS Interpreter )
endif()

# NVHPC searches -module before -I. Never let a private test inherit the
# native radiation.<precision>/module output directory, even when both images
# are built together. Each test has its own output directory and checks its
# generated compiler command as well as the absence of stale image modules.
function( ecrad_acc_test_module_guard target module_dir first_include allow_local_modules )
    get_property( used GLOBAL PROPERTY ECRAD_ACC_TEST_MODULE_DIRS )
    if( "${module_dir}" IN_LIST used )
        message( FATAL_ERROR "Private test module output reused: ${module_dir}" )
    endif()
    set_property( GLOBAL APPEND PROPERTY ECRAD_ACC_TEST_MODULE_DIRS "${module_dir}" )
    set( module_guard_args
        "-DCOMPILE_DB=${CMAKE_BINARY_DIR}/compile_commands.json"
        "-DTARGET_NAME=${target}" "-DOUTPUT_DIR=${module_dir}"
        "-DFIRST_INCLUDE=${first_include}" "-DPRIVATE_MODULE=${acc_module}"
        "-DNATIVE_DP=${PROJECT_BINARY_DIR}/radiation.dp/module"
        "-DNATIVE_SP=${PROJECT_BINARY_DIR}/radiation.sp/module"
        "-DBUILD_DIR=${CMAKE_BINARY_DIR}" "-DPROGRAM=$<TARGET_FILE:${target}>"
        "-DNINJA=${CMAKE_MAKE_PROGRAM}" "-DCOMPILER=${CMAKE_Fortran_COMPILER}"
        "-DPYTHON=${Python3_EXECUTABLE}"
        "-DGRAPH_CHECK=${PROJECT_SOURCE_DIR}/test/ifs/private_module_graph_check.py"
        "-DALLOW_LOCAL_MODULES=${allow_local_modules}"
        "-DLOCAL_MANIFEST=${CMAKE_CURRENT_BINARY_DIR}/${target}_local_modules.sha256" )
    if( allow_local_modules )
        # Record bytes after the local providers have compiled. On a later
        # incremental run the guard can detect replacement at the same path.
        add_custom_command( TARGET ${target} POST_BUILD
            COMMAND "${CMAKE_COMMAND}" ${module_guard_args} -DCAPTURE_LOCAL_MANIFEST=ON
                -P "${PROJECT_SOURCE_DIR}/test/ifs/private_module_search_check.cmake"
            BYPRODUCTS "${CMAKE_CURRENT_BINARY_DIR}/${target}_local_modules.sha256"
            VERBATIM )
    endif()
    add_test( NAME ${target}_module_search_guard
        COMMAND "${CMAKE_COMMAND}" ${module_guard_args}
            -P "${PROJECT_SOURCE_DIR}/test/ifs/private_module_search_check.cmake" )
    set_tests_properties( ${target}_module_search_guard PROPERTIES LABELS "accelerator;experimental;host-only" )
endfunction()

function( ecrad_acc_image_test target )
    set( module_dir "${CMAKE_CURRENT_BINARY_DIR}/${target}_modules" )
    file( MAKE_DIRECTORY "${module_dir}" )
    set_target_properties( ${target} PROPERTIES Fortran_MODULE_DIRECTORY "${module_dir}" )
    target_include_directories( ${target} BEFORE PRIVATE "${acc_module}" )
    target_link_libraries( ${target} PRIVATE ecrad_acc_settings.${PREC}
        ecrad_acc_radiation.${PREC} OpenACC::OpenACC_Fortran )
    add_dependencies( ${target} ecrad_acc_radiation.${PREC} )
    ecrad_acc_test_module_guard( ${target} "${module_dir}" "${acc_module}" OFF )
endfunction()

if( ECRAD_PRIVATE_OPENACC_TILE_TEST )
    if( NOT HAVE_TESTS )
        message( FATAL_ERROR "The private OpenACC tile test requires ENABLE_TESTS" )
    endif()
    # Compile a separate PARKIND1 and helper copy in a dedicated module
    # directory; neither native nor private-image modules may be mixed.
    set( tile_test_module "${CMAKE_CURRENT_BINARY_DIR}/module_tile_test" )
    file( MAKE_DIRECTORY "${tile_test_module}" )
    add_executable( ecrad_acc_blocked_tiles_${PREC}
        "${PROJECT_SOURCE_DIR}/ifsaux/parkind1.F90"
        "${PROJECT_SOURCE_DIR}/ifs/ifs_blocked_tiles.F90"
        "ifs/ifs_blocked_tiles_acc.F90"
        "${PROJECT_SOURCE_DIR}/test/ifs/blocked_tiles_acc.F90" )
    set_target_properties( ecrad_acc_blocked_tiles_${PREC} PROPERTIES
        Fortran_MODULE_DIRECTORY "${tile_test_module}" )
    target_include_directories( ecrad_acc_blocked_tiles_${PREC} BEFORE PRIVATE "${tile_test_module}" )
    target_link_libraries( ecrad_acc_blocked_tiles_${PREC}
        PRIVATE ecrad_acc_settings.${PREC} OpenACC::OpenACC_Fortran )
    ecrad_acc_test_module_guard( ecrad_acc_blocked_tiles_${PREC} "${tile_test_module}" "${tile_test_module}" ON )
    add_test( NAME ecrad_acc_blocked_tiles_${PREC} COMMAND ecrad_acc_blocked_tiles_${PREC} )
    set_tests_properties( ecrad_acc_blocked_tiles_${PREC} PROPERTIES LABELS "accelerator;experimental" )
endif()

function( ecrad_acc_object name module_dir )
    add_library( ${name} OBJECT ${ARGN} )
    set_target_properties( ${name} PROPERTIES
        POSITION_INDEPENDENT_CODE ON Fortran_MODULE_DIRECTORY "${module_dir}" )
    target_link_libraries( ${name} PRIVATE ecrad_acc_settings.${PREC} )
endfunction()

ecrad_acc_object( ecrad_acc_aux.${PREC} "${acc_module}" ${acc_aux_sources} )
ecrad_acc_object( ecrad_acc_utilities.${PREC} "${acc_module}" ${acc_utilities_sources} )
target_link_libraries( ecrad_acc_utilities.${PREC} PRIVATE ecrad_acc_aux.${PREC} NetCDF::NetCDF_Fortran )
ecrad_acc_object( ecrad_acc_rrtmg.${PREC} "${acc_module}" ${acc_rrtmg_sources} )
target_link_libraries( ecrad_acc_rrtmg.${PREC} PRIVATE
    ecrad_acc_aux.${PREC} ecrad_acc_utilities.${PREC} NetCDF::NetCDF_Fortran OpenACC::OpenACC_Fortran )

add_library( ecrad_acc_radiation.${PREC} STATIC ${acc_radiation_sources} )
set_target_properties( ecrad_acc_radiation.${PREC} PROPERTIES
    POSITION_INDEPENDENT_CODE ON Fortran_MODULE_DIRECTORY "${acc_module}" )
target_link_libraries( ecrad_acc_radiation.${PREC} PRIVATE ecrad_acc_settings.${PREC}
    ecrad_acc_aux.${PREC} ecrad_acc_utilities.${PREC} ecrad_acc_rrtmg.${PREC} NetCDF::NetCDF_Fortran
    OpenACC::OpenACC_Fortran )

# Exercise the exact private utility and radiation objects used in the image,
# with no device required. The image's version script hides Fortran symbols, so
# these probes link its private static/object libraries, not its exported DSO.
if( HAVE_TESTS )
    set( abort_probe ecrad_acc_abort_probe_${PREC} )
    add_executable( ${abort_probe} "${PROJECT_SOURCE_DIR}/test/ifs/private_abort_probe.F90" )
    ecrad_acc_image_test( ${abort_probe} )
    foreach( mode noarg message flux )
        add_test( NAME ecrad_acc_abort_${mode}_${PREC}
            COMMAND "${CMAKE_COMMAND}" "-DPROGRAM=$<TARGET_FILE:${abort_probe}>"
                "-DMODE=${mode}" "-DEXPECT_KIND=${mode}"
                -P "${PROJECT_SOURCE_DIR}/test/ifs/private_abort_check.cmake" )
        set_tests_properties( ecrad_acc_abort_${mode}_${PREC} PROPERTIES
            ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=;NVCOMPILER_ACC_NOTIFY=3"
            LABELS "accelerator;experimental;host-only" )
    endforeach()
    add_test( NAME ecrad_acc_abort_checker_selftest_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DPROGRAM=$<TARGET_FILE:${abort_probe}>"
            "-DCHECK=${PROJECT_SOURCE_DIR}/test/ifs/private_abort_check.cmake"
            -P "${PROJECT_SOURCE_DIR}/test/ifs/private_abort_checker_selftest.cmake" )
    set_tests_properties( ecrad_acc_abort_checker_selftest_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=;NVCOMPILER_ACC_NOTIFY=3"
        LABELS "accelerator;experimental;host-only" )
    add_test( NAME ecrad_acc_module_search_selftest_${PREC}
        COMMAND "${CMAKE_COMMAND}"
            "-DCHECK=${PROJECT_SOURCE_DIR}/test/ifs/private_module_search_check.cmake"
            "-DGRAPH_CHECK=${PROJECT_SOURCE_DIR}/test/ifs/private_module_graph_check.py"
            "-DNINJA=${CMAKE_MAKE_PROGRAM}" "-DCOMPILER=${CMAKE_Fortran_COMPILER}"
            "-DPYTHON=${Python3_EXECUTABLE}"
            "-DROOT=${CMAKE_CURRENT_BINARY_DIR}/module-search-selftest"
            -P "${PROJECT_SOURCE_DIR}/test/ifs/private_module_search_selftest.cmake" )
    set_tests_properties( ecrad_acc_module_search_selftest_${PREC} PROPERTIES
        LABELS "accelerator;experimental;host-only" )
    add_test( NAME ecrad_acc_module_child_status_selftest_${PREC}
        COMMAND "${Python3_EXECUTABLE}" -B "${PROJECT_SOURCE_DIR}/test/ifs/private_module_child_status_selftest.py"
            --graph-check "${PROJECT_SOURCE_DIR}/test/ifs/private_module_graph_check.py"
            --root "${CMAKE_CURRENT_BINARY_DIR}/module-child-status-selftest" )
    set_tests_properties( ecrad_acc_module_child_status_selftest_${PREC} PROPERTIES
        LABELS "accelerator;experimental;host-only" )
    if( ECRAD_PRIVATE_OPENACC_TILE_TEST )
        add_test( NAME ecrad_acc_module_graph_selftest_${PREC}
            COMMAND "${Python3_EXECUTABLE}" -B "${PROJECT_SOURCE_DIR}/test/ifs/private_module_graph_selftest.py"
                --db "${CMAKE_BINARY_DIR}/compile_commands.json" --build "${CMAKE_BINARY_DIR}"
                --abort-target "${abort_probe}" --abort-program "$<TARGET_FILE:${abort_probe}>"
                --abort-output "${CMAKE_CURRENT_BINARY_DIR}/${abort_probe}_modules"
                --tile-target "ecrad_acc_blocked_tiles_${PREC}"
                --tile-program "$<TARGET_FILE:ecrad_acc_blocked_tiles_${PREC}>"
                --tile-output "${tile_test_module}"
                --tile-manifest "${CMAKE_CURRENT_BINARY_DIR}/ecrad_acc_blocked_tiles_${PREC}_local_modules.sha256"
                --private "${acc_module}" --native-dp "${PROJECT_BINARY_DIR}/radiation.dp/module"
                --native-sp "${PROJECT_BINARY_DIR}/radiation.sp/module"
                --ninja "${CMAKE_MAKE_PROGRAM}" --compiler "${CMAKE_Fortran_COMPILER}"
                --cmake "${CMAKE_COMMAND}" --check "${PROJECT_SOURCE_DIR}/test/ifs/private_module_search_check.cmake"
                --graph-check "${PROJECT_SOURCE_DIR}/test/ifs/private_module_graph_check.py"
                --alternate-source "${PROJECT_SOURCE_DIR}/test/gas/gas_assert_units.F90"
                --root "${CMAKE_CURRENT_BINARY_DIR}/module-graph-selftest" )
        set_tests_properties( ecrad_acc_module_graph_selftest_${PREC} PROPERTIES
            LABELS "accelerator;experimental;host-only" )
        add_test( NAME ecrad_acc_module_alias_selftest_${PREC}
            COMMAND "${Python3_EXECUTABLE}" -B "${PROJECT_SOURCE_DIR}/test/ifs/private_module_alias_selftest.py"
                --db "${CMAKE_BINARY_DIR}/compile_commands.json" --build "${CMAKE_BINARY_DIR}"
                --tile-target "ecrad_acc_blocked_tiles_${PREC}"
                --tile-output "${tile_test_module}"
                --tile-manifest "${CMAKE_CURRENT_BINARY_DIR}/ecrad_acc_blocked_tiles_${PREC}_local_modules.sha256"
                --private "${acc_module}" --ninja "${CMAKE_MAKE_PROGRAM}" --compiler "${CMAKE_Fortran_COMPILER}"
                --cmake "${CMAKE_COMMAND}" --check "${PROJECT_SOURCE_DIR}/test/ifs/private_module_search_check.cmake"
                --graph-check "${PROJECT_SOURCE_DIR}/test/ifs/private_module_graph_check.py"
                --root "${CMAKE_CURRENT_BINARY_DIR}/module-alias-selftest" )
        set_tests_properties( ecrad_acc_module_alias_selftest_${PREC} PROPERTIES
            LABELS "accelerator;experimental;host-only" )
    endif()
endif()

# Preserve the donor's inlining boundary while comparing against its saved
# fields. Libraries must have distinct names for parallel SP and DP builds.
set( inline_sources
    radiation/radiation_random_numbers.F90
    radiation/radiation_lw_derivatives.F90
    radiation/radiation_adding_ica_lw.F90
    radiation/radiation_adding_ica_sw.F90
    radiation/radiation_cloud_generator_acc.F90
    radiation/radiation_two_stream.F90
    radiation/radiation_matrix.F90 )
set( inline_functions reshape initialize_acc uniform_distribution_acc
    calc_lw_derivatives_ica2 modify_lw_derivatives_ica
    adding_ica_lw fast_adding_ica_lw calc_fluxes_no_scattering_lw
    adding_ica_sw cloud_generator_acc calc_ref_trans_sw calc_ref_trans_lw
    calc_reflectance_transmittance_sw calc_no_scattering_transmittance_lw calc_two_stream_gammas_sw )
list( JOIN inline_functions "," inline_functions_csv )
set( inline_library "ecrad_acc.${PREC}.il" )
ecrad_acc_object( ecrad_acc_inline.${PREC} "${acc_module}" ${inline_sources} )
target_link_libraries( ecrad_acc_inline.${PREC} PRIVATE
    ecrad_acc_aux.${PREC} ecrad_acc_utilities.${PREC} ecrad_acc_rrtmg.${PREC} NetCDF::NetCDF_Fortran
    OpenACC::OpenACC_Fortran )
target_compile_options( ecrad_acc_inline.${PREC} PRIVATE "-Mextract=lib:${inline_library},${inline_functions_csv}" )
# Ninja only guarantees dependency custom commands before compiling an
# add_dependencies consumer; it may otherwise start consumer compilation
# while this object library is still being built. Materialise a stamp after
# all extractor objects so -Minline never reads a missing/partial library.
set( inline_ready "${CMAKE_CURRENT_BINARY_DIR}/inline-ready.stamp" )
add_custom_command( OUTPUT "${inline_ready}"
    COMMAND "${CMAKE_COMMAND}" -E touch "${inline_ready}"
    DEPENDS $<TARGET_OBJECTS:ecrad_acc_inline.${PREC}>
    VERBATIM )
add_custom_target( ecrad_acc_inline_ready.${PREC} DEPENDS "${inline_ready}" )
add_dependencies( ecrad_acc_radiation.${PREC} ecrad_acc_inline_ready.${PREC} )
set( inline_consumers ${acc_radiation_sources} )
list( REMOVE_ITEM inline_consumers ${inline_sources} )
set_property( SOURCE ${inline_consumers} APPEND PROPERTY COMPILE_OPTIONS
    "-Minline=lib:${inline_library},${inline_functions_csv}" )
set_property( SOURCE ${inline_consumers} APPEND PROPERTY OBJECT_DEPENDS "${inline_ready}" )

if( ECRAD_PRIVATE_OPENACC_REGIONS_TEST )
    if( NOT HAVE_TESTS )
        message( FATAL_ERROR "The private OpenACC regions test requires ENABLE_TESTS" )
    endif()
    # Link only the private image's objects and modules, never native Fortran
    # modules. Separate working directories prevent SP/DP snapshot collisions.
    set( regions_test_dir "${CMAKE_CURRENT_BINARY_DIR}/regions-test" )
    file( MAKE_DIRECTORY "${regions_test_dir}" )
    add_executable( ecrad_acc_tripleclouds_regions_${PREC}
        "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_regions.F90" )
    ecrad_acc_image_test( ecrad_acc_tripleclouds_regions_${PREC} )
    add_test( NAME ecrad_acc_tripleclouds_regions_${PREC}
        COMMAND bash "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_regions_check.sh"
            $<TARGET_FILE:ecrad_acc_tripleclouds_regions_${PREC}> pass )
    set_tests_properties( ecrad_acc_tripleclouds_regions_${PREC} PROPERTIES
        WORKING_DIRECTORY "${regions_test_dir}" LABELS "accelerator;experimental" )

    add_executable( ecrad_acc_tripleclouds_regions_aba_${PREC}
        "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_regions_aba.F90" )
    ecrad_acc_image_test( ecrad_acc_tripleclouds_regions_aba_${PREC} )
    foreach( mode pass stale-region stale-mask region-padding scale-padding mask-padding top-padding nonfinite )
        set( test_name "ecrad_acc_tripleclouds_regions_aba_${PREC}_${mode}" )
        add_test( NAME "${test_name}"
            COMMAND bash "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_regions_check.sh"
                $<TARGET_FILE:ecrad_acc_tripleclouds_regions_aba_${PREC}> "${mode}" )
        set_tests_properties( "${test_name}" PROPERTIES
            WORKING_DIRECTORY "${regions_test_dir}" LABELS "accelerator;experimental" )
    endforeach()
endif()

if( ECRAD_PRIVATE_OPENACC_TABLES_TEST )
    if( NOT HAVE_TESTS )
        message( FATAL_ERROR "The private OpenACC tables test requires ENABLE_TESTS" )
    endif()
    find_package( Python3 REQUIRED COMPONENTS Interpreter )
    find_program( ECRAD_TABLES_NCDUMP ncdump REQUIRED )
    set( tables_test_dir "${CMAKE_CURRENT_BINARY_DIR}/tables-test" )
    file( MAKE_DIRECTORY "${tables_test_dir}" )
    add_executable( ecrad_acc_ecckd_tables_${PREC}
        "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_tables.F90" )
    ecrad_acc_image_test( ecrad_acc_ecckd_tables_${PREC} )
    add_test( NAME ecrad_acc_ecckd_tables_${PREC}
        COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_tables_check.py"
        device ${PREC} $<TARGET_FILE:ecrad_acc_ecckd_tables_${PREC}>
        "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc"
        "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_sw_climate_rgb-32b_ckd-definition.nc"
        "${ECRAD_TABLES_NCDUMP}" "${tables_test_dir}/device.log" )
    set_tests_properties( ecrad_acc_ecckd_tables_${PREC} PROPERTIES LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_ecckd_tables_host_negative_${PREC}
        COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_tables_check.py"
        host-negative ${PREC} $<TARGET_FILE:ecrad_acc_ecckd_tables_${PREC}>
        "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc"
        "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_sw_climate_rgb-32b_ckd-definition.nc"
        "${ECRAD_TABLES_NCDUMP}" "${tables_test_dir}/host-negative.log" )
    set_tests_properties( ecrad_acc_ecckd_tables_host_negative_${PREC} PROPERTIES LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_ecckd_tables_validator_self_test_${PREC}
        COMMAND "${Python3_EXECUTABLE}" "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_tables_metrics.py" --self-test )
    set_tests_properties( ecrad_acc_ecckd_tables_validator_self_test_${PREC} PROPERTIES LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_ecckd_tables_missing_cycle_${PREC}
        COMMAND "${CMAKE_COMMAND}"
        "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_ecckd_tables_${PREC}>"
        "-DLW_FILE=${PROJECT_SOURCE_DIR}/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc"
        "-DSW_FILE=${PROJECT_SOURCE_DIR}/data/ecckd-1.0_sw_climate_rgb-32b_ckd-definition.nc"
        -P "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_tables_missing_cycle.cmake" )
    set_tests_properties( ecrad_acc_ecckd_tables_missing_cycle_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=host" LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_ecckd_tables_metrics_self_test_${PREC}
        COMMAND ecrad_acc_ecckd_tables_${PREC}
        "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc"
        "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_sw_climate_rgb-32b_ckd-definition.nc" metrics-self-test )
    set_tests_properties( ecrad_acc_ecckd_tables_metrics_self_test_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=host" PASS_REGULAR_EXPRESSION "TABLE_CPU_CONTROLS_PASSED"
        LABELS "accelerator;experimental" )
endif()

if( ECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST )
    if( NOT HAVE_TESTS )
        message( FATAL_ERROR "The private ecCKD optics tests require ENABLE_TESTS" )
    endif()
    set( optics_test_dir "${CMAKE_CURRENT_BINARY_DIR}/ecckd-optics-test" )
    set( sw_coeff "${PROJECT_SOURCE_DIR}/data/ecckd-1.4_sw_climate_rgb-32b_ckd-definition.nc" )
    set( lw_coeff "${PROJECT_SOURCE_DIR}/data/ecckd-1.0_lw_climate_fsck-32b_ckd-definition.nc" )
    file( MAKE_DIRECTORY "${optics_test_dir}" )
    foreach( component optics sw_host sw_refresh sw_units )
        add_executable( ecrad_acc_ecckd_${component}_${PREC}
            "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_${component}.F90" )
        ecrad_acc_image_test( ecrad_acc_ecckd_${component}_${PREC} )
    endforeach()
    add_test( NAME ecrad_acc_ecckd_optics_${PREC}
        COMMAND ecrad_acc_ecckd_optics_${PREC} "${sw_coeff}" "${lw_coeff}" )
    add_test( NAME ecrad_acc_ecckd_sw_host_${PREC}
        COMMAND ecrad_acc_ecckd_sw_host_${PREC} "${sw_coeff}" )
    add_test( NAME ecrad_acc_ecckd_sw_refresh_${PREC}
        COMMAND ecrad_acc_ecckd_sw_refresh_${PREC} "${sw_coeff}" )
    add_test( NAME ecrad_acc_ecckd_sw_units_${PREC}
        COMMAND ecrad_acc_ecckd_sw_units_${PREC} "${sw_coeff}" )
    add_test( NAME ecrad_acc_ecckd_sw_units_controls_${PREC}
        COMMAND ecrad_acc_ecckd_sw_units_${PREC} controls )
    add_test( NAME ecrad_acc_ecckd_sw_units_no_gpu_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_ecckd_sw_units_${PREC}>"
            "-DSW_FILE=${sw_coeff}" -P "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_sw_units_no_gpu.cmake" )
    add_test( NAME ecrad_acc_ecckd_sw_refresh_controls_${PREC}
        COMMAND ecrad_acc_ecckd_sw_refresh_${PREC} controls )
    add_test( NAME ecrad_acc_ecckd_sw_refresh_missing_cycle_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_ecckd_sw_refresh_${PREC}>"
            "-DSW_FILE=${sw_coeff}" "-DTEST_MODE=missing-present"
            "-DEXPECTED=no information present on solar cycle"
            -P "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_sw_guard.cmake" )
    add_test( NAME ecrad_acc_ecckd_optics_controls_${PREC}
        COMMAND ecrad_acc_ecckd_optics_${PREC} controls )
    set_tests_properties( ecrad_acc_ecckd_optics_${PREC} ecrad_acc_ecckd_sw_host_${PREC}
        PROPERTIES WORKING_DIRECTORY "${optics_test_dir}" LABELS "accelerator;experimental" )
    set_tests_properties( ecrad_acc_ecckd_sw_refresh_${PREC} ecrad_acc_ecckd_sw_refresh_missing_cycle_${PREC}
        PROPERTIES WORKING_DIRECTORY "${optics_test_dir}" LABELS "accelerator;experimental" )
    set_tests_properties( ecrad_acc_ecckd_sw_units_${PREC}
        PROPERTIES WORKING_DIRECTORY "${optics_test_dir}" LABELS "accelerator;experimental" )
    set_tests_properties( ecrad_acc_ecckd_sw_units_controls_${PREC}
        PROPERTIES ENVIRONMENT "ACC_DEVICE_TYPE=host" PASS_REGULAR_EXPRESSION "UNITS_CPU_CONTROLS_PASSED"
        LABELS "accelerator;experimental" )
    set_tests_properties( ecrad_acc_ecckd_sw_units_no_gpu_${PREC}
        PROPERTIES ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=;NVCOMPILER_ACC_NOTIFY=1"
        LABELS "accelerator;experimental" )
    set_tests_properties( ecrad_acc_ecckd_sw_refresh_controls_${PREC}
        PROPERTIES ENVIRONMENT "ACC_DEVICE_TYPE=host" PASS_REGULAR_EXPRESSION "REFRESH_CPU_CONTROLS_PASSED"
        LABELS "accelerator;experimental" )
    set_tests_properties( ecrad_acc_ecckd_optics_controls_${PREC}
        PROPERTIES ENVIRONMENT "ACC_DEVICE_TYPE=host" PASS_REGULAR_EXPRESSION "OPTICS_CPU_CONTROLS_PASSED"
        LABELS "accelerator;experimental" )
    foreach( guard reject-mixed-sw reject-mixed-lw reject-lw reject-disabled-sw reject-no-gpu )
        set( expected "Private ecCKD SW component requires SW-only and both ecCKD selectors" )
        if( guard STREQUAL "reject-no-gpu" )
            set( expected "Private ecCKD SW component requires an active NVIDIA device" )
        endif()
        add_test( NAME ecrad_acc_ecckd_sw_${guard}_${PREC}
            COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_ecckd_sw_host_${PREC}>"
                "-DSW_FILE=${sw_coeff}" "-DTEST_MODE=${guard}" "-DEXPECTED=${expected}"
                -P "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_sw_guard.cmake" )
        set_tests_properties( ecrad_acc_ecckd_sw_${guard}_${PREC} PROPERTIES
            ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=" LABELS "accelerator;experimental" )
    endforeach()
    add_test( NAME ecrad_acc_ecckd_sw_reject-no-visible-nvidia_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_ecckd_sw_host_${PREC}>"
            "-DSW_FILE=${sw_coeff}" "-DTEST_MODE=reject-no-gpu"
            "-DEXPECTED=Private ecCKD SW component requires an active NVIDIA device"
            -P "${PROJECT_SOURCE_DIR}/test/ifs/private_ecckd_sw_guard.cmake" )
    set_tests_properties( ecrad_acc_ecckd_sw_reject-no-visible-nvidia_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=nvidia;CUDA_VISIBLE_DEVICES=" LABELS "accelerator;experimental" )
    # Compile the published gas contract test against the private modules as
    # well as against native modules; each precision has its own image.
    add_executable( ecrad_acc_gas_assert_units_${PREC} "${PROJECT_SOURCE_DIR}/test/gas/gas_assert_units.F90" )
    ecrad_acc_image_test( ecrad_acc_gas_assert_units_${PREC} )
    target_compile_definitions( ecrad_acc_gas_assert_units_${PREC} PRIVATE ECRAD_PRIVATE_GAS_MODULE_TEST )
    set( gas_link_map "${CMAKE_CURRENT_BINARY_DIR}/gas_assert_units_${PREC}.map" )
    target_link_options( ecrad_acc_gas_assert_units_${PREC} PRIVATE "LINKER:-Map,${gas_link_map}" )
    add_test( NAME ecrad_acc_gas_link_guard_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DMAP=${gas_link_map}" "-DPREC=${PREC}"
            "-DNM=${CMAKE_NM}" "-DPROGRAM=$<TARGET_FILE:ecrad_acc_gas_assert_units_${PREC}>"
            -P "${PROJECT_SOURCE_DIR}/test/ifs/private_gas_link_check.cmake" )
    set_tests_properties( ecrad_acc_gas_link_guard_${PREC} PROPERTIES LABELS "accelerator;experimental;host-only" )
    add_test( NAME ecrad_acc_gas_assert_units_${PREC} COMMAND ecrad_acc_gas_assert_units_${PREC} )
    set_tests_properties( ecrad_acc_gas_assert_units_${PREC}
        PROPERTIES ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=" LABELS "accelerator;experimental" )
    foreach( mode all_units all_scale single_units single_scale )
        add_test( NAME ecrad_acc_gas_abort_${mode}_${PREC}
            COMMAND "${CMAKE_COMMAND}" "-DPROGRAM=$<TARGET_FILE:ecrad_acc_gas_assert_units_${PREC}>"
                "-DMODE=${mode}" -P "${PROJECT_SOURCE_DIR}/test/gas/check_abort.cmake" )
        set_tests_properties( ecrad_acc_gas_abort_${mode}_${PREC}
            PROPERTIES ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=" LABELS "accelerator;experimental" )
    endforeach()
endif()

if( ECRAD_PRIVATE_OPENACC_TC_LW_TEST )
    if( NOT HAVE_TESTS )
        message( FATAL_ERROR "The private Tripleclouds LW test requires ENABLE_TESTS" )
    endif()
    set( tc_lw_test_dir "${CMAKE_CURRENT_BINARY_DIR}/tc-lw-test" )
    file( MAKE_DIRECTORY "${tc_lw_test_dir}" )
    add_executable( ecrad_acc_tripleclouds_lw_${PREC}
        "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_lw.F90" )
    ecrad_acc_image_test( ecrad_acc_tripleclouds_lw_${PREC} )
    add_test( NAME ecrad_acc_tripleclouds_lw_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_tripleclouds_lw_${PREC}>"
        -P "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_lw_trace.cmake" )
    set_tests_properties( ecrad_acc_tripleclouds_lw_${PREC} PROPERTIES
        WORKING_DIRECTORY "${tc_lw_test_dir}" LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_tripleclouds_lw_controls_${PREC}
        COMMAND ecrad_acc_tripleclouds_lw_${PREC} controls )
    set_tests_properties( ecrad_acc_tripleclouds_lw_controls_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=host" PASS_REGULAR_EXPRESSION "LW_CONTROLS_PASSED"
        LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_tripleclouds_lw_no_device_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_tripleclouds_lw_${PREC}>"
        "-DOUT_PREFIX=${CMAKE_CURRENT_BINARY_DIR}/tc-lw-no-device-host"
        -P "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_lw_no_device.cmake" )
    set_tests_properties( ecrad_acc_tripleclouds_lw_no_device_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=" LABELS "accelerator;experimental" )
    add_test( NAME ecrad_acc_tripleclouds_lw_no_visible_nvidia_${PREC}
        COMMAND "${CMAKE_COMMAND}" "-DTEST_EXEC=$<TARGET_FILE:ecrad_acc_tripleclouds_lw_${PREC}>"
        "-DOUT_PREFIX=${CMAKE_CURRENT_BINARY_DIR}/tc-lw-no-visible-nvidia"
        -P "${PROJECT_SOURCE_DIR}/test/ifs/private_tripleclouds_lw_no_device.cmake" )
    set_tests_properties( ecrad_acc_tripleclouds_lw_no_visible_nvidia_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=nvidia;CUDA_VISIBLE_DEVICES=" LABELS "accelerator;experimental" )
    set( tc_lw_host_dir "${CMAKE_CURRENT_BINARY_DIR}/tc-lw-host-fixture" )
    file( MAKE_DIRECTORY "${tc_lw_host_dir}" )
    add_test( NAME ecrad_acc_tripleclouds_lw_host_fixture_${PREC}
        COMMAND ecrad_acc_tripleclouds_lw_${PREC} host-fixture )
    set_tests_properties( ecrad_acc_tripleclouds_lw_host_fixture_${PREC} PROPERTIES
        ENVIRONMENT "ACC_DEVICE_TYPE=host;CUDA_VISIBLE_DEVICES=" WORKING_DIRECTORY "${tc_lw_host_dir}"
        PASS_REGULAR_EXPRESSION "PASS host LW fixture without device stale controls"
        LABELS "accelerator;experimental" )
endif()

ecrad_acc_object( ecrad_acc_ifs.${PREC} "${ifs_module}" ${acc_ifs_sources} )
ecrad_acc_object( ecrad_acc_driver.${PREC} "${driver_module}" ${acc_driver_sources} )
foreach( target_name ecrad_acc_ifs.${PREC} ecrad_acc_driver.${PREC} )
    target_link_libraries( ${target_name} PRIVATE ecrad_acc_radiation.${PREC} OpenACC::OpenACC_Fortran )
endforeach()
target_include_directories( ecrad_acc_ifs.${PREC} PRIVATE "${PROJECT_SOURCE_DIR}/ifs" "${ifs_module}" )
target_include_directories( ecrad_acc_driver.${PREC} PRIVATE "${driver_module}" )
target_compile_definitions( ecrad_acc_driver.${PREC} PRIVATE NO_OPENMP )

add_library( ecrad_private_acc.${PREC} SHARED ${acc_entry_sources} )
set_target_properties( ecrad_private_acc.${PREC} PROPERTIES Fortran_MODULE_DIRECTORY "${acc_module}" )
target_include_directories( ecrad_private_acc.${PREC} PRIVATE "${ifs_module}" "${driver_module}" )
target_compile_definitions( ecrad_private_acc.${PREC} PRIVATE NO_OPENMP )
if( ECRAD_PRIVATE_OPENACC_REENTRY_TEST )
    target_compile_definitions( ecrad_private_acc.${PREC} PRIVATE ECRAD_ACC_REENTRY_TEST )
endif()
if( ECRAD_PRIVATE_OPENACC_BLOCKED_TEST )
    target_compile_definitions( ecrad_private_acc.${PREC} PRIVATE ECRAD_ACC_BLOCKED_TEST )
endif()
target_link_libraries( ecrad_private_acc.${PREC} PRIVATE ecrad_acc_settings.${PREC}
    ecrad_acc_ifs.${PREC} ecrad_acc_driver.${PREC} ecrad_acc_radiation.${PREC} OpenACC::OpenACC_Fortran )
set( export_map "${CMAKE_CURRENT_SOURCE_DIR}/driver/private-acc.map" )
target_link_options( ecrad_private_acc.${PREC} PRIVATE "LINKER:--version-script=${export_map}" "LINKER:-z,defs" )
set_property( TARGET ecrad_private_acc.${PREC} APPEND PROPERTY LINK_DEPENDS "${export_map}" )
