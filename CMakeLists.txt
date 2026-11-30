# Leggara Engine. Builds on macOS (Metal, plus Vulkan through MoltenVK when the Vulkan SDK is there)
# and on Windows and Linux (Vulkan). See CLAUDE.md for the commands per platform.
#
# Needs: a C++20 compiler, CMake 3.24+, Python 3 and Slang (the Vulkan SDK includes it) for the
# shaders, and the Vulkan SDK for the Vulkan backend. The libraries below are taken from
# third_party/ when they are there, otherwise downloaded at the pinned version and checked against
# their SHA-256 when CMake first configures.

cmake_minimum_required(VERSION 3.24)
project(LeggaraEngine LANGUAGES C CXX)
if(APPLE)
    enable_language(OBJCXX)   # ImGui's Metal renderer is Objective-C++
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release)
endif()

include(FetchContent)
set(THIRD_PARTY ${CMAKE_SOURCE_DIR}/third_party)
set(DOWNLOADS ${CMAKE_BINARY_DIR}/_deps)

# leggara_archive(VAR local_folder url sha256): VAR = the local folder if it exists, otherwise the
# unpacked download.
function(leggara_archive var local url hash)
    if(EXISTS ${THIRD_PARTY}/${local})
        set(${var} ${THIRD_PARTY}/${local} PARENT_SCOPE)
        return()
    endif()
    string(MAKE_C_IDENTIFIER ${local} name)
    string(TOLOWER ${name} name)   # FetchContent's variables use the lowercase name
    FetchContent_Declare(${name} URL ${url} URL_HASH SHA256=${hash}
        SOURCE_SUBDIR no-cmake-here   # unpack only: this file adds what it needs itself
        DOWNLOAD_EXTRACT_TIMESTAMP TRUE)
    FetchContent_MakeAvailable(${name})
    set(${var} ${${name}_SOURCE_DIR} PARENT_SCOPE)
endfunction()

# leggara_files(VAR local_folder base_url "file sha256" "file sha256" ...): single files, same rules.
function(leggara_files var local base)
    if(EXISTS ${THIRD_PARTY}/${local})
        set(${var} ${THIRD_PARTY}/${local} PARENT_SCOPE)
        return()
    endif()
    set(dir ${DOWNLOADS}/${local})
    foreach(entry ${ARGN})
        string(REPLACE " " ";" parts ${entry})
        list(GET parts 0 file)
        list(GET parts 1 hash)
        if(NOT EXISTS ${dir}/${file})
            message(STATUS "Downloading ${base}/${file}")
            file(DOWNLOAD ${base}/${file} ${dir}/${file} EXPECTED_HASH SHA256=${hash} STATUS status)
            list(GET status 0 code)
            if(NOT code EQUAL 0)
                message(FATAL_ERROR "Download of ${file} failed: ${status}")
            endif()
        endif()
    endforeach()
    set(${var} ${dir} PARENT_SCOPE)
endfunction()

# --- Pinned dependencies --------------------------------------------------------------------------
leggara_archive(SDL_DIR SDL3-3.4.20
    https://github.com/libsdl-org/SDL/releases/download/release-3.4.20/SDL3-3.4.20.tar.gz
    f3bb06f55bed9557227a700af2ea62e49497ebdf58037732a731a5fb3ef8581f)
leggara_archive(IMGUI_DIR imgui-1.93.0
    https://codeload.github.com/ocornut/imgui/tar.gz/refs/tags/v1.93.0
    f7bf6bc76e5d79d40d751096663e6c5d18daf08129dd52e7f7b09e4251c8eeee)
leggara_files(STB_DIR stb https://raw.githubusercontent.com/nothings/stb/3f9200aae6a557d281cd9ce53a7c5059706d9871
    "stb_image.h fa989ea4f1f84dca22b7bbefdd3f0cbf4528f74798c9ad3d1dbf644c15da3b40"
    "stb_image_write.h 47732dabce33fcbc67f346a03121fea69c49d22eeda414435223627b5cd6049c")
leggara_files(CGLTF_DIR cgltf https://raw.githubusercontent.com/jkuhlmann/cgltf/v1.15
    "cgltf.h e378a21c084bf1f288bb799de827bb26906efb024255f1ecf1705ea13f11c6ec")
if(APPLE)
    leggara_archive(METAL_CPP_DIR metal-cpp
        https://developer.apple.com/metal/cpp/files/metal-cpp_26.4.zip
        4e7587c0f351d782f1f3e7c67c649b40d0ba780c051b2f6729f00ddc61ada28c)
    # The zip holds a metal-cpp/ folder.
    if(NOT EXISTS ${METAL_CPP_DIR}/Metal AND EXISTS ${METAL_CPP_DIR}/metal-cpp/Metal)
        set(METAL_CPP_DIR ${METAL_CPP_DIR}/metal-cpp)
    endif()
endif()

# --- Vulkan: the SDK in .tools on macOS (MoltenVK / KosmicKrisp), else $VULKAN_SDK ------------------
set(LOCAL_VULKAN_SDK ${CMAKE_SOURCE_DIR}/.tools/VulkanSDK/1.4.363.1/macOS)
if(APPLE AND NOT DEFINED ENV{VULKAN_SDK} AND EXISTS ${LOCAL_VULKAN_SDK})
    set(ENV{VULKAN_SDK} ${LOCAL_VULKAN_SDK})
endif()
find_package(Vulkan)
option(LEGGARA_VULKAN "Build the Vulkan backend" ${Vulkan_FOUND})
if(LEGGARA_VULKAN AND NOT Vulkan_FOUND)
    message(FATAL_ERROR "LEGGARA_VULKAN is on but no Vulkan SDK was found (install it, or set VULKAN_SDK)")
endif()
if(NOT APPLE AND NOT LEGGARA_VULKAN)
    message(FATAL_ERROR "Outside macOS the engine needs the Vulkan backend: install the Vulkan SDK")
endif()
if(LEGGARA_VULKAN)
    leggara_files(VKB_DIR vk-bootstrap https://raw.githubusercontent.com/charles-lunarg/vk-bootstrap/v1.4.363/src
        "VkBootstrap.cpp 9c49b5f43b787950a6847396266f619dcb8821b1dfc1d37927b76ff1e30a7a06"
        "VkBootstrap.h 2e74d59ebe7b45463dccecfe496a15a31bbcaa8901ca45d874123a0419c16ca7"
        "VkBootstrapDispatch.h 3e45847cf65c0f2af31aafe5082527463b41cf764687faca25fe52ef5697d029"
        "VkBootstrapFeatureChain.h dfadd87f9fc83fbd64e89992660655d310dd7db7950d785b03bfcb4eec2385f5"
        "VkBootstrapFeatureChain.inl a8881f40ae543c3e3f99955f3a1b7009e67dfef9548ae9b96e96e206f06f8292")
    leggara_files(VMA_DIR vma https://raw.githubusercontent.com/GPUOpen-LibrariesAndSDKs/VulkanMemoryAllocator/v3.5.0/include
        "vk_mem_alloc.h 41a5897caee36a46d636873a1f6a2518371d4d419cd299d40457e63bde64ecea")
endif()
find_package(Python3 REQUIRED COMPONENTS Interpreter)

# Compiler warnings: ours on, third-party code quiet.
if(MSVC)
    set(LEGGARA_WARNINGS /W3 /utf-8)
    set(QUIET /w)
    add_compile_definitions(NOMINMAX _CRT_SECURE_NO_WARNINGS)
else()
    set(LEGGARA_WARNINGS -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers)
    set(QUIET -w)
endif()

# --- SDL3: window, input (later: audio), built static with the project -------------------------
set(SDL_SHARED OFF CACHE BOOL "" FORCE)
set(SDL_STATIC ON CACHE BOOL "" FORCE)
set(SDL_TEST_LIBRARY OFF CACHE BOOL "" FORCE)
set(SDL_EXAMPLES OFF CACHE BOOL "" FORCE)
set(SDL_TESTS OFF CACHE BOOL "" FORCE)
add_subdirectory(${SDL_DIR} ${CMAKE_BINARY_DIR}/SDL3 EXCLUDE_FROM_ALL)

# --- Dear ImGui with the SDL3 backend, and Metal (metal-cpp interface) / Vulkan renderers ---------
add_library(imgui STATIC
    ${IMGUI_DIR}/imgui.cpp
    ${IMGUI_DIR}/imgui_draw.cpp
    ${IMGUI_DIR}/imgui_tables.cpp
    ${IMGUI_DIR}/imgui_widgets.cpp
    ${IMGUI_DIR}/backends/imgui_impl_sdl3.cpp)
target_include_directories(imgui PUBLIC ${IMGUI_DIR} ${IMGUI_DIR}/backends)
target_link_libraries(imgui PUBLIC SDL3::SDL3-static)
target_compile_options(imgui PRIVATE ${QUIET})
if(APPLE)
    target_sources(imgui PRIVATE ${IMGUI_DIR}/backends/imgui_impl_metal.mm)
    target_include_directories(imgui PUBLIC ${METAL_CPP_DIR})
    target_compile_definitions(imgui PUBLIC IMGUI_IMPL_METAL_CPP)
endif()
if(LEGGARA_VULKAN)
    target_sources(imgui PRIVATE ${IMGUI_DIR}/backends/imgui_impl_vulkan.cpp)
    target_link_libraries(imgui PUBLIC Vulkan::Vulkan)
endif()

# --- Shaders: Shaders/*.slang → Metal and/or SPIR-V in the build folder -------------------------
file(GLOB SLANG_SOURCES ${CMAKE_SOURCE_DIR}/Shaders/*.slang)
set(SHADER_OUT ${CMAKE_BINARY_DIR}/shaders)
set(SHADER_STAMPS)
if(APPLE)
    add_custom_command(OUTPUT ${SHADER_OUT}/metal/.stamp
        COMMAND ${Python3_EXECUTABLE} ${CMAKE_SOURCE_DIR}/Scripts/build_shaders.py --metal ${SHADER_OUT}/metal
        COMMAND ${CMAKE_COMMAND} -E touch ${SHADER_OUT}/metal/.stamp
        DEPENDS ${SLANG_SOURCES} ${CMAKE_SOURCE_DIR}/Scripts/build_shaders.py
        COMMENT "Compiling the Slang shaders to Metal")
    list(APPEND SHADER_STAMPS ${SHADER_OUT}/metal/.stamp)
endif()
if(LEGGARA_VULKAN)
    add_custom_command(OUTPUT ${SHADER_OUT}/spirv/.stamp
        COMMAND ${Python3_EXECUTABLE} ${CMAKE_SOURCE_DIR}/Scripts/build_shaders.py --spirv ${SHADER_OUT}/spirv
        COMMAND ${CMAKE_COMMAND} -E touch ${SHADER_OUT}/spirv/.stamp
        DEPENDS ${SLANG_SOURCES} ${CMAKE_SOURCE_DIR}/Scripts/build_shaders.py
        COMMENT "Compiling the Slang shaders to SPIR-V")
    list(APPEND SHADER_STAMPS ${SHADER_OUT}/spirv/.stamp)
endif()
add_custom_target(leggara_shaders DEPENDS ${SHADER_STAMPS})

# --- The engine ----------------------------------------------------------------------------------
add_executable(leggara
    cpp/app/main.cpp
    cpp/app/Snapshot.cpp
    cpp/app/StbImpl.cpp
    cpp/app/TreeEditor.cpp
    cpp/assets/Assets.cpp
    cpp/assets/Json.cpp
    cpp/assets/MeshAssets.cpp
    cpp/assets/TerrainTextures.cpp
    cpp/sim/Camera.cpp
    cpp/sim/TimeOfDay.cpp
    cpp/sim/Weather.cpp
    cpp/sim/Atmosphere.cpp
    cpp/renderer/Renderer.cpp
    cpp/vegetation/TreeGraph.cpp
    cpp/vegetation/TreeGenerator.cpp
    cpp/gpu/Gpu.cpp
    cpp/gpu/GpuImGui.cpp)
set_target_properties(leggara PROPERTIES OUTPUT_NAME LeggaraEngine)
add_dependencies(leggara leggara_shaders)
target_include_directories(leggara PRIVATE ${STB_DIR} ${CGLTF_DIR})
# Assets (resources/) are read from the working directory or, failing that, the project folder.
target_compile_definitions(leggara PRIVATE
    LEGGARA_METAL_SHADER_DIR="${SHADER_OUT}/metal"
    LEGGARA_SPIRV_DIR="${SHADER_OUT}/spirv"
    LEGGARA_PROJECT_DIR="${CMAKE_SOURCE_DIR}")
target_compile_options(leggara PRIVATE ${LEGGARA_WARNINGS})
set_source_files_properties(cpp/app/StbImpl.cpp cpp/assets/MeshAssets.cpp PROPERTIES COMPILE_OPTIONS "${QUIET}")
target_link_libraries(leggara PRIVATE imgui SDL3::SDL3-static)

if(APPLE)
    target_sources(leggara PRIVATE cpp/gpu/metal/MetalBackend.cpp cpp/gpu/metal/MetalImGui.cpp)
    target_include_directories(leggara PRIVATE ${METAL_CPP_DIR})
    target_link_libraries(leggara PRIVATE "-framework Metal" "-framework QuartzCore" "-framework Foundation")
endif()

if(LEGGARA_VULKAN)
    target_sources(leggara PRIVATE
        cpp/gpu/vulkan/VulkanBackend.cpp
        cpp/gpu/vulkan/VulkanImGui.cpp
        cpp/gpu/vulkan/VmaImpl.cpp
        ${VKB_DIR}/VkBootstrap.cpp)
    set_source_files_properties(cpp/gpu/vulkan/VmaImpl.cpp ${VKB_DIR}/VkBootstrap.cpp PROPERTIES COMPILE_OPTIONS "${QUIET}")
    target_include_directories(leggara PRIVATE ${VKB_DIR} ${VMA_DIR})
    target_link_libraries(leggara PRIVATE Vulkan::Vulkan)
    target_compile_definitions(leggara PRIVATE LEGGARA_VULKAN)
    if(APPLE)
        # The SDK isn't installed system-wide on macOS: find its loader, drivers and layers.
        get_filename_component(VULKAN_LIB_DIR ${Vulkan_LIBRARY} DIRECTORY)
        get_filename_component(VULKAN_SDK_DIR ${VULKAN_LIB_DIR} DIRECTORY)
        set_target_properties(leggara PROPERTIES BUILD_RPATH ${VULKAN_LIB_DIR})
        target_compile_definitions(leggara PRIVATE
            LEGGARA_VULKAN_SDK="${VULKAN_SDK_DIR}"
            LEGGARA_VULKAN_LOADER="${VULKAN_LIB_DIR}/libvulkan.1.dylib")
    endif()
endif()

# --- imgdiff: compares two PNGs (snapshot checks, before/after, Metal vs Vulkan) ----------------
add_executable(imgdiff cpp/tools/imgdiff.cpp)
target_include_directories(imgdiff PRIVATE ${STB_DIR})
target_compile_options(imgdiff PRIVATE ${QUIET})
