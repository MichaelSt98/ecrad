# (C) Copyright 2014- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

set( ifs_SOURCES
        ice_effective_radius.F90
        liquid_effective_radius.F90
        radiation_scheme.F90
        radiation_setup.F90
        yoerdu.F90
        yomrip.F90
        yoephy.F90
        yoecld.F90
        yoe_spectral_planck.F90
        cloud_overlap_decorr_len.F90
        yoerad.F90
        ifs_blocking.F90
        ${CMAKE_CURRENT_BINARY_DIR}/radintg_zrgp_mod.F90
)

macro( ecrad_ifs_process_fypp fypp_file )
    # If FYPP has been enabled, regenerate the F90 source files otherwise simply link
    # or copy commited versions
    if( HAVE_FYPP )
        add_custom_command(
            OUTPUT
                ${CMAKE_CURRENT_BINARY_DIR}/${fypp_file}.F90
            COMMAND
                ${FYPP} -m os -m field_config -M ${CMAKE_CURRENT_SOURCE_DIR}
                ${CMAKE_CURRENT_SOURCE_DIR}/${fypp_file}.fypp
                ${CMAKE_CURRENT_BINARY_DIR}/${fypp_file}.F90
            DEPENDS
                ${CMAKE_CURRENT_SOURCE_DIR}/${fypp_file}.fypp
                ${CMAKE_CURRENT_SOURCE_DIR}/radiation_fields_config.yaml
        )
    else()
        file( CREATE_LINK
            ${CMAKE_CURRENT_SOURCE_DIR}/${fypp_file}.F90
            ${CMAKE_CURRENT_BINARY_DIR}/${fypp_file}.F90
            SYMBOLIC COPY_ON_ERROR
        )
    endif()
endmacro()

ecrad_ifs_process_fypp( radintg_zrgp_mod )

if( HAVE_GPU )
    # The legacy GPU blocking helper also reads standalone driver settings.
    # Compile it with driver_lib, not the model-facing IFS library.
    list( REMOVE_ITEM ifs_SOURCES ifs_blocking.F90 )
endif()
ecrad_select_gpu_sources( ifs_SOURCES )

if( HAVE_CPU_RRTMG_COEXISTENCE )
    # Keep the CPU setup's science choices while sharing the existing public
    # TRADIATION type with the accelerator setup.
    set( cpu_setup "${CMAKE_CURRENT_BINARY_DIR}/radiation_setup_cpu.F90" )
    file( GENERATE OUTPUT "${cpu_setup}"
          CONTENT "#define ECRAD_CPU_COEXISTENCE 1\n#include \"${CMAKE_CURRENT_SOURCE_DIR}/radiation_setup.F90\"\n" )
    list( APPEND ifs_SOURCES "${cpu_setup}" )

    # These helpers also have CPU and GPU variants with the same external
    # names.  Keep the CPU signatures and algorithms under private names for
    # the CPU IFS entry point; do not redirect the existing GPU path.
    foreach( routine ice_effective_radius liquid_effective_radius cloud_overlap_decorr_len )
        string( TOUPPER "${routine}" upper_routine )
        set( cpu_helper "${CMAKE_CURRENT_BINARY_DIR}/${routine}_cpu.F90" )
        file( GENERATE OUTPUT "${cpu_helper}"
              CONTENT "#define ${upper_routine} ${upper_routine}_CPU\n#include \"${CMAKE_CURRENT_SOURCE_DIR}/${routine}.F90\"\n" )
        list( APPEND ifs_SOURCES "${cpu_helper}" )
    endforeach()

    set( cpu_scheme "${CMAKE_CURRENT_BINARY_DIR}/radiation_scheme_cpu.F90" )
    file( GENERATE OUTPUT "${cpu_scheme}" CONTENT
          "#define ECRAD_CPU_COEXISTENCE 1\n#define RADIATION_SCHEME RADIATION_SCHEME_CPU\n#define RADIATION_SETUP RADIATION_SETUP_CPU\n#define RADIATION_INTERFACE RADIATION_INTERFACE_CPU\n#define ICE_EFFECTIVE_RADIUS ICE_EFFECTIVE_RADIUS_CPU\n#define LIQUID_EFFECTIVE_RADIUS LIQUID_EFFECTIVE_RADIUS_CPU\n#define CLOUD_OVERLAP_DECORR_LEN CLOUD_OVERLAP_DECORR_LEN_CPU\n#include \"${CMAKE_CURRENT_SOURCE_DIR}/radiation_scheme.F90\"\n" )
    list( APPEND ifs_SOURCES "${cpu_scheme}" )

    # A host compilation of the GPU IFS source with the same control-flow
    # branches and helpers. Rename external symbols to coexist with the
    # original and bind the calculation to the host GPU radiation flow.
    set( gpu_scheme_source "${CMAKE_CURRENT_SOURCE_DIR}/radiation_scheme_gpu.F90" )
    set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${gpu_scheme_source}" )
    file( READ "${gpu_scheme_source}" gpu_host_scheme_text )
    set( gpu_default_acc "#if defined(_OPENACC) || defined(OMPGPU)\nLLACC = .TRUE.\n#else\nLLACC = .FALSE.\n#endif" )
    string( FIND "${gpu_host_scheme_text}" "${gpu_default_acc}" gpu_default_pos )
    if( gpu_default_pos LESS 0 )
        message( FATAL_ERROR "Unable to set GPU scheme host execution" )
    endif()
    string( REPLACE "${gpu_default_acc}" "LLACC = .FALSE." gpu_host_scheme_text "${gpu_host_scheme_text}" )
    foreach( directive "!$ACC" "!$acc" "!$OMP TARGET" "!$omp target" "!$OMP END TARGET" "!$omp end target" "!$OMP&" "!$omp&" )
        string( REPLACE "${directive}" "!${directive}" gpu_host_scheme_text "${gpu_host_scheme_text}" )
    endforeach()
    set( gpu_host_scheme "${CMAKE_CURRENT_BINARY_DIR}/radiation_scheme_gpu_host.F90" )
    file( GENERATE OUTPUT "${gpu_host_scheme}" CONTENT
          "#define RADIATION_SCHEME RADIATION_SCHEME_GPU_HOST\n#define RADIATION_INTERFACE RADIATION_INTERFACE_GPU_HOST\n#define SET_SINGLE_LEVEL_FIELDS SET_SINGLE_LEVEL_FIELDS_GPU_HOST\n#define SET_CLOUD_WATER_FIELDS SET_CLOUD_WATER_FIELDS_GPU_HOST\n#define COPY_SCALED_2D COPY_SCALED_2D_GPU_HOST\n${gpu_host_scheme_text}" )
    list( APPEND ifs_SOURCES "${gpu_host_scheme}" )

    # Host-only initialisation shares the GPU TRADIATION type and its science
    # choices but loads RRTMG coefficients without any device data operations.
    set( gpu_setup_source "${CMAKE_CURRENT_SOURCE_DIR}/radiation_setup_gpu.F90" )
    set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${gpu_setup_source}" )
    file( READ "${gpu_setup_source}" gpu_host_setup_text )
    string( FIND "${gpu_host_setup_text}" "TYPE :: TRADIATION" type_begin )
    string( FIND "${gpu_host_setup_text}" "END TYPE TCOMPO" type_end )
    if( type_begin LESS 0 OR type_end LESS type_begin )
        message( FATAL_ERROR "Unable to share the GPU radiation setup types" )
    endif()
    string( LENGTH "END TYPE TCOMPO" type_end_length )
    math( EXPR type_length "${type_end} - ${type_begin} + ${type_end_length}" )
    string( SUBSTRING "${gpu_host_setup_text}" ${type_begin} ${type_length} type_text )
    string( REPLACE "${type_text}" "! TRADIATION and TCOMPO are imported from RADIATION_SETUP."
                    gpu_host_setup_text "${gpu_host_setup_text}" )
    string( REPLACE "MODULE RADIATION_SETUP" "MODULE RADIATION_SETUP_GPU_HOST" gpu_host_setup_text "${gpu_host_setup_text}" )
    string( REPLACE "IMPLICIT NONE" "USE RADIATION_SETUP, ONLY : TRADIATION, TCOMPO\n\nIMPLICIT NONE"
                    gpu_host_setup_text "${gpu_host_setup_text}" )
    set( gpu_host_setup "${CMAKE_CURRENT_BINARY_DIR}/radiation_setup_gpu_host.F90" )
    file( GENERATE OUTPUT "${gpu_host_setup}" CONTENT
          "#define RADIATION_INTERFACE RADIATION_INTERFACE_GPU_HOST\n#define RADIATION_AEROSOL_OPTICS RADIATION_AEROSOL_OPTICS_GPU_HOST\n${gpu_host_setup_text}" )
    list( APPEND ifs_SOURCES "${gpu_host_setup}" )

    # Derive the dispatch interface from the maintained IFS interface so the
    # long argument list and optional-argument forwarding cannot drift apart.
    set( scheme_header "${PROJECT_SOURCE_DIR}/include/radiation_scheme.intfb.h" )
    set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${scheme_header}" )
    file( READ "${scheme_header}" scheme_interface )
    string( FIND "${scheme_interface}" " & (YRADIATION" args_begin )
    string( FIND "${scheme_interface}" "\nuse parkind1" declarations_begin )
    string( FIND "${scheme_interface}" "END SUBROUTINE RADIATION_SCHEME" declarations_end )
    if( args_begin LESS 0 OR declarations_begin LESS args_begin OR declarations_end LESS declarations_begin )
        message( FATAL_ERROR "Unable to extract RADIATION_SCHEME interface for dispatch" )
    endif()
    math( EXPR args_length "${declarations_begin} - ${args_begin}" )
    string( SUBSTRING "${scheme_interface}" ${args_begin} ${args_length} scheme_args )
    math( EXPR declarations_length "${declarations_end} - ${declarations_begin}" )
    string( SUBSTRING "${scheme_interface}" ${declarations_begin} ${declarations_length} scheme_declarations )
    string( REPLACE "TYPE(TRADIATION), INTENT(IN) :: YRADIATION"
                    "implicit none\nTYPE(TRADIATION), INTENT(INOUT), TARGET :: YRADIATION"
                    scheme_declarations "${scheme_declarations}" )
    string( REPLACE "(YRADIATION" "(LDEVICE, YRADIATION" dispatch_args "${scheme_args}" )
    string( REPLACE "(YRADIATION" "(LACC, YRADIATION" gpu_lacc_args "${scheme_args}" )
    set( dispatch_source "${CMAKE_CURRENT_BINARY_DIR}/radiation_scheme_dispatch.F90" )
    file( GENERATE OUTPUT "${dispatch_source}" CONTENT
"! Generated from radiation_scheme.intfb.h: the two backend entry points retain their ABI.
module radiation_scheme_dispatch_mod
  implicit none
  private
  public :: radiation_scheme_dispatch, radiation_scheme_gpu, radiation_scheme_gpu_lacc
contains
subroutine radiation_scheme_gpu &
${scheme_args}
${scheme_declarations}
#include \"radiation_scheme.intfb.h\"
  call radiation_scheme &
${scheme_args}
end subroutine radiation_scheme_gpu

! Both branches use the GPU algorithm and setup; the caller owns data
! residency and must synchronize host inputs before LACC=.false.
subroutine radiation_scheme_gpu_lacc &
${gpu_lacc_args}
${scheme_declarations}
  logical, intent(in) :: LACC
  interface
    subroutine radiation_scheme_gpu_host &
${scheme_args}
${scheme_declarations}
    end subroutine radiation_scheme_gpu_host
  end interface
  if (LACC) then
    call radiation_scheme_gpu &
${scheme_args}
  else
    call radiation_scheme_gpu_host &
${scheme_args}
  end if
end subroutine radiation_scheme_gpu_lacc

! LDEVICE selects native CPU (.false.) or the existing device implementation
! (.true.); device data must already be resident as for RADIATION_SCHEME.
subroutine radiation_scheme_dispatch &
${dispatch_args}
${scheme_declarations}
  logical, intent(in) :: LDEVICE
#include \"radiation_scheme_cpu.intfb.h\"
  if (LDEVICE) then
    call radiation_scheme_gpu &
${scheme_args}
  else
    call radiation_scheme_cpu &
${scheme_args}
  end if
end subroutine radiation_scheme_dispatch
end module radiation_scheme_dispatch_mod
" )
    list( APPEND ifs_SOURCES "${dispatch_source}" )
endif()

ecbuild_add_library(
    TARGET ifs.${PREC}
    TYPE OBJECT
    SOURCES ${ifs_SOURCES}
    PUBLIC_INCLUDES
        "$<BUILD_INTERFACE:${CMAKE_CURRENT_BINARY_DIR}/module_ifs>"
    PRIVATE_INCLUDES
        "${CMAKE_CURRENT_SOURCE_DIR}"
    PRIVATE_LIBS
        ecrad.${PREC}
        ecrad_base.${PREC}
        ecrad_utilities.${PREC}
    PUBLIC_LIBS
        $<${HAVE_NVTX}:${NVTX_TARGET}>
        $<${HAVE_ROCTX}:${ROCTX_LIBRARIES}>
)
set_target_properties( ifs.${PREC}
    PROPERTIES
        Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module_ifs"
)

if( HAVE_FIELD_API AND NOT HAVE_GPU )

    ecrad_ifs_process_fypp( radiation_scheme_layer_mod )

    ecbuild_add_library(
        TARGET ifs_field_api.${PREC}
        TYPE OBJECT
        SOURCES
            ${ifs_SOURCES}
            ${CMAKE_CURRENT_BINARY_DIR}/radiation_scheme_layer_mod.F90
        PUBLIC_DEFINITIONS
            HAVE_FIELD_API
        PUBLIC_INCLUDES
            "$<BUILD_INTERFACE:${CMAKE_CURRENT_BINARY_DIR}/module_ifs_field_api>"
        PRIVATE_LIBS
            ecrad.${PREC}
            ecrad_base.${PREC}
        PUBLIC_LIBS
            field_api_${PREC}
            $<${HAVE_OMP}:OpenMP::OpenMP_Fortran>
    )

    set_target_properties( ifs_field_api.${PREC}
        PROPERTIES
            Fortran_MODULE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/module_ifs_field_api"
    )

endif()
