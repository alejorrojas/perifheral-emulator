cmake_minimum_required(VERSION 3.20)
project(ble-peripheral VERSION 1.0.0 LANGUAGES CXX OBJCXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_OBJCXX_STANDARD 17)
set(CMAKE_OBJCXX_STANDARD_REQUIRED ON)

# macOS frameworks
find_library(COREBLUETOOTH_FRAMEWORK CoreBluetooth REQUIRED)
find_library(FOUNDATION_FRAMEWORK Foundation REQUIRED)

add_executable(ble-peripheral
    src/main.cpp
    src/PeripheralManager.mm
)

target_include_directories(ble-peripheral PRIVATE ${CMAKE_SOURCE_DIR}/src)

target_link_libraries(ble-peripheral PRIVATE
    ${COREBLUETOOTH_FRAMEWORK}
    ${FOUNDATION_FRAMEWORK}
)

# Compiler warnings
target_compile_options(ble-peripheral PRIVATE
    -Wall -Wextra -Wpedantic
)

