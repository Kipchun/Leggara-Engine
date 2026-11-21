# Leggara Engine, C++ version (see PORT_PLAN.md). The Swift app keeps building with `swift build`;
# this builds the C++ one:
#   .tools/cmake-4.4.5-macos-universal/CMake.app/Contents/bin/cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
#   .tools/cmake-4.4.5-macos-universal/CMake.app/Contents/bin/cmake --build build -j
# Dependencies are unpacked into the git-ignored third_party/ folder (versions below; see CLAUDE.md).

cmake_minimum_required(VERSION 3.24)
project(LeggaraEngine LANGUAGES C CXX OBJCXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release)
endif()

set(THIRD_PARTY ${CMAKE_SOURCE_DIR}/third_party)
set(SDL_DIR ${THIRD_PARTY}/SDL3-3.4.20)
set(IMGUI_DIR ${THIRD_PARTY}/imgui-1.93.0)
set(METAL_CPP_DIR ${THIRD_PARTY}/metal-cpp)     # metal-cpp 26.4
set(STB_DIR ${THIRD_PARTY}/stb)                 # stb_image.h + stb_image_write.h, nothings/stb 3f9200a
set(CGLTF_DIR ${THIRD_PARTY}/cgltf)             # cgltf.h v1.15
set(VKB_DIR ${THIRD_PARTY}/vk-bootstrap)        # vk-bootstrap v1.4.363
set(VMA_DIR ${THIRD_PARTY}/vma)                 # Vulkan Memory Allocator v3.5.0

# --- Vulkan (phase 4): the SDK in .tools on macOS (MoltenVK / KosmicKrisp), else $VULKAN_SDK -------
set(LOCAL_VULKAN_SDK ${CMAKE_SOURCE_DIR}/.tools/VulkanSDK/1.4.363.1/macOS)
if(APPLE AND NOT DEFINED ENV{VULKAN_SDK} AND EXISTS ${LOCAL_VULKAN_SDK})
    set(ENV{VULKAN_SDK} ${LOCAL_VULKAN_SDK})
endif()
find_package(Vulkan)
option(LEGGARA_VULKAN "Build the Vulkan backend" ${Vulkan_FOUND})
if(LEGGARA_VULKAN AND NOT Vulkan_FOUND)
    message(FATAL_ERROR "LEGGARA_VULKAN is on but no Vulkan SDK was found (set VULKAN_SDK)")
endif()
find_package(Python3 REQUIRED COMPONENTS Interpreter)

foreach(dir ${SDL_DIR} ${IMGUI_DIR} ${METAL_CPP_DIR} ${STB_DIR} ${CGLTF_DIR})
    if(NOT EXISTS ${dir})
        message(FATAL_ERROR "Missing ${dir}: unpack the dependencies into third_party/ (see CLAUDE.md)")
    endif()
endforeach()

# --- SDL3: window, input (later: audio), built static with the project -------------------------
set(SDL_SHARED OFF CACHE BOOL "" FORCE)
set(SDL_STATIC ON CACHE BOOL "" FORCE)
set(SDL_TEST_LIBRARY OFF CACHE BOOL "" FORCE)
set(SDL_EXAMPLES OFF CACHE BOOL "" FORCE)
set(SDL_TESTS OFF CACHE BOOL "" FORCE)
add_subdirectory(${SDL_DIR} ${CMAKE_BINARY_DIR}/SDL3 EXCLUDE_FROM_ALL)

# --- Dear ImGui with the SDL3 and Metal (metal-cpp interface) backends --------------------------
add_library(imgui STATIC
    ${IMGUI_DIR}/imgui.cpp
    ${IMGUI_DIR}/imgui_draw.cpp
    ${IMGUI_DIR}/imgui_tables.cpp
    ${IMGUI_DIR}/imgui_widgets.cpp
    ${IMGUI_DIR}/backends/imgui_impl_sdl3.cpp
    ${IMGUI_DIR}/backends/imgui_impl_metal.mm
    $<$<BOOL:${LEGGARA_VULKAN}>:${IMGUI_DIR}/backends/imgui_impl_vulkan.cpp>)
target_include_directories(imgui PUBLIC ${IMGUI_DIR} ${IMGUI_DIR}/backends ${METAL_CPP_DIR})
if(LEGGARA_VULKAN)
    target_link_libraries(imgui PUBLIC Vulkan::Vulkan)
endif()
target_compile_definitions(imgui PUBLIC IMGUI_IMPL_METAL_CPP)
target_link_libraries(imgui PUBLIC SDL3::SDL3-static)

# --- The engine ----------------------------------------------------------------------------------
add_executable(leggara
    cpp/app/main.cpp
    cpp/app/Snapshot.cpp
    cpp/app/StbImpl.cpp
    cpp/assets/Assets.cpp
    cpp/assets/MeshAssets.cpp
    cpp/assets/TerrainTextures.cpp
    cpp/sim/Camera.cpp
    cpp/sim/TimeOfDay.cpp
    cpp/sim/Weather.cpp
    cpp/sim/Atmosphere.cpp
    cpp/renderer/Renderer.cpp
    cpp/gpu/Gpu.cpp
    cpp/gpu/GpuImGui.cpp
    cpp/gpu/metal/MetalBackend.cpp
    cpp/gpu/metal/MetalImGui.cpp)
set_target_properties(leggara PROPERTIES OUTPUT_NAME LeggaraEngine)
target_include_directories(leggara PRIVATE ${METAL_CPP_DIR} ${STB_DIR} ${CGLTF_DIR})
# Shaders: the generated Metal next to the Swift sources (Scripts/build_shaders.py writes them),
# compiled from source at startup. LEGGARA_SHADER_DIR in the environment overrides this.
# Assets (resources/) are read from the working directory or, failing that, the project folder.
target_compile_definitions(leggara PRIVATE
    LEGGARA_SHADER_DIR="${CMAKE_SOURCE_DIR}/Sources/LeggaraEngine"
    LEGGARA_PROJECT_DIR="${CMAKE_SOURCE_DIR}")
target_compile_options(leggara PRIVATE -Wall -Wextra -Wno-unused-parameter)
set_source_files_properties(cpp/app/StbImpl.cpp cpp/assets/MeshAssets.cpp PROPERTIES COMPILE_OPTIONS "-w")   # third-party code
target_link_libraries(leggara PRIVATE imgui SDL3::SDL3-static
    "-framework Metal" "-framework QuartzCore" "-framework Foundation")

# --- Vulkan backend and its shaders ---------------------------------------------------------------
if(LEGGARA_VULKAN)
    target_sources(leggara PRIVATE
        cpp/gpu/vulkan/VulkanBackend.cpp
        cpp/gpu/vulkan/VulkanImGui.cpp
        cpp/gpu/vulkan/VmaImpl.cpp
        ${VKB_DIR}/VkBootstrap.cpp)
    set_source_files_properties(cpp/gpu/vulkan/VmaImpl.cpp ${VKB_DIR}/VkBootstrap.cpp PROPERTIES COMPILE_OPTIONS "-w")
    # Vulkan structs are written as {VK_STRUCTURE_TYPE_…} with the rest zeroed: the usual idiom.
    set_source_files_properties(cpp/gpu/vulkan/VulkanBackend.cpp cpp/gpu/vulkan/VulkanImGui.cpp
        PROPERTIES COMPILE_OPTIONS "-Wno-missing-field-initializers")
    target_include_directories(leggara PRIVATE ${VKB_DIR} ${VMA_DIR})
    target_link_libraries(leggara PRIVATE Vulkan::Vulkan)
    get_filename_component(VULKAN_LIB_DIR ${Vulkan_LIBRARY} DIRECTORY)
    get_filename_component(VULKAN_SDK_DIR ${VULKAN_LIB_DIR} DIRECTORY)
    set_target_properties(leggara PROPERTIES BUILD_RPATH ${VULKAN_LIB_DIR})
    # SPIR-V and binding tables, generated from Shaders/*.slang at build time.
    file(GLOB SLANG_SOURCES ${CMAKE_SOURCE_DIR}/Shaders/*.slang)
    set(SPIRV_DIR ${CMAKE_BINARY_DIR}/shaders)
    add_custom_command(OUTPUT ${SPIRV_DIR}/.stamp
        COMMAND ${Python3_EXECUTABLE} ${CMAKE_SOURCE_DIR}/Scripts/build_shaders.py --spirv ${SPIRV_DIR}
        COMMAND ${CMAKE_COMMAND} -E touch ${SPIRV_DIR}/.stamp
        DEPENDS ${SLANG_SOURCES} ${CMAKE_SOURCE_DIR}/Scripts/build_shaders.py
        COMMENT "Compiling the Slang shaders to SPIR-V")
    add_custom_target(leggara_spirv DEPENDS ${SPIRV_DIR}/.stamp)
    add_dependencies(leggara leggara_spirv)
    target_compile_definitions(leggara PRIVATE
        LEGGARA_VULKAN
        LEGGARA_SPIRV_DIR="${SPIRV_DIR}"
        LEGGARA_VULKAN_SDK="${VULKAN_SDK_DIR}"
        LEGGARA_VULKAN_LOADER="${VULKAN_LIB_DIR}/libvulkan.1.dylib")
endif()
