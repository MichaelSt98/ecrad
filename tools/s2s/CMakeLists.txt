# Build-time S2S generation gates (M5, ECRAD_GPU_PORTING.md section 3).
#
# Owns the generated-source products of the scoped S2S tooling:
#  - the flattened mcica g-point wrappers (flatten_wrapper.py, Loki),
#    written as <name>.F90,
#  - the OpenMP-GPU variants of the unified dual-backend sources
#    (generate_omp_variant.py, stdlib-only), written as <name>.F90.omp.
#
# The products are written to <build>/s2s/ and must equal the committed
# sources byte for byte (generated-vs-committed agreement) -- nothing
# generated is compiled until the hand twins are retired.  The ctest
# ecrad_s2s_generation_determinism regenerates independently into a
# scratch directory and compares against these products: the "two builds
# produce identical generated Fortran" reproducibility gate at tool
# level.
#
# A Loki-capable Python is needed.  It is derived from the found Loki
# package (the imported loki-transform.py target of the package lives in
# the virtual environment's bin directory, next to its python), or given
# directly with -DLOKI_PYTHON=<path>.

set( S2S_GENERATED_DIR "${CMAKE_BINARY_DIR}/s2s" )
set( S2S_UNITS
     radiation_mcica_gpoint_lw
     radiation_mcica_gpoint_sw )

# ---------------------------------------------------------------------------
# Resolve and verify a Loki-capable Python
# ---------------------------------------------------------------------------

if( NOT LOKI_PYTHON )
    if( TARGET loki-transform.py )
        get_target_property( _s2s_loki_script loki-transform.py IMPORTED_LOCATION )
        if( _s2s_loki_script )
            get_filename_component( _s2s_loki_bin "${_s2s_loki_script}" DIRECTORY )
            find_program( _s2s_loki_python NAMES python3 python
                          HINTS "${_s2s_loki_bin}" NO_DEFAULT_PATH )
            if( _s2s_loki_python )
                set( LOKI_PYTHON "${_s2s_loki_python}" )
            endif()
        endif()
    endif()
endif()

if( LOKI_PYTHON )
    execute_process(
        COMMAND "${LOKI_PYTHON}" -c "import loki"
        RESULT_VARIABLE _s2s_loki_import
        OUTPUT_QUIET ERROR_QUIET )
    if( NOT _s2s_loki_import EQUAL 0 )
        message( STATUS "S2S: ${LOKI_PYTHON} cannot import the Loki package "
                        "- S2S generation target disabled" )
        set( LOKI_PYTHON "" )
    endif()
else()
    message( STATUS "S2S: no Loki-capable Python found (set LOKI_PYTHON or "
                    "point loki_ROOT at a configured Loki package) "
                    "- S2S generation target disabled" )
endif()

if( NOT LOKI_PYTHON )
    return()
endif()

set( LOKI_PYTHON "${LOKI_PYTHON}" CACHE FILEPATH
     "Python interpreter with the Loki package available" )
message( STATUS "S2S: Loki-capable Python: ${LOKI_PYTHON}" )

# ---------------------------------------------------------------------------
# Generation products
# ---------------------------------------------------------------------------

set( _s2s_flatten_cmd )
list( APPEND _s2s_flatten_cmd
      "${LOKI_PYTHON}" "${CMAKE_CURRENT_SOURCE_DIR}/flatten_wrapper.py"
      generate
      "${CMAKE_SOURCE_DIR}/radiation/radiation_mcica_gpoint_lw.F90"
      "${CMAKE_SOURCE_DIR}/radiation/radiation_mcica_gpoint_sw.F90"
      --outdir "${S2S_GENERATED_DIR}" )

add_custom_target( ecrad_s2s_generate
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${S2S_GENERATED_DIR}"
    COMMAND ${_s2s_flatten_cmd}
    COMMAND "${LOKI_PYTHON}"
            "${CMAKE_CURRENT_SOURCE_DIR}/generate_omp_variant.py" --check
            "${CMAKE_SOURCE_DIR}/radiation/radiation_mcica_gpoint_lw.F90"
            "${S2S_GENERATED_DIR}/radiation_mcica_gpoint_lw.F90.gencheck"
    COMMAND "${LOKI_PYTHON}"
            "${CMAKE_CURRENT_SOURCE_DIR}/generate_omp_variant.py" --check
            "${CMAKE_SOURCE_DIR}/radiation/radiation_mcica_gpoint_sw.F90"
            "${S2S_GENERATED_DIR}/radiation_mcica_gpoint_sw.F90.gencheck"
    COMMAND "${LOKI_PYTHON}"
            "${CMAKE_CURRENT_SOURCE_DIR}/generate_omp_variant.py" --resolve
            "${CMAKE_SOURCE_DIR}/radiation/radiation_mcica_gpoint_lw.F90"
            "${S2S_GENERATED_DIR}/radiation_mcica_gpoint_lw.F90.omp"
    COMMAND "${LOKI_PYTHON}"
            "${CMAKE_CURRENT_SOURCE_DIR}/generate_omp_variant.py" --resolve
            "${CMAKE_SOURCE_DIR}/radiation/radiation_mcica_gpoint_sw.F90"
            "${S2S_GENERATED_DIR}/radiation_mcica_gpoint_sw.F90.omp"
    VERBATIM
    SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/README.md"
            "${CMAKE_CURRENT_SOURCE_DIR}/omp_variant_config.py"
            "${CMAKE_CURRENT_SOURCE_DIR}/flatten_wrapper.py"
            "${CMAKE_CURRENT_SOURCE_DIR}/generate_omp_variant.py"
            "${CMAKE_CURRENT_SOURCE_DIR}/translate_directives.py"
)

# Determinism + agreement: regenerate independently and compare against
# both the committed sources and the build's products.
ecbuild_add_test(
    TARGET ecrad_s2s_generation_determinism
    COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/../../test/common/run_s2s_generation_check.sh"
    ARGS "${LOKI_PYTHON}" "${CMAKE_SOURCE_DIR}" "${S2S_GENERATED_DIR}"
    DEPENDS ecrad_s2s_generate
)
