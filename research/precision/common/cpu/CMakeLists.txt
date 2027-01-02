cmake_minimum_required(VERSION 3.16)
project(HyperBlur VERSION 0.1.0 LANGUAGES CXX)

include(GNUInstallDirs)
include(CMakePackageConfigHelpers)
option(HYPERBLUR_SIMD "Use runtime AVX2/FMA, SSE2 or AArch64 NEON where available" ON)
if(CMAKE_SOURCE_DIR STREQUAL PROJECT_SOURCE_DIR)
  set(hb_standalone ON)
else()
  set(hb_standalone OFF)
endif()
option(HYPERBLUR_BUILD_TESTS "Build CPU tests" ${hb_standalone})
option(HYPERBLUR_BUILD_EXAMPLE "Build the C example" ${hb_standalone})

add_library(hyperblur src/hyperblur.cpp src/precision.cpp src/area.cpp src/area_simd.cpp)
# Keep AVX2 instructions isolated from dispatch and baseline code on MSVC.
# GCC and Clang use per-function target attributes instead.
if(MSVC AND HYPERBLUR_SIMD AND CMAKE_CXX_COMPILER_ARCHITECTURE_ID STREQUAL "x64")
  set_source_files_properties(src/area_simd.cpp PROPERTIES COMPILE_OPTIONS "/arch:AVX2")
endif()
add_library(HyperBlur::hyperblur ALIAS hyperblur)
target_compile_features(hyperblur PRIVATE cxx_std_17)
target_include_directories(hyperblur PUBLIC
  $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
  $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)
set_target_properties(hyperblur PROPERTIES
  CXX_VISIBILITY_PRESET hidden VISIBILITY_INLINES_HIDDEN YES
  POSITION_INDEPENDENT_CODE ON VERSION ${PROJECT_VERSION} SOVERSION 0)
if(BUILD_SHARED_LIBS)
  target_compile_definitions(hyperblur PRIVATE HYPERBLUR_BUILD PUBLIC HYPERBLUR_SHARED)
endif()
if(NOT HYPERBLUR_SIMD)
  target_compile_definitions(hyperblur PRIVATE HB_PORTABLE)
endif()
# Preserve rounding at the fitted Q3 knots.
if(MSVC)
  target_compile_options(hyperblur PRIVATE /fp:strict)
elseif(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  target_compile_options(hyperblur PRIVATE -ffp-contract=off)
endif()

if(HYPERBLUR_BUILD_EXAMPLE)
  enable_language(C)
  add_executable(hyperblur_example examples/example.c)
  target_link_libraries(hyperblur_example PRIVATE HyperBlur::hyperblur)
endif()
if(HYPERBLUR_BUILD_TESTS)
  enable_testing()
  add_executable(hyperblur_test tests/test.cpp)
  target_compile_features(hyperblur_test PRIVATE cxx_std_17)
  target_link_libraries(hyperblur_test PRIVATE HyperBlur::hyperblur)
  add_test(NAME cpu COMMAND hyperblur_test)
  if(TARGET hyperblur_example)
    add_test(NAME example_c COMMAND hyperblur_example)
  endif()
endif()

install(TARGETS hyperblur EXPORT HyperBlurTargets
  ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
  LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
  RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES include/hyperblur.h DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
set(hb_config_dir "${CMAKE_INSTALL_LIBDIR}/cmake/HyperBlur")
install(EXPORT HyperBlurTargets FILE HyperBlurConfig.cmake
  NAMESPACE HyperBlur:: DESTINATION ${hb_config_dir})
write_basic_package_version_file("${CMAKE_CURRENT_BINARY_DIR}/HyperBlurConfigVersion.cmake"
  COMPATIBILITY SameMinorVersion)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/HyperBlurConfigVersion.cmake"
  DESTINATION ${hb_config_dir})
