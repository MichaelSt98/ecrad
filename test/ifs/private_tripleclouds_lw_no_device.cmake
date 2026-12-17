if( NOT DEFINED TEST_EXEC OR NOT DEFINED OUT_PREFIX OR "${OUT_PREFIX}" STREQUAL "" )
    message( FATAL_ERROR "TEST_EXEC and OUT_PREFIX are required" )
endif()
# Preserve the unmodified streams even if a subsequent assertion fails.
# Force launch tracing rather than relying on the caller's environment.
execute_process( COMMAND "${CMAKE_COMMAND}" -E env NVCOMPILER_ACC_NOTIFY=1 "${TEST_EXEC}"
    RESULT_VARIABLE result OUTPUT_FILE "${OUT_PREFIX}.stdout" ERROR_FILE "${OUT_PREFIX}.stderr" )
file( WRITE "${OUT_PREFIX}.status" "${result}\n" )
file( READ "${OUT_PREFIX}.stdout" out )
file( READ "${OUT_PREFIX}.stderr" err )
string( TOLOWER "${out}\n${err}" lower_log )
if( lower_log MATCHES "launch[ \t]+cuda[ \t]+kernel" )
    message( FATAL_ERROR "Unexpected CUDA kernel launch; raw diagnostics: ${OUT_PREFIX}.*" )
endif()
if( NOT "${result}" MATCHES "^[0-9]+$" OR "${result}" STREQUAL "0" OR
    NOT "${out}\n${err}" MATCHES "device execution required" )
    message( FATAL_ERROR "Device execution was not rejected as expected: ${result}; raw diagnostics: ${OUT_PREFIX}.*" )
endif()
message( STATUS "Expected device rejection with no CUDA kernel launches; raw diagnostics: ${OUT_PREFIX}.*" )
