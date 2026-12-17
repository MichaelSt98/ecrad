# Check both exit status and the diagnostic: unrelated crashes are not a pass.
execute_process( COMMAND "${TEST_EXEC}" "${LW_FILE}" "${SW_FILE}" missing-cycle
    RESULT_VARIABLE result OUTPUT_VARIABLE stdout ERROR_VARIABLE stderr )
if( "${result}" STREQUAL "0" OR NOT "${stdout}${stderr}" MATCHES "no information present on solar cycle" )
    message( FATAL_ERROR "Missing-cycle guard failed: result=${result}\n${stdout}${stderr}" )
endif()
