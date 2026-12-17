execute_process( COMMAND "${TEST_EXEC}" RESULT_VARIABLE result OUTPUT_VARIABLE out ERROR_VARIABLE err )
if( result EQUAL 0 OR NOT "${out}${err}" MATCHES "device execution required" )
    message( FATAL_ERROR "Host execution was not rejected as expected: ${result}\n${out}\n${err}" )
endif()
