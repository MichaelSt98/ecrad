# (C) Copyright 2014- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

set( ifsrrtm_SOURCES
        modify_wv_continuum.F90
        parrrtm.F90
        parsrtm.F90
        rrtm_utils.F90
        rrtm_cmbgb1.F90
        rrtm_cmbgb10.F90
        rrtm_cmbgb11.F90
        rrtm_cmbgb12.F90
        rrtm_cmbgb13.F90
        rrtm_cmbgb14.F90
        rrtm_cmbgb15.F90
        rrtm_cmbgb16.F90
        rrtm_cmbgb2.F90
        rrtm_cmbgb3.F90
        rrtm_cmbgb4.F90
        rrtm_cmbgb5.F90
        rrtm_cmbgb6.F90
        rrtm_cmbgb7.F90
        rrtm_cmbgb8.F90
        rrtm_cmbgb9.F90
        rrtm_gas_optical_depth.F90
        rrtm_init_140gp.F90
        rrtm_kgb1.F90
        rrtm_kgb10.F90
        rrtm_kgb11.F90
        rrtm_kgb12.F90
        rrtm_kgb13.F90
        rrtm_kgb14.F90
        rrtm_kgb15.F90
        rrtm_kgb16.F90
        rrtm_kgb2.F90
        rrtm_kgb3.F90
        rrtm_kgb4.F90
        rrtm_kgb5.F90
        rrtm_kgb6.F90
        rrtm_kgb7.F90
        rrtm_kgb8.F90
        rrtm_kgb9.F90
        rrtm_prepare_gases.F90
        rrtm_setcoef_140gp.F90
        rrtm_taumol1.F90
        rrtm_taumol10.F90
        rrtm_taumol11.F90
        rrtm_taumol12.F90
        rrtm_taumol13.F90
        rrtm_taumol14.F90
        rrtm_taumol15.F90
        rrtm_taumol16.F90
        rrtm_taumol2.F90
        rrtm_taumol3.F90
        rrtm_taumol4.F90
        rrtm_taumol5.F90
        rrtm_taumol6.F90
        rrtm_taumol7.F90
        rrtm_taumol8.F90
        rrtm_taumol9.F90
        srtm_cmbgb16.F90
        srtm_cmbgb17.F90
        srtm_cmbgb18.F90
        srtm_cmbgb19.F90
        srtm_cmbgb20.F90
        srtm_cmbgb21.F90
        srtm_cmbgb22.F90
        srtm_cmbgb23.F90
        srtm_cmbgb24.F90
        srtm_cmbgb25.F90
        srtm_cmbgb26.F90
        srtm_cmbgb27.F90
        srtm_cmbgb28.F90
        srtm_cmbgb29.F90
        srtm_gas_optical_depth.F90
        srtm_init.F90
        srtm_kgb16.F90
        srtm_kgb17.F90
        srtm_kgb18.F90
        srtm_kgb19.F90
        srtm_kgb20.F90
        srtm_kgb21.F90
        srtm_kgb22.F90
        srtm_kgb23.F90
        srtm_kgb24.F90
        srtm_kgb25.F90
        srtm_kgb26.F90
        srtm_kgb27.F90
        srtm_kgb28.F90
        srtm_kgb29.F90
        srtm_setcoef.F90
        srtm_taumol16.F90
        srtm_taumol17.F90
        srtm_taumol18.F90
        srtm_taumol19.F90
        srtm_taumol20.F90
        srtm_taumol21.F90
        srtm_taumol22.F90
        srtm_taumol23.F90
        srtm_taumol24.F90
        srtm_taumol25.F90
        srtm_taumol26.F90
        srtm_taumol27.F90
        srtm_taumol28.F90
        srtm_taumol29.F90
        surdi.F90
        surrtab.F90
        surrtftr.F90
        surrtpk.F90
        surrtrf.F90
        susrtm.F90
        yoerdi.F90
        yoerrta1.F90
        yoerrta10.F90
        yoerrta11.F90
        yoerrta12.F90
        yoerrta13.F90
        yoerrta14.F90
        yoerrta15.F90
        yoerrta16.F90
        yoerrta2.F90
        yoerrta3.F90
        yoerrta4.F90
        yoerrta5.F90
        yoerrta6.F90
        yoerrta7.F90
        yoerrta8.F90
        yoerrta9.F90
        yoerrtab.F90
        yoerrtbg2.F90
        yoerrtftr.F90
        yoerrtm.F90
        yoerrto1.F90
        yoerrto10.F90
        yoerrto11.F90
        yoerrto12.F90
        yoerrto13.F90
        yoerrto14.F90
        yoerrto15.F90
        yoerrto16.F90
        yoerrto2.F90
        yoerrto3.F90
        yoerrto4.F90
        yoerrto5.F90
        yoerrto6.F90
        yoerrto7.F90
        yoerrto8.F90
        yoerrto9.F90
        yoerrtrf.F90
        yoerrtrwt.F90
        yoerrtwn.F90
        yoesrta16.F90
        yoesrta17.F90
        yoesrta18.F90
        yoesrta19.F90
        yoesrta20.F90
        yoesrta21.F90
        yoesrta22.F90
        yoesrta23.F90
        yoesrta24.F90
        yoesrta25.F90
        yoesrta26.F90
        yoesrta27.F90
        yoesrta28.F90
        yoesrta29.F90
        yoesrtab.F90
        yoesrtaer.F90
        yoesrtm.F90
        yoesrtwn.F90
        yoesw.F90
)

set( ifsrrtm_HEADERS
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol1.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol2.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol3.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol4.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol5.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol6.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol7.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol8.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol9.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol10.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol11.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol12.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol13.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol14.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol15.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_taumol16.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol16.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol17.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol18.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol19.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol20.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol21.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol22.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol23.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol24.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol25.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol26.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol27.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol28.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_taumol29.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_setcoef_140gp.intfb.h
        ${PROJECT_SOURCE_DIR}/include/rrtm_init_140gp.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_setcoef.intfb.h
        ${PROJECT_SOURCE_DIR}/include/surdi.intfb.h
        ${PROJECT_SOURCE_DIR}/include/surrtab.intfb.h
        ${PROJECT_SOURCE_DIR}/include/surrtpk.intfb.h
        ${PROJECT_SOURCE_DIR}/include/surrtrf.intfb.h
        ${PROJECT_SOURCE_DIR}/include/srtm_init.intfb.h
)

if( HAVE_CPU_RRTMG_COEXISTENCE )
    # Compile the CPU versions of the routines replaced by accelerator sources
    # under private names.  Both versions share the main-layout coefficient
    # modules, but their intermediate arrays and interfaces are not the same.
    # The CPU radiation flow calls these private names through its adapter.
    set( cpu_rrtmg_sources "" )
    set( cpu_rrtmg_names "" )
    foreach( source IN LISTS ifsrrtm_SOURCES )
        string( REGEX REPLACE "\\.F90$" "_gpu.F90" gpu_source "${source}" )
        if( EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${gpu_source}" )
            get_filename_component( routine "${source}" NAME_WE )
            list( APPEND cpu_rrtmg_names "${routine}" )
            list( APPEND cpu_rrtmg_sources "${source}" )
        endif()
    endforeach()

    set( cpu_rename_header "${CMAKE_CURRENT_BINARY_DIR}/cpu_rrtmg_names.h" )
    set( cpu_rename_text "! CPU-only private RRTMG names\n#undef OMPGPU\n#undef ACCGPU\n" )
    foreach( routine IN LISTS cpu_rrtmg_names )
        string( TOUPPER "${routine}" upper_routine )
        string( APPEND cpu_rename_text
                "#define ${upper_routine} ${upper_routine}_CPU\n#define ${routine} ${routine}_cpu\n" )
    endforeach()
    file( GENERATE OUTPUT "${cpu_rename_header}" CONTENT "${cpu_rename_text}" )
    set( cpu_wrappers "" )
    foreach( source IN LISTS cpu_rrtmg_sources )
        get_filename_component( routine "${source}" NAME_WE )
        set( wrapper "${CMAKE_CURRENT_BINARY_DIR}/${routine}_cpu.F90" )
        file( GENERATE OUTPUT "${wrapper}"
              CONTENT "#include \"${cpu_rename_header}\"\n#include \"${CMAKE_CURRENT_SOURCE_DIR}/${source}\"\n" )
        list( APPEND cpu_wrappers "${wrapper}" )
    endforeach()

    ecbuild_add_library(
        TARGET ifsrrtm_cpu.${PREC}
        TYPE OBJECT
        SOURCES ${cpu_wrappers}
        PRIVATE_INCLUDES "${PROJECT_SOURCE_DIR}/include" "${CMAKE_Fortran_MODULE_DIRECTORY}"
        PRIVATE_LIBS ecrad_base.${PREC} ecrad_utilities.${PREC} ecrad_ifsaux.${PREC}
    )

    # Kept temporarily while the remaining generated radiation flow is removed.
    # All RRTMG kernels and initialization now use their shared sources.
    if( FALSE )
    # Compile the accelerator algorithms a second time for host execution.
    # Keep the accelerator preprocessor choices and table layouts, but make
    # all accelerator directives comments in these generated sources. The
    # coefficient modules remain shared with the device implementation.
    set( gpu_host_init_sources "" )
    foreach( source IN LISTS ifsrrtm_SOURCES )
        if( source MATCHES "^(rrtm_cmbgb[0-9]+|srtm_cmbgb[0-9]+|rrtm_init_140gp|srtm_init)\\.F90$" )
            get_filename_component( routine "${source}" NAME_WE )
            list( APPEND cpu_rrtmg_names "${routine}" )
            list( APPEND gpu_host_init_sources "${source}" )
        endif()
    endforeach()
    set( gpu_host_names "${CMAKE_CURRENT_BINARY_DIR}/gpu_host_rrtmg_names.h" )
    set( gpu_host_rename_text "! Private host copies of GPU RRTMG kernels\n" )
    foreach( routine IN LISTS cpu_rrtmg_names )
        if( routine STREQUAL "srtm_setcoef" OR routine STREQUAL "rrtm_setcoef_140gp"
            OR routine STREQUAL "rrtm_prepare_gases" OR routine STREQUAL "rrtm_taumol1"
            OR routine STREQUAL "rrtm_taumol2" OR routine STREQUAL "rrtm_taumol3"
            OR routine STREQUAL "rrtm_taumol4" OR routine STREQUAL "rrtm_taumol5"
            OR routine STREQUAL "rrtm_taumol6" OR routine STREQUAL "rrtm_taumol7"
            OR routine STREQUAL "rrtm_taumol8" OR routine STREQUAL "rrtm_taumol9"
            OR routine STREQUAL "rrtm_taumol10" OR routine STREQUAL "rrtm_taumol11"
            OR routine STREQUAL "rrtm_taumol12" OR routine STREQUAL "rrtm_taumol13"
            OR routine STREQUAL "rrtm_taumol14" OR routine STREQUAL "rrtm_taumol15"
            OR routine STREQUAL "rrtm_taumol16" OR routine STREQUAL "rrtm_gas_optical_depth"
            OR routine STREQUAL "srtm_taumol16" OR routine STREQUAL "srtm_taumol17"
            OR routine STREQUAL "srtm_taumol18" OR routine STREQUAL "srtm_taumol19"
            OR routine STREQUAL "srtm_taumol20" OR routine STREQUAL "srtm_taumol21"
            OR routine STREQUAL "srtm_taumol22" OR routine STREQUAL "srtm_taumol23"
            OR routine STREQUAL "srtm_taumol24" OR routine STREQUAL "srtm_taumol25"
            OR routine STREQUAL "srtm_taumol26" OR routine STREQUAL "srtm_taumol27"
            OR routine STREQUAL "srtm_taumol28" OR routine STREQUAL "srtm_taumol29"
            OR routine STREQUAL "srtm_gas_optical_depth" )
            continue()
        endif()
        string( TOUPPER "${routine}" upper_routine )
        string( APPEND gpu_host_rename_text
                "#define ${upper_routine} ${upper_routine}_GPU_HOST\n#define ${routine} ${routine}_gpu_host\n" )
    endforeach()
    # Host-only setup loads exactly the same coefficient tables without
    # initializing a device; a device setup can still be performed separately.
    set( gpu_host_sources "" )
    foreach( source IN LISTS gpu_host_init_sources )
        get_filename_component( routine "${source}" NAME_WE )
        set( source_path "${CMAKE_CURRENT_SOURCE_DIR}/${source}" )
        set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source_path}" )
        file( READ "${source_path}" source_text )
        foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
            string( REPLACE "${directive}" "!${directive}" source_text "${source_text}" )
        endforeach()
        if( source STREQUAL "srtm_init.F90" )
            string( FIND "${source_text}" "CALL SUSRTM(LLACC)\n" setup_pos )
            if( setup_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave table setup" )
            endif()
            string( REPLACE "CALL SUSRTM(LLACC)\n" "CALL SUSRTM(LACC=.FALSE.)\n" source_text "${source_text}" )
        endif()
        set( host_source "${CMAKE_CURRENT_BINARY_DIR}/${routine}_gpu_host.F90" )
        file( GENERATE OUTPUT "${host_source}" CONTENT "#include \"${gpu_host_names}\"\n${source_text}" )
        list( APPEND gpu_host_sources "${host_source}" )
    endforeach()
    file( GENERATE OUTPUT "${gpu_host_names}" CONTENT "${gpu_host_rename_text}" )
    foreach( source IN LISTS cpu_rrtmg_sources )
        if( source STREQUAL "srtm_setcoef.F90" OR source STREQUAL "rrtm_setcoef_140gp.F90"
            OR source STREQUAL "rrtm_prepare_gases.F90" OR source STREQUAL "rrtm_taumol1.F90"
            OR source STREQUAL "rrtm_taumol2.F90" OR source STREQUAL "rrtm_taumol3.F90"
            OR source STREQUAL "rrtm_taumol4.F90" OR source STREQUAL "rrtm_taumol5.F90"
            OR source STREQUAL "rrtm_taumol6.F90" OR source STREQUAL "rrtm_taumol7.F90"
            OR source STREQUAL "rrtm_taumol8.F90" OR source STREQUAL "rrtm_taumol9.F90"
            OR source STREQUAL "rrtm_taumol10.F90" OR source STREQUAL "rrtm_taumol11.F90"
            OR source STREQUAL "rrtm_taumol12.F90" OR source STREQUAL "rrtm_taumol13.F90"
            OR source STREQUAL "rrtm_taumol14.F90" OR source STREQUAL "rrtm_taumol15.F90"
            OR source STREQUAL "rrtm_taumol16.F90" OR source STREQUAL "rrtm_gas_optical_depth.F90"
            OR source STREQUAL "srtm_taumol16.F90" OR source STREQUAL "srtm_taumol17.F90"
            OR source STREQUAL "srtm_taumol18.F90" OR source STREQUAL "srtm_taumol19.F90"
            OR source STREQUAL "srtm_taumol20.F90" OR source STREQUAL "srtm_taumol21.F90"
            OR source STREQUAL "srtm_taumol22.F90" OR source STREQUAL "srtm_taumol23.F90"
            OR source STREQUAL "srtm_taumol24.F90" OR source STREQUAL "srtm_taumol25.F90"
            OR source STREQUAL "srtm_taumol26.F90" OR source STREQUAL "srtm_taumol27.F90"
            OR source STREQUAL "srtm_taumol28.F90" OR source STREQUAL "srtm_taumol29.F90"
            OR source STREQUAL "srtm_gas_optical_depth.F90" )
            continue()
        endif()
        string( REGEX REPLACE "\\.F90$" "_gpu.F90" gpu_source "${source}" )
        get_filename_component( routine "${source}" NAME_WE )
        set( source_path "${CMAKE_CURRENT_SOURCE_DIR}/${gpu_source}" )
        set_property( DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${source_path}" )
        file( READ "${source_path}" source_text )
        foreach( directive "!$ACC" "!$acc" "!$OMP" "!$omp" )
            string( REPLACE "${directive}" "!${directive}" source_text "${source_text}" )
        endforeach()
        if( source STREQUAL "srtm_gas_optical_depth.F90" )
            set( host_sw16 "&   laytrop_min, laytrop_max)" )
            string( FIND "${source_text}" "${host_sw16}" host_sw16_pos )
            if( host_sw16_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 16" )
            endif()
            string( REPLACE "${host_sw16}" "&   laytrop_min, laytrop_max, lacc=.false.)" source_text "${source_text}" )
            set( host_sw17 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 18)" )
            string( FIND "${source_text}" "${host_sw17}" host_sw17_pos )
            if( host_sw17_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 17" )
            endif()
            string( REPLACE "${host_sw17}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 18)"
                    source_text "${source_text}" )
            set( host_sw18 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 19)" )
            string( FIND "${source_text}" "${host_sw18}" host_sw18_pos )
            if( host_sw18_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 18" )
            endif()
            string( REPLACE "${host_sw18}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 19)"
                    source_text "${source_text}" )
            set( host_sw19 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 20)" )
            string( FIND "${source_text}" "${host_sw19}" host_sw19_pos )
            if( host_sw19_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 19" )
            endif()
            string( REPLACE "${host_sw19}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 20)"
                    source_text "${source_text}" )
            set( host_sw20 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 21)" )
            string( FIND "${source_text}" "${host_sw20}" host_sw20_pos )
            if( host_sw20_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 20" )
            endif()
            string( REPLACE "${host_sw20}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 21)"
                    source_text "${source_text}" )
            set( host_sw21 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 22)" )
            string( FIND "${source_text}" "${host_sw21}" host_sw21_pos )
            if( host_sw21_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 21" )
            endif()
            string( REPLACE "${host_sw21}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 22)"
                    source_text "${source_text}" )
            set( host_sw22 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 23)" )
            string( FIND "${source_text}" "${host_sw22}" host_sw22_pos )
            if( host_sw22_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 22" )
            endif()
            string( REPLACE "${host_sw22}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 23)"
                    source_text "${source_text}" )
            set( host_sw23 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 24)" )
            string( FIND "${source_text}" "${host_sw23}" host_sw23_pos )
            if( host_sw23_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 23" )
            endif()
            string( REPLACE "${host_sw23}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 24)"
                    source_text "${source_text}" )
            set( host_sw24 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 25)" )
            string( FIND "${source_text}" "${host_sw24}" host_sw24_pos )
            if( host_sw24_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 24" )
            endif()
            string( REPLACE "${host_sw24}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 25)"
                    source_text "${source_text}" )
            set( host_sw25 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 26)" )
            string( FIND "${source_text}" "${host_sw25}" host_sw25_pos )
            if( host_sw25_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 25" )
            endif()
            string( REPLACE "${host_sw25}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 26)"
                    source_text "${source_text}" )
            set( host_sw26 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 27)" )
            string( FIND "${source_text}" "${host_sw26}" host_sw26_pos )
            if( host_sw26_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 26" )
            endif()
            string( REPLACE "${host_sw26}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 27)"
                    source_text "${source_text}" )
            set( host_sw27 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 28)" )
            string( FIND "${source_text}" "${host_sw27}" host_sw27_pos )
            if( host_sw27_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 27" )
            endif()
            string( REPLACE "${host_sw27}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 28)"
                    source_text "${source_text}" )
            set( host_sw28 "laytrop_max=laytrop_max)\n\n    ELSEIF (JB == 29)" )
            string( FIND "${source_text}" "${host_sw28}" host_sw28_pos )
            if( host_sw28_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 28" )
            endif()
            string( REPLACE "${host_sw28}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ELSEIF (JB == 29)"
                    source_text "${source_text}" )
            set( host_sw29 "laytrop_max=laytrop_max)\n\n    ENDIF" )
            string( FIND "${source_text}" "${host_sw29}" host_sw29_pos )
            if( host_sw29_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host shortwave band 29" )
            endif()
            string( REPLACE "${host_sw29}" "laytrop_max=laytrop_max, lacc=.false.)\n\n    ENDIF"
                    source_text "${source_text}" )
        endif()
        if( source STREQUAL "rrtm_gas_optical_depth.F90" )
            set( host_band1 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL2" )
            string( FIND "${source_text}" "${host_band1}" host_band1_pos )
            if( host_band1_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 1" )
            endif()
            string( REPLACE "${host_band1}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL2"
                    source_text "${source_text}" )
            set( host_band2 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL3" )
            string( FIND "${source_text}" "${host_band2}" host_band2_pos )
            if( host_band2_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 2" )
            endif()
            string( REPLACE "${host_band2}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL3"
                    source_text "${source_text}" )
            set( host_band3 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL4" )
            string( FIND "${source_text}" "${host_band3}" host_band3_pos )
            if( host_band3_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 3" )
            endif()
            string( REPLACE "${host_band3}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL4"
                    source_text "${source_text}" )
            set( host_band4 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL5" )
            string( FIND "${source_text}" "${host_band4}" host_band4_pos )
            if( host_band4_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 4" )
            endif()
            string( REPLACE "${host_band4}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL5"
                    source_text "${source_text}" )
            set( host_band5 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL6" )
            string( FIND "${source_text}" "${host_band5}" host_band5_pos )
            if( host_band5_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 5" )
            endif()
            string( REPLACE "${host_band5}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL6"
                    source_text "${source_text}" )
            set( host_band6 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL7" )
            string( FIND "${source_text}" "${host_band6}" host_band6_pos )
            if( host_band6_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 6" )
            endif()
            string( REPLACE "${host_band6}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL7"
                    source_text "${source_text}" )
            set( host_band7 "& laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL8" )
            string( FIND "${source_text}" "${host_band7}" host_band7_pos )
            if( host_band7_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 7" )
            endif()
            string( REPLACE "${host_band7}" "& laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL8"
                    source_text "${source_text}" )
            set( host_band8 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL9" )
            string( FIND "${source_text}" "${host_band8}" host_band8_pos )
            if( host_band8_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 8" )
            endif()
            string( REPLACE "${host_band8}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL9"
                    source_text "${source_text}" )
            set( host_band9 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL10" )
            string( FIND "${source_text}" "${host_band9}" host_band9_pos )
            if( host_band9_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 9" )
            endif()
            string( REPLACE "${host_band9}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL10"
                    source_text "${source_text}" )
            set( host_band10 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL11" )
            string( FIND "${source_text}" "${host_band10}" host_band10_pos )
            if( host_band10_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 10" )
            endif()
            string( REPLACE "${host_band10}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL11"
                    source_text "${source_text}" )
            set( host_band11 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL12" )
            string( FIND "${source_text}" "${host_band11}" host_band11_pos )
            if( host_band11_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 11" )
            endif()
            string( REPLACE "${host_band11}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL12"
                    source_text "${source_text}" )
            set( host_band12 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL13" )
            string( FIND "${source_text}" "${host_band12}" host_band12_pos )
            if( host_band12_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 12" )
            endif()
            string( REPLACE "${host_band12}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL13"
                    source_text "${source_text}" )
            set( host_band13 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL14" )
            string( FIND "${source_text}" "${host_band13}" host_band13_pos )
            if( host_band13_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 13" )
            endif()
            string( REPLACE "${host_band13}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL14"
                    source_text "${source_text}" )
            set( host_band14 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL15" )
            string( FIND "${source_text}" "${host_band14}" host_band14_pos )
            if( host_band14_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 14" )
            endif()
            string( REPLACE "${host_band14}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL15"
                    source_text "${source_text}" )
            set( host_band15 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\nCALL RRTM_TAUMOL16" )
            string( FIND "${source_text}" "${host_band15}" host_band15_pos )
            if( host_band15_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 15" )
            endif()
            string( REPLACE "${host_band15}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\nCALL RRTM_TAUMOL16"
                    source_text "${source_text}" )
            set( host_band16 "laytrop_min=laytrop_min,laytrop_max=laytrop_max)\n\n!TO CHECK TOTAL OD" )
            string( FIND "${source_text}" "${host_band16}" host_band16_pos )
            if( host_band16_pos LESS 0 )
                message( FATAL_ERROR "Unable to select host longwave band 16" )
            endif()
            string( REPLACE "${host_band16}" "laytrop_min=laytrop_min,laytrop_max=laytrop_max,lacc=.false.)\n\n!TO CHECK TOTAL OD"
                    source_text "${source_text}" )
        endif()
        # Until the gas kernels take lacc, their generated host variants
        # explicitly select the shared host reduction helper.
        foreach( trop LAYTROP K_LAYTROP KLAYTROP )
            foreach( local_name llaytrop laytrop )
                set( old_call "CALL COMPUTE_LAYTROP_MIN_MAX(KIDIA, KFDIA, ${trop}, ${local_name}_min, ${local_name}_max)" )
                set( new_call "CALL COMPUTE_LAYTROP_MIN_MAX(KIDIA, KFDIA, ${trop}, ${local_name}_min, ${local_name}_max, lacc=.false.)" )
                string( REPLACE "${old_call}" "${new_call}" source_text "${source_text}" )
            endforeach()
        endforeach()
        set( host_source "${CMAKE_CURRENT_BINARY_DIR}/${routine}_gpu_host.F90" )
        file( GENERATE OUTPUT "${host_source}" CONTENT "#include \"${gpu_host_names}\"\n${source_text}" )
        list( APPEND gpu_host_sources "${host_source}" )
    endforeach()
    ecbuild_add_library(
        TARGET ifsrrtm_gpu_host.${PREC}
        TYPE OBJECT
        SOURCES ${gpu_host_sources}
        PRIVATE_INCLUDES "${PROJECT_SOURCE_DIR}/include" "${CMAKE_Fortran_MODULE_DIRECTORY}"
        PRIVATE_LIBS ecrad_base.${PREC} ecrad_utilities.${PREC} ecrad_ifsaux.${PREC}
                    $<${HAVE_ACC}:OpenACC::OpenACC_Fortran>
        PRIVATE_DEFINITIONS ${GPU_OFFLOAD}GPU
    )
    endif()
endif()

ecrad_select_gpu_sources( ifsrrtm_SOURCES )

ecbuild_add_library(
    TARGET ifsrrtm.${PREC}
    TYPE OBJECT
    SOURCES
        ${ifsrrtm_SOURCES}
    PUBLIC_INCLUDES
        "$<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/include>"
        "$<BUILD_INTERFACE:${CMAKE_Fortran_MODULE_DIRECTORY}>"
        "$<INSTALL_INTERFACE:${ecrad_${PREC}_INSTALL_INCLUDEDIR}>"
    PRIVATE_LIBS
        ecrad_base.${PREC}
        ecrad_utilities.${PREC}
        ecrad_ifsaux.${PREC}
    PUBLIC_LIBS
        $<${HAVE_ACC}:OpenACC::OpenACC_Fortran>
        $<${HAVE_ROCTX}:${ROCTX_LIBRARIES}>
    PRIVATE_DEFINITIONS ${GPU_OFFLOAD}GPU
)

if( HAVE_CPU_RRTMG_COEXISTENCE )
    # Register the module-producing target as a link dependency so CMake's
    # Fortran dependency scanner orders the CPU objects correctly in clean,
    # parallel builds as well as incremental ones.
    target_link_libraries( ifsrrtm_cpu.${PREC} PRIVATE ifsrrtm.${PREC} )
endif()

# To ensure device code is generated and all link time dependencies are
# available with OpenMP target offloading, force the `-mp=gpu` flag for NVHPC
if( HAVE_GPU AND HAVE_OMP AND GPU_OFFLOAD STREQUAL "OMP" )
    target_link_libraries( ifsrrtm.${PREC} PUBLIC OpenMP::OpenMP_Fortran )
    if( CMAKE_Fortran_COMPILER_ID MATCHES "NVHPC" )
        target_compile_options( ifsrrtm.${PREC} PRIVATE "-mp=gpu" )
        target_link_options( ifsrrtm.${PREC} PRIVATE "-mp=gpu" )
    endif()
endif()

install(
    FILES
        ${ifsrrtm_HEADERS}
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoerrtm.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoerdi.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoesrtab.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoesrtaer.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoesrtm.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoesrtwn.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoesw.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoerrtab.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoerrtwn.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoerrtftr.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/yoerrtm.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/parrrtm.mod"
        "${CMAKE_Fortran_MODULE_DIRECTORY}/parsrtm.mod"
    DESTINATION ${ecrad_${PREC}_INSTALL_INCLUDEDIR}
)
install( TARGETS ifsrrtm.${PREC} EXPORT ecrad-targets )
