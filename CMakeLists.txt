cmake_minimum_required(VERSION 3.24)
project(skjaldborg CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE Release)
endif()
option(SKJ_SANITIZE "Build with ASan and UBSan" OFF)

find_package(Threads REQUIRED)

add_library(skjald_core STATIC
  core/src/csv.cpp core/src/data.cpp core/src/geometry.cpp core/src/sim.cpp
  core/src/ai.cpp core/src/camera.cpp core/src/input.cpp)
target_include_directories(skjald_core PUBLIC core/include)
if(MSVC)
  target_compile_options(skjald_core PUBLIC /W4 /fp:precise)
else()
  # Contracted FMA would make the state hash depend on the target CPU.
  target_compile_options(skjald_core PUBLIC -Wall -Wextra -Wshadow -Werror -ffp-contract=off)
  if(SKJ_SANITIZE)
    target_compile_options(skjald_core PUBLIC -fsanitize=address,undefined -fno-omit-frame-pointer)
    target_link_options(skjald_core PUBLIC -fsanitize=address,undefined)
  endif()
endif()
target_compile_definitions(skjald_core PUBLIC SKJ_DATA_DIR="${CMAKE_SOURCE_DIR}/game/data")

add_executable(skjald_tests tests/main.cpp tests/test_data.cpp tests/test_combat.cpp
  tests/test_determinism.cpp tests/test_camera.cpp tests/test_ai.cpp)
target_link_libraries(skjald_tests PRIVATE skjald_core)

add_executable(bot_soak tools/bot_soak.cpp)
target_link_libraries(bot_soak PRIVATE skjald_core Threads::Threads)


enable_testing()
add_test(NAME unit COMMAND skjald_tests)
add_test(NAME soak_smoke COMMAND bot_soak --duels 400 --check)
