cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "crash_reporter.cpp"
  "flutter_window.cpp"
  "main.cpp"
  "single_instance_manager.cpp"
  "utils.cpp"
  "window_backdrop_controller.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Treat the runner sources as UTF-8 regardless of the machine's ANSI code page.
#
# Without this, MSVC decodes these files using the system code page. On a
# Chinese-locale machine (CP936) a single non-ASCII character in a comment
# raises C4819, and because apply_standard_settings() enables /WX that warning
# is a hard build failure. This project's comments are routinely Chinese, so
# that failure is a matter of when, not if.
#
# Scoped to the runner on purpose: the top-level CMakeLists warns against
# putting options in apply_standard_settings(), since plugins share it.
if(MSVC)
  target_compile_options(${BINARY_NAME} PRIVATE "/utf-8")
endif()

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "advapi32.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_executable(HanabiBrowserHost native_messaging/host.cpp)
target_compile_features(HanabiBrowserHost PRIVATE cxx_std_17)
target_link_libraries(HanabiBrowserHost PRIVATE advapi32)
foreach(browser firefox chromium)
  set(manifest "hanabi-${browser}.json")
  add_custom_command(TARGET HanabiBrowserHost POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${CMAKE_CURRENT_SOURCE_DIR}/native_messaging/${manifest}"
      "$<TARGET_FILE_DIR:HanabiBrowserHost>/${manifest}")
endforeach()
add_dependencies(${BINARY_NAME} flutter_assemble HanabiBrowserHost)
