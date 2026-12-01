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

if( HAVE_GPU )
    # Keep the legacy external entry ABI while forwarding to the shared
    # per-call accelerator implementation. Derive argument declarations from
    # the maintained interface, including optional-argument forwarding.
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
    string( REPLACE "(YRADIATION" "(LACC, YRADIATION" gpu_lacc_args "${scheme_args}" )
    string( REPLACE "(YRADIATION" "(.true., YRADIATION" gpu_device_args "${scheme_args}" )
    set( legacy_scheme "${CMAKE_CURRENT_BINARY_DIR}/radiation_scheme_legacy_gpu.F90" )
    file( GENERATE OUTPUT "${legacy_scheme}" CONTENT
"subroutine radiation_scheme &
${scheme_args}
${scheme_declarations}
  interface
    subroutine radiation_scheme_gpu_runtime &
${gpu_lacc_args}
${scheme_declarations}
      logical, intent(in) :: LACC
    end subroutine radiation_scheme_gpu_runtime
  end interface
  call radiation_scheme_gpu_runtime &
${gpu_device_args}
end subroutine radiation_scheme
" )
    list( APPEND ifs_SOURCES "${legacy_scheme}" )
endif()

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

    string( REPLACE "(YRADIATION" "(LDEVICE, YRADIATION" dispatch_args "${scheme_args}" )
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

! Both modes use the same GPU algorithm; the caller owns data residency.
subroutine radiation_scheme_gpu_lacc &
${gpu_lacc_args}
${scheme_declarations}
  logical, intent(in) :: LACC
  interface
    subroutine radiation_scheme_gpu_runtime &
${gpu_lacc_args}
${scheme_declarations}
      logical, intent(in) :: LACC
    end subroutine radiation_scheme_gpu_runtime
  end interface
  call radiation_scheme_gpu_runtime &
${gpu_lacc_args}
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
