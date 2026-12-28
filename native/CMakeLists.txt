cmake_minimum_required(VERSION 3.24)
project(VISE_Manuals_native VERSION 2.0.0 LANGUAGES CXX) # keep in step with vise.mod.json

# The plugin itself is Windows x64 (VISE hooks are Windows-only), but it compiles
# on Linux too, which is what CI uses as a syntax and type check. The tests are
# plain C++20 and build anywhere.

option(VISE_MANUALS_LOGIC_ONLY "Build only the pure logic tests (no VISE SDK)" OFF)

set(VISE_SDK_INCLUDE_DIR "" CACHE PATH
    "Path to VISE sdk/include when building outside an installed VISE CMake package")

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
    set(VISE_MANUALS_WARNINGS /W4 /permissive- /utf-8)
else()
    set(VISE_MANUALS_WARNINGS -Wall -Wextra -Wpedantic)
endif()

# --- pure logic tests -------------------------------------------------------
add_executable(manuals_logic_tests tests/logic_tests.cpp)
target_include_directories(manuals_logic_tests PRIVATE src)
target_compile_options(manuals_logic_tests PRIVATE ${VISE_MANUALS_WARNINGS})
if(MSVC)
    target_compile_options(manuals_logic_tests PRIVATE /WX)
else()
    target_compile_options(manuals_logic_tests PRIVATE -Werror)
endif()

enable_testing()
add_test(NAME manuals_logic COMMAND manuals_logic_tests)

# --- the plugin -------------------------------------------------------------
if(NOT VISE_MANUALS_LOGIC_ONLY)
    if(VISE_SDK_INCLUDE_DIR STREQUAL "")
        get_filename_component(_local_sdk "${CMAKE_CURRENT_SOURCE_DIR}/../../vise-pr/sdk/include"
                               ABSOLUTE)
        get_filename_component(_sibling_sdk "${CMAKE_CURRENT_SOURCE_DIR}/../../VISE/sdk/include"
                               ABSOLUTE)
        if(EXISTS "${_local_sdk}/vise.hpp")
            set(VISE_SDK_INCLUDE_DIR "${_local_sdk}")
        elseif(EXISTS "${_sibling_sdk}/vise.hpp")
            set(VISE_SDK_INCLUDE_DIR "${_sibling_sdk}")
        endif()
    endif()

    if(NOT EXISTS "${VISE_SDK_INCLUDE_DIR}/vise.hpp")
        message(WARNING
            "VISE SDK headers not found; only the logic tests are built. "
            "Pass -DVISE_SDK_INCLUDE_DIR=<path/to/VISE/sdk/include> for the plugin.")
    else()
        add_library(vise_manuals MODULE src/plugin.cpp)
        target_include_directories(vise_manuals PRIVATE "${VISE_SDK_INCLUDE_DIR}")
        target_compile_options(vise_manuals PRIVATE ${VISE_MANUALS_WARNINGS})

        if(WIN32)
            set(_plugin_suffix ".asi")
        else()
            set(_plugin_suffix ".so")
        endif()

        set_target_properties(vise_manuals PROPERTIES
            PREFIX ""
            OUTPUT_NAME "vise-manuals"
            SUFFIX "${_plugin_suffix}"
            # `$<0:>` stops multi-config generators (Visual Studio) from adding a
            # Release/ subfolder, so the package always has one path.
            LIBRARY_OUTPUT_DIRECTORY
                "${CMAKE_CURRENT_SOURCE_DIR}/../packages/vise_manuals/plugins/$<0:>"
            RUNTIME_OUTPUT_DIRECTORY
                "${CMAKE_CURRENT_SOURCE_DIR}/../packages/vise_manuals/plugins/$<0:>")

        if(MSVC)
            target_compile_definitions(vise_manuals PRIVATE _CRT_SECURE_NO_WARNINGS)
        endif()
    endif()
endif()
