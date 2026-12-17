# Require both a failing process and the expected mismatch diagnostic. A crash
# or a different earlier abort must not count as a successful contract test.
execute_process( COMMAND "${PROGRAM}" "${MODE}"
    RESULT_VARIABLE result OUTPUT_VARIABLE out ERROR_VARIABLE err )
if( NOT "${result}" MATCHES "^[0-9]+$" OR "${result}" STREQUAL "0" )
    message( FATAL_ERROR "${MODE}: expected a normal nonzero exit, got ${result}" )
endif()
if( MODE MATCHES "units$" )
    set( expected "H2O is not in the required units" )
else()
    set( expected "H2O +scaling of" )
endif()
if( NOT "${out}${err}" MATCHES "${expected}" )
    message( FATAL_ERROR "${MODE}: missing expected diagnostic; exit ${result}\n${out}${err}" )
endif()
