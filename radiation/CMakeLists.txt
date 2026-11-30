# (C) Copyright 2014- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

include( ecrad_source_file_compile_flags )

set( radiation_SOURCES
        radiation_adding_ica_lw.F90
        radiation_adding_ica_sw.F90
        radiation_aerosol_optics_data.F90
        radiation_aerosol_optics_description.F90
        radiation_aerosol_optics.F90
        radiation_aerosol.F90
        radiation_check.F90
        radiation_cloud_cover.F90
        radiation_cloud_generator.F90
        radiation_cloud_generator_acc.F90
        radiation_cloud_optics_data.F90
        radiation_cloud_optics.F90
        radiation_cloud.F90
        radiation_cloudless_lw.F90
        radiation_cloudless_sw.F90
        radiation_config.F90
        radiation_constants.F90
        radiation_delta_eddington.h
        radiation_ecckd_gas.F90
        radiation_ecckd_interface.F90
        radiation_ecckd.F90
        radiation_flux.F90
        radiation_gas_constants.F90
        radiation_gas.F90
        radiation_general_cloud_optics_data.F90
        radiation_general_cloud_optics.F90
        radiation_homogeneous_lw.F90
        radiation_homogeneous_sw.F90
        radiation_ice_optics_baran.F90
        radiation_ice_optics_baran2016.F90
        radiation_ice_optics_baran2017.F90
        radiation_ice_optics_fu.F90
        radiation_ice_optics_yi.F90
        radiation_ifs_rrtm.F90
        radiation_interface.F90
        radiation_liquid_optics_jahangir.F90
        radiation_liquid_optics_nielsen.F90
        radiation_liquid_optics_slingo.F90
        radiation_liquid_optics_socrates.F90
        radiation_lw_derivatives.F90
        radiation_matrix.F90
        radiation_mcica_omp_lw.F90
        radiation_mcica_omp_sw.F90
        radiation_mcica_acc_lw.F90
        radiation_mcica_acc_sw.F90
        radiation_mcica_lw.F90
        radiation_mcica_sw.F90
        radiation_monochromatic.F90
        radiation_optical_depth_scaling.h
        radiation_overlap.F90
        radiation_pdf_sampler.F90
        radiation_random_numbers.F90
        radiation_regions.F90
        radiation_save.F90
        radiation_single_level.F90
        radiation_spartacus_lw.F90
        radiation_spartacus_sw.F90
        radiation_spectral_definition.F90
        radiation_thermodynamics.F90
        radiation_tripleclouds_lw.F90
        radiation_tripleclouds_sw.F90
        radiation_two_stream.F90
)

ecrad_select_gpu_sources( radiation_SOURCES )

if( HAVE_CPU_RRTMG_COEXISTENCE )
    # Extract a complete method from a shared-type module, without accelerator
    # directives. Fail at configure time if the source markers ever change.
    function( ecrad_extract_cpu_method source method output )
        set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source}" )
        file( READ "${source}" source_text )
        set( begin_marker "  subroutine ${method}(" )
        set( end_marker "  end subroutine ${method}" )
        string( FIND "${source_text}" "${begin_marker}" begin_pos )
        string( FIND "${source_text}" "${end_marker}" end_pos )
        if( begin_pos LESS 0 OR end_pos LESS begin_pos )
            message( FATAL_ERROR "Unable to extract ${method} from ${source}" )
        endif()
        string( LENGTH "${end_marker}" end_length )
        math( EXPR method_length "${end_pos} - ${begin_pos} + ${end_length}" )
        string( SUBSTRING "${source_text}" ${begin_pos} ${method_length} method_text )
        foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
            string( REPLACE "${directive}" "!${directive}" method_text "${method_text}" )
        endforeach()
        set( ${output} "${method_text}" PARENT_SCOPE )
    endfunction()

    # Build the CPU gas-optics adapter against the private CPU RRTMG kernels,
    # while retaining the public container types shared with the GPU adapter.
    set( cpu_rrtmg_adapter "${CMAKE_CURRENT_BINARY_DIR}/radiation_ifs_rrtm_cpu.F90" )
    file( GENERATE OUTPUT "${cpu_rrtmg_adapter}"
          CONTENT "#include \"${PROJECT_BINARY_DIR}/ifsrrtm.${PREC}/cpu_rrtmg_names.h\"\n#define radiation_ifs_rrtm radiation_ifs_rrtm_cpu\n#include \"${CMAKE_CURRENT_SOURCE_DIR}/radiation_ifs_rrtm.F90\"\n" )
    list( APPEND radiation_SOURCES "${cpu_rrtmg_adapter}" )

    # Host copy of the GPU adapter: preserve GPU preprocessor branches and
    # namespaced GPU kernels while removing its accelerator data operations.
    set( gpu_rrtmg_adapter "${CMAKE_CURRENT_SOURCE_DIR}/radiation_ifs_rrtm_gpu.F90" )
    set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${gpu_rrtmg_adapter}" )
    file( READ "${gpu_rrtmg_adapter}" gpu_host_adapter_text )
    foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
        string( REPLACE "${directive}" "!${directive}" gpu_host_adapter_text "${gpu_host_adapter_text}" )
    endforeach()
    set( gpu_host_adapter "${CMAKE_CURRENT_BINARY_DIR}/radiation_ifs_rrtm_gpu_host.F90" )
    file( GENERATE OUTPUT "${gpu_host_adapter}" CONTENT
          "#include \"${PROJECT_BINARY_DIR}/ifsrrtm.${PREC}/gpu_host_rrtmg_names.h\"\n#define radiation_ifs_rrtm radiation_ifs_rrtm_gpu_host\n${gpu_host_adapter_text}" )
    list( APPEND radiation_SOURCES "${gpu_host_adapter}" )

    # Compile host copies of the accelerator optics and solver sources with
    # their original backend preprocessor branches. No mutable global device
    # selector is involved, and existing device kernels are unchanged.
    set( gpu_host_modules radiation_cloud_optics radiation_aerosol_optics radiation_cloud_generator_acc )
    if( HAVE_ACC )
        list( APPEND gpu_host_modules radiation_mcica_acc_gpoint_sw radiation_mcica_acc_gpoint_lw )
    else()
        list( APPEND gpu_host_modules radiation_mcica_omp_sw radiation_mcica_omp_lw )
    endif()
    foreach( module IN LISTS gpu_host_modules )
        set( source "${CMAKE_CURRENT_SOURCE_DIR}/${module}.F90" )
        set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source}" )
        file( READ "${source}" host_text )
        foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
            string( REPLACE "${directive}" "!${directive}" host_text "${host_text}" )
        endforeach()
        if( module STREQUAL "radiation_aerosol_optics" )
            set( host_aerosol_acc "#if defined(_OPENACC) || defined(OMPGPU)\n    llacc = .true.\n#else\n    llacc = .false.\n#endif" )
            string( FIND "${host_text}" "${host_aerosol_acc}" host_aerosol_pos )
            if( host_aerosol_pos LESS 0 )
                message( FATAL_ERROR "Unable to disable GPU gas access in host aerosol optics" )
            endif()
            string( REPLACE "${host_aerosol_acc}" "    llacc = .false." host_text "${host_text}" )
        endif()
        set( host_module "${CMAKE_CURRENT_BINARY_DIR}/${module}_gpu_host.F90" )
        set( host_module_prefix "#define ${module} ${module}_gpu_host\n" )
        if( module MATCHES "^radiation_mcica_" )
            string( APPEND host_module_prefix "#define radiation_cloud_generator_acc radiation_cloud_generator_acc_gpu_host\n" )
        endif()
        file( GENERATE OUTPUT "${host_module}" CONTENT "${host_module_prefix}${host_text}" )
        list( APPEND radiation_SOURCES "${host_module}" )
    endforeach()

    # Host versions of GPU type-bound methods keep the original public type
    # and method signatures intact. Extract the GPU branches and their helpers.
    set( gpu_host_surface_methods "" )
    foreach( method get_albedos get_lw_albedo_bands_gpu get_albedo_bands_omp get_lw_albedo_omp )
        ecrad_extract_cpu_method( "${CMAKE_CURRENT_SOURCE_DIR}/radiation_single_level.F90" "${method}" method_text )
        string( APPEND gpu_host_surface_methods "${method_text}\n" )
    endforeach()
    set( gpu_host_surface "${CMAKE_CURRENT_BINARY_DIR}/radiation_single_level_gpu_host.F90" )
    file( GENERATE OUTPUT "${gpu_host_surface}" CONTENT
          "#define get_albedos get_albedos_gpu_host\nmodule radiation_single_level_gpu_host\n  use parkind1, only : jprb\n  use radiation_single_level, only : single_level_type\n  use radiation_io, only : nulerr, radiation_abort\n  implicit none\ncontains\n${gpu_host_surface_methods}end module radiation_single_level_gpu_host\n" )
    list( APPEND radiation_SOURCES "${gpu_host_surface}" )

    ecrad_extract_cpu_method( "${CMAKE_CURRENT_SOURCE_DIR}/radiation_cloud.F90" crop_cloud_fraction gpu_host_crop_method )
    set( gpu_host_cloud "${CMAKE_CURRENT_BINARY_DIR}/radiation_cloud_gpu_host.F90" )
    file( GENERATE OUTPUT "${gpu_host_cloud}" CONTENT
          "#define crop_cloud_fraction crop_cloud_fraction_gpu_host\nmodule radiation_cloud_gpu_host\n  use parkind1, only : jprb\n  use radiation_cloud, only : cloud_type\n  use radiation_io, only : radiation_abort\n  implicit none\ncontains\n${gpu_host_crop_method}\nend module radiation_cloud_gpu_host\n" )
    list( APPEND radiation_SOURCES "${gpu_host_cloud}" )

    # The spectral flux methods belong to the public flux type. Extract the
    # same GPU branches into host procedures, preserving summation order.
    set( gpu_host_flux_methods "" )
    foreach( method calc_surface_spectral calc_toa_spectral sum_surf_band_omp canopy_sw_weights_omp
                    sum_surf_lw_band_gpu canopy_lw_nearest_omp canopy_nearest_gpu )
        ecrad_extract_cpu_method( "${CMAKE_CURRENT_SOURCE_DIR}/radiation_flux.F90" "${method}" method_text )
        string( APPEND gpu_host_flux_methods "${method_text}\n" )
    endforeach()
    set( gpu_host_flux "${CMAKE_CURRENT_BINARY_DIR}/radiation_flux_gpu_host.F90" )
    file( GENERATE OUTPUT "${gpu_host_flux}" CONTENT
          "module radiation_flux_gpu_host\n  use parkind1, only : jprb\n  use radiation_flux, only : flux_type, indexed_sum, indexed_sum_vec, use_indexed_sum_vec\n  use radiation_io, only : radiation_abort\n  implicit none\ncontains\n${gpu_host_flux_methods}end module radiation_flux_gpu_host\n" )
    list( APPEND radiation_SOURCES "${gpu_host_flux}" )

    # Reuse the native CPU surface mapping with the shared single-level type.
    # Accelerator directives are comments here and preprocessor selection is
    # forced to the CPU branch, without modifying the existing GPU path.
    ecrad_extract_cpu_method( "${CMAKE_CURRENT_SOURCE_DIR}/radiation_single_level.F90"
                              get_albedos single_level_method )
    set( cpu_surface_source "${CMAKE_CURRENT_BINARY_DIR}/radiation_single_level_cpu.F90" )
    file( GENERATE OUTPUT "${cpu_surface_source}" CONTENT
          "#undef OMPGPU\n#undef ACCGPU\n#undef _OPENACC\n#define get_albedos get_albedos_cpu\nmodule radiation_single_level_cpu\n  use parkind1, only : jprb\n  use radiation_single_level, only : single_level_type\n  implicit none\ncontains\n${single_level_method}\nend module radiation_single_level_cpu\n" )
    list( APPEND radiation_SOURCES "${cpu_surface_source}" )

    # The spectral flux methods belong to the shared flux_type.  Extract their
    # native CPU branches into a companion module so they do not launch target
    # kernels when called by a CPU implementation in the same process.  Keep
    # the original implementation as the single source of arithmetic.
    set( flux_source "${CMAKE_CURRENT_SOURCE_DIR}/radiation_flux.F90" )
    set( cpu_flux_methods "" )
    foreach( method calc_surface_spectral calc_toa_spectral )
        ecrad_extract_cpu_method( "${flux_source}" "${method}" method_text )
        string( APPEND cpu_flux_methods "${method_text}\n" )
    endforeach()
    set( cpu_flux_source "${CMAKE_CURRENT_BINARY_DIR}/radiation_flux_cpu.F90" )
    file( GENERATE OUTPUT "${cpu_flux_source}" CONTENT
          "#undef OMPGPU\n#undef ACCGPU\n#undef _OPENACC\nmodule radiation_flux_cpu\n  use parkind1, only : jprb\n  use radiation_flux, only : flux_type, indexed_sum, indexed_sum_vec, use_indexed_sum_vec\n  use radiation_io, only : radiation_abort\n  implicit none\ncontains\n${cpu_flux_methods}end module radiation_flux_cpu\n" )
    list( APPEND radiation_SOURCES "${cpu_flux_source}" )

    # Compile CPU optics with the same public config/cloud/aerosol types and
    # the native branches of their implementations. Device directives in the
    # generated copies are comments; the original GPU modules are untouched.
    foreach( module radiation_cloud_optics radiation_aerosol_optics )
        set( source "${CMAKE_CURRENT_SOURCE_DIR}/${module}.F90" )
        set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source}" )
        file( READ "${source}" module_text )
        foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
            string( REPLACE "${directive}" "!${directive}" module_text "${module_text}" )
        endforeach()
        set( cpu_module "${CMAKE_CURRENT_BINARY_DIR}/${module}_cpu.F90" )
        file( GENERATE OUTPUT "${cpu_module}" CONTENT
              "#undef OMPGPU\n#undef ACCGPU\n#undef _OPENACC\n#define ${module} ${module}_cpu\n${module_text}" )
        list( APPEND radiation_SOURCES "${cpu_module}" )
    endforeach()

    # Rebind the calculation flow to the CPU gas, optics and shared-type
    # helpers. These substitutions are checked so source changes cannot
    # silently leave an accelerator call in the generated CPU flow.
    set( interface_source "${CMAKE_CURRENT_SOURCE_DIR}/radiation_interface.F90" )
    set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${interface_source}" )
    file( READ "${interface_source}" cpu_interface_text )
    set( replacements
        "use radiation_single_level,   only : single_level_type|use radiation_single_level, only : single_level_type\n    use radiation_single_level_cpu, only : get_albedos_cpu"
        "use radiation_cloud,          only : cloud_type|use radiation_cloud, only : cloud_type, crop_cloud_fraction_host"
        "use radiation_flux,           only : flux_type|use radiation_flux, only : flux_type\n    use radiation_flux_cpu, only : calc_surface_spectral, calc_toa_spectral"
        "call single_level%get_albedos(&|call get_albedos_cpu(single_level, &"
        "call cloud%crop_cloud_fraction(istartcol, iendcol, &|call crop_cloud_fraction_host(cloud, istartcol, iendcol, &"
        "call flux%calc_surface_spectral(config, istartcol, iendcol)|call calc_surface_spectral(flux, config, istartcol, iendcol)"
        "call flux%calc_toa_spectral    (config, istartcol, iendcol)|call calc_toa_spectral(flux, config, istartcol, iendcol)"
    )
    foreach( replacement IN LISTS replacements )
        string( REPLACE "|" ";" pair "${replacement}" )
        list( GET pair 0 old_text )
        list( GET pair 1 new_text )
        string( FIND "${cpu_interface_text}" "${old_text}" match_pos )
        if( match_pos LESS 0 )
            message( FATAL_ERROR "Unable to rebind CPU radiation interface: ${old_text}" )
        endif()
        string( REPLACE "${old_text}" "${new_text}" cpu_interface_text "${cpu_interface_text}" )
    endforeach()
    foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
        string( REPLACE "${directive}" "!${directive}" cpu_interface_text "${cpu_interface_text}" )
    endforeach()
    set( cpu_entry "    if (lhook) call dr_hook('radiation_interface:radiation',0,hook_handle)" )
    string( FIND "${cpu_interface_text}" "${cpu_entry}" cpu_entry_pos )
    if( cpu_entry_pos LESS 0 )
        message( FATAL_ERROR "Unable to guard the experimental CPU radiation entry" )
    endif()
    string( REPLACE "${cpu_entry}" "${cpu_entry}\n    if ((config%do_lw .and. config%i_solver_lw == ISolverMcICAACC) .or. &\n         & (config%do_sw .and. config%i_solver_sw == ISolverMcICAACC)) then\n      call radiation_abort('CPU coexistence: McICA ACC host execution is not yet supported')\n    end if" cpu_interface_text "${cpu_interface_text}" )
    set( cpu_interface "${CMAKE_CURRENT_BINARY_DIR}/radiation_interface_cpu.F90" )
    file( GENERATE OUTPUT "${cpu_interface}" CONTENT
          "#undef OMPGPU\n#undef ACCGPU\n#undef _OPENACC\n#define radiation_interface radiation_interface_cpu\n#define radiation_ifs_rrtm radiation_ifs_rrtm_cpu\n#define radiation_cloud_optics radiation_cloud_optics_cpu\n#define radiation_aerosol_optics radiation_aerosol_optics_cpu\n${cpu_interface_text}" )
    list( APPEND radiation_SOURCES "${cpu_interface}" )

    # Rebind the shared GPU flow to host copies of its own optics and McICA
    # kernels. Shared container types remain the same as the device flow.
    file( READ "${interface_source}" gpu_host_interface_text )
    set( host_replacements
        "use radiation_single_level,   only : single_level_type|use radiation_single_level, only : single_level_type\n    use radiation_single_level_gpu_host, only : get_albedos_gpu_host"
        "use radiation_cloud,          only : cloud_type|use radiation_cloud, only : cloud_type\n    use radiation_cloud_gpu_host, only : crop_cloud_fraction_gpu_host"
        "use radiation_flux,           only : flux_type|use radiation_flux, only : flux_type\n    use radiation_flux_gpu_host, only : calc_surface_spectral, calc_toa_spectral"
        "call single_level%get_albedos(&|call get_albedos_gpu_host(single_level, &"
        "call cloud%crop_cloud_fraction(istartcol, iendcol, &|call crop_cloud_fraction_gpu_host(cloud, istartcol, iendcol, &"
        "call flux%calc_surface_spectral(config, istartcol, iendcol)|call calc_surface_spectral(flux, config, istartcol, iendcol)"
        "call flux%calc_toa_spectral    (config, istartcol, iendcol)|call calc_toa_spectral(flux, config, istartcol, iendcol)"
    )
    foreach( replacement IN LISTS host_replacements )
        string( REPLACE "|" ";" pair "${replacement}" )
        list( GET pair 0 old_text )
        list( GET pair 1 new_text )
        string( FIND "${gpu_host_interface_text}" "${old_text}" match_pos )
        if( match_pos LESS 0 )
            message( FATAL_ERROR "Unable to rebind GPU host radiation interface: ${old_text}" )
        endif()
        string( REPLACE "${old_text}" "${new_text}" gpu_host_interface_text "${gpu_host_interface_text}" )
    endforeach()
    foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
        string( REPLACE "${directive}" "!${directive}" gpu_host_interface_text "${gpu_host_interface_text}" )
    endforeach()
    set( host_guard "    if (lhook) call dr_hook('radiation_interface:radiation',0,hook_handle)" )
    string( REPLACE "${host_guard}" "${host_guard}\n    if ((config%do_lw .and. (config%i_gas_model_lw /= IGasModelIFSRRTMG .or. &\n         & config%i_solver_lw /= ISolverMcICAACC)) .or. &\n         & (config%do_sw .and. (config%i_gas_model_sw /= IGasModelIFSRRTMG .or. &\n         & config%i_solver_sw /= ISolverMcICAACC)) .or. config%use_general_cloud_optics .or. &\n         & config%do_save_radiative_properties) then\n      call radiation_abort('GPU host execution supports RRTMG/McICA ACC, standard cloud optics and no property dumps')\n    end if" gpu_host_interface_text "${gpu_host_interface_text}" )
    set( gpu_host_interface "${CMAKE_CURRENT_BINARY_DIR}/radiation_interface_gpu_host.F90" )
    if( HAVE_ACC )
        set( host_solver_names "#define radiation_mcica_acc_sw radiation_mcica_acc_gpoint_sw_gpu_host\n#define radiation_mcica_acc_lw radiation_mcica_acc_gpoint_lw_gpu_host\n#define solver_mcica_acc_sw solver_mcica_acc_gpoint_sw\n#define solver_mcica_acc_lw solver_mcica_acc_gpoint_lw\n" )
    else()
        set( host_solver_names "#define radiation_mcica_omp_sw radiation_mcica_omp_sw_gpu_host\n#define radiation_mcica_omp_lw radiation_mcica_omp_lw_gpu_host\n" )
    endif()
    file( GENERATE OUTPUT "${gpu_host_interface}" CONTENT
          "#define radiation_interface radiation_interface_gpu_host\n#define radiation_ifs_rrtm radiation_ifs_rrtm_gpu_host\n#define radiation_cloud_optics radiation_cloud_optics_gpu_host\n#define radiation_aerosol_optics radiation_aerosol_optics_gpu_host\n${host_solver_names}${gpu_host_interface_text}" )
    list( APPEND radiation_SOURCES "${gpu_host_interface}" )
endif()

if( HAVE_ACC )
    list( APPEND radiation_SOURCES
        radiation_mcica_acc_gpoint_lw.F90
        radiation_mcica_acc_gpoint_sw.F90 )
endif()

if( BUILD_SHARED_LIBS )
    if( HAVE_GPU )
        ecbuild_warn( "GPU support enabled: Forcing static linking for ecrad.${PREC}" )
        set( LIBRARY_TYPE STATIC )
    else()
        set( LIBRARY_TYPE SHARED )
    endif()
else()
    set( LIBRARY_TYPE STATIC )
endif()

ecbuild_add_library(
    TARGET
        ecrad.${PREC}
    TYPE
        ${LIBRARY_TYPE}
    SOURCES
        ${radiation_SOURCES}
    PUBLIC_INCLUDES
        "$<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/include>"
        "$<BUILD_INTERFACE:${CMAKE_Fortran_MODULE_DIRECTORY}>"
        "$<INSTALL_INTERFACE:${ecrad_${PREC}_INSTALL_INCLUDEDIR}>"
    PRIVATE_INCLUDES
        "${CMAKE_CURRENT_SOURCE_DIR}"
    PRIVATE_LIBS
        ecrad_base.${PREC}
        ecrad_ifsaux.${PREC}
        ecrad_utilities.${PREC}
        ifsrrtm.${PREC}
        $<${HAVE_OMP}:OpenMP::OpenMP_Fortran>
    PUBLIC_LIBS
        $<${HAVE_ACC}:OpenACC::OpenACC_Fortran>
        $<${HAVE_NVTX}:${NVTX_TARGET}>
        $<${HAVE_ROCTX}:${ROCTX_LIBRARIES}>
    PRIVATE_DEFINITIONS ${GPU_OFFLOAD}GPU
)

if( HAVE_CPU_RRTMG_COEXISTENCE )
    # Include the private objects in the static archive, rather than exporting
    # a dependency on an experimental build-tree-only object target.
    target_sources( ecrad.${PREC} PRIVATE $<TARGET_OBJECTS:ifsrrtm_cpu.${PREC}> )
    target_sources( ecrad.${PREC} PRIVATE $<TARGET_OBJECTS:ifsrrtm_gpu_host.${PREC}> )
endif()

# To ensure device code is generated and all link time dependencies are
# available with OpenMP target offloading, force the `-mp=gpu` flag for NVHPC
if( HAVE_GPU AND HAVE_OMP AND GPU_OFFLOAD STREQUAL "OMP" )
    if( CMAKE_Fortran_COMPILER_ID MATCHES "NVHPC" )
        target_compile_options( ecrad.${PREC} PRIVATE "-mp=gpu" )
        target_link_options( ecrad.${PREC} PRIVATE "-mp=gpu" )
    endif()
endif()

# Improve performance via function inlining for NVHPC
# This requires building an inline lib for Fortran, see
# https://docs.nvidia.com/hpc-sdk/compilers/hpc-compilers-user-guide/index.html#fn-inline-use
set( inlib_NAME ecrad.${PREC}.il )
option( ECRAD_ENABLE_NVHPC_INLINE_LIBRARY "Extract and use the NVHPC inline library" ON )
if( HAVE_GPU AND CMAKE_Fortran_COMPILER_ID MATCHES "PGI|NVHPC" AND ECRAD_ENABLE_NVHPC_INLINE_LIBRARY )
    set( HAVE_INLIB ON )
else()
    set( HAVE_INLIB OFF )
endif()

if( HAVE_INLIB )

    # List of source files from which functions should be inlined
    set( inlib_SOURCES
            radiation_random_numbers.F90
            radiation_lw_derivatives.F90
            radiation_adding_ica_lw.F90
            radiation_adding_ica_sw.F90
            radiation_cloud_generator_acc.F90
            radiation_two_stream.F90
    )
    set( inlib_FUNCTIONS
            initialize_acc uniform_distribution_acc
            calc_lw_derivatives_ica2 modify_lw_derivatives_ica
            adding_ica_lw fast_adding_ica_lw calc_fluxes_no_scattering_lw
            adding_ica_sw
            cloud_generator_acc
            calc_ref_trans_sw calc_ref_trans_lw calc_reflectance_transmittance_sw
                calc_no_scattering_transmittance_lw calc_two_stream_gammas_sw
    )

    # Additional sources that are required to compile inlib
    list( APPEND inlib_SOURCES
            radiation_matrix.F90
    )

    # Build the list of consumers
    set( inlib_CONSUMERS ${radiation_SOURCES} )
    list( REMOVE_ITEM inlib_CONSUMERS ${inlib_SOURCES} )

    # Declare the inlib library as an object library, although the extraction
    # pass does not actually generate object files. This makes sure we end up
    # using the same compilation options as for the actual ecrad library.
    # The ecrad library does not ingest the inlib library as a LIBRARY dependency,
    # but instead we add an explicit inter-target dependency with add_dependencies
    # to ensure the inline library is being built before the ecrad library.
    ecbuild_add_library(
        TARGET ${inlib_NAME}
        TYPE OBJECT
        SOURCES
            ${inlib_SOURCES}
        PUBLIC_INCLUDES
            "$<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/include>"
            "$<BUILD_INTERFACE:${CMAKE_Fortran_MODULE_DIRECTORY}>"
            "$<INSTALL_INTERFACE:${ecrad_${PREC}_INSTALL_INCLUDEDIR}>"
        PRIVATE_LIBS
            ecrad_base.${PREC}
            ecrad_ifsaux.${PREC}
            ecrad_utilities.${PREC}
            ifsrrtm.${PREC}
            $<${HAVE_OMP}:OpenMP::OpenMP_Fortran>
        PUBLIC_LIBS
            $<${HAVE_ACC}:OpenACC::OpenACC_Fortran>
    )

    # To ensure device code is generated and all link time dependencies are
    # available with OpenMP target offloading, force the `-mp=gpu` flag for NVHPC
    if( HAVE_GPU AND HAVE_OMP AND GPU_OFFLOAD STREQUAL "OMP" )
        if( CMAKE_Fortran_COMPILER_ID MATCHES "NVHPC" )
            target_compile_options( ${inlib_NAME} PUBLIC "-mp=gpu" )
            target_link_options( ${inlib_NAME} PUBLIC "-mp=gpu" )
        endif()
    endif()

    # Make sure the inline library is created first
    add_dependencies( ecrad.${PREC} ${inlib_NAME} )

    # The compile flags to add to the relevant source files
    list( JOIN inlib_FUNCTIONS "," inlib_FUNCTIONS_CSV )
    set( inlib_extract_FCFLAGS "-Mextract=lib:${inlib_NAME},reshape,${inlib_FUNCTIONS_CSV}" )
    set( inlib_inline_FCFLAGS "-Minline=lib:${inlib_NAME},reshape,${inlib_FUNCTIONS_CSV};-Minfo=inline" )

    # Add compile options to extract functions to inline
    target_compile_options( ${inlib_NAME} PRIVATE ${inlib_extract_FCFLAGS} )

    # Add compile options to ingest inlined functions to relevant source files
    set_source_files_properties( ${inlib_CONSUMERS} PROPERTIES COMPILE_OPTIONS "${inlib_inline_FCFLAGS}" )

endif()

add_library( ecrad::ecrad.${PREC} ALIAS ecrad.${PREC} )
install(
    FILES
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_aerosol.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_aerosol_optics.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_aerosol_optics_description.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_aerosol_optics_data.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_cloud.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_cloud_cover.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_config.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_flux.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_gas.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_gas_constants.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_interface.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_save.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_single_level.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/radiation_thermodynamics.mod"
    DESTINATION ${ecrad_${PREC}_INSTALL_INCLUDEDIR}
)

# Compile flag overwrites
if( CMAKE_Fortran_COMPILER_ID MATCHES "Intel" )
    set_source_files_properties( radiation_mcica_sw.F90 PROPERTIES COMPILE_OPTIONS "-vecabi=cmdtarget")
    set_source_files_properties( radiation_cloud_generator.F90 PROPERTIES COMPILE_OPTIONS "-vecabi=cmdtarget")
elseif( CMAKE_FORTRAN_COMPILER_ID MATCHES "PGI|NVHPC" )
    if( HAVE_GPU )
        set_source_files_properties(
            radiation_mcica_acc_lw.F90
            radiation_mcica_acc_sw.F90
            radiation_two_stream.F90
            radiation_lw_derivatives.F90
            PROPERTIES COMPILE_OPTIONS
            "-gpu=maxregcount:96"
        )
    endif()
endif()
