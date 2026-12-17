# (C) Copyright 2026- ECMWF.
#
# This software is licensed under the terms of the Apache Licence Version 2.0
# which can be obtained at http://www.apache.org/licenses/LICENSE-2.0.
#
# In applying this licence, ECMWF does not waive the privileges and immunities
# granted to it by virtue of its status as an intergovernmental organisation
# nor does it submit to any jurisdiction.

# Run a separate process and check both its status and diagnostic. Do not use
# WILL_FAIL: a crash, or a nonzero exit after unexpectedly returning, is not a
# successful test of radiation_abort.
execute_process( COMMAND "${PROBE}" "${CASE}"
    RESULT_VARIABLE result OUTPUT_VARIABLE stdout ERROR_VARIABLE stderr )
set( output "${stdout}\n${stderr}" )

if( CASE MATCHES "^(status_|valid_)" )
    if( NOT result STREQUAL "0" OR NOT output MATCHES "EXPECTED CONTROL RETURN" )
        message( FATAL_ERROR "${CASE}: expected normal control return, got ${result}\n${output}" )
    endif()
else()
    if( NOT result MATCHES "^[0-9]+$" OR result STREQUAL "0" )
        message( FATAL_ERROR "${CASE}: expected nonzero process exit, got ${result}\n${output}" )
    endif()
    if( output MATCHES "UNEXPECTED ABORT RETURN" )
        message( FATAL_ERROR "${CASE}: abort unexpectedly returned\n${output}" )
    endif()
    if( CASE STREQUAL "message" )
        set( expected "abort control message" )
    else()
        set( expected "Error in radiation scheme" )
    endif()
    if( NOT output MATCHES "${expected}" )
        message( FATAL_ERROR "${CASE}: missing ${expected}\n${output}" )
    endif()
    if( CASE MATCHES "^units_" AND NOT output MATCHES "H2O is not in the required units" )
        message( FATAL_ERROR "${CASE}: missing units diagnostic\n${output}" )
    endif()
    if( CASE MATCHES "^scale_" AND NOT output MATCHES "H2O +scaling of.*does not match required" )
        message( FATAL_ERROR "${CASE}: missing scaling diagnostic\n${output}" )
    endif()
endif()
