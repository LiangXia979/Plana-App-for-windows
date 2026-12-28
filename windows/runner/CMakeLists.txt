cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "clipboard_channel.cpp"
  "explorer_channel.cpp"
  "explorer_reveal.cpp"
  "flutter_window.cpp"
  "studio_window.cpp"
  "manual_view.cpp"
  "image_drop_target.cpp"
  "image_clipboard.cpp"
  "image_transfer.cpp"
  "proxy_assist.cpp"
  "proxy_assist_channel.cpp"
  "main.cpp"
  "runtime_diagnostics.cpp"
  "recent_sessions.cpp"
  "exit_observer.cpp"
  "diagnostic_storage.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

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
target_link_libraries(${BINARY_NAME} PRIVATE "ole32.lib" "shell32.lib" "uuid.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "comctl32.lib")
target_link_libraries(${BINARY_NAME} PRIVATE "windowsapp.lib" "iphlpapi.lib" "ws2_32.lib" "winhttp.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Official WebView2 SDK 1.0.2903.40, bundled for offline builds.
set(MANUAL_SDK "${CMAKE_CURRENT_SOURCE_DIR}/third_party/webview2")
string(TOLOWER "${CMAKE_VS_PLATFORM_NAME}" MANUAL_ARCH)
target_include_directories(${BINARY_NAME} SYSTEM PRIVATE "${MANUAL_SDK}/include")
target_link_libraries(${BINARY_NAME} PRIVATE "${MANUAL_SDK}/${MANUAL_ARCH}/WebView2Loader.dll.lib")
set(MANUAL_LOADER "${MANUAL_SDK}/${MANUAL_ARCH}/WebView2Loader.dll" PARENT_SCOPE)

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)
