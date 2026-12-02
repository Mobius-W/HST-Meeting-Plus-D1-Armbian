# Project name
set (PROJECT_NAME "rkdeveloptool")

# The version number.
set (RKDevelopTool_Mac_PACKAGE_VERSION "1.3")

file (GLOB LOCAL_CPP_FILES *.cpp)
set (SOURCE_FILES ${SOURCE_FILES} ${LOCAL_CPP_FILES})

file (GLOB LOCAL_H_FILES *.h)
set (HEADER_FILES ${HEADER_FILES} ${LOCAL_H_FILES})

# Set your libusb path (本地编译安装 prefix，非 Homebrew)
set (libusb_INCLUDE_DIR "/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup/tools/libusb-install/include/libusb-1.0/")
set (libusb_STATIC "/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup/tools/libusb-install/lib/")

cmake_minimum_required (VERSION 3.5)
project (${PROJECT_NAME})


# Turn off build log
# set (CMAKE_VERBOSE_MAKEFILE ON)

# Configure a header file to pass some of the CMake settings
# to the source code
configure_file (
    "${PROJECT_SOURCE_DIR}/config.h.in"
    "${PROJECT_BINARY_DIR}/config.h"
    )

# add the binary tree to the search path for include files
# so that we will find config.h
include_directories (
    "${PROJECT_BINARY_DIR}"
    "${PROJECT_SOURCE_DIR}"
    "${libusb_INCLUDE_DIR}"
    )

link_directories (
    ${libusb_STATIC}
    )

add_executable (${PROJECT_NAME} ${SOURCE_FILES})

target_link_libraries (
    "${PROJECT_NAME}"
    "${libusb_STATIC}/libusb-1.0.dylib"
    )

