cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES C CXX)

# The client code for `xdg-toplevel-icon-v1`, made from the protocol file beside this one. wayland-scanner comes with libwayland's development files, which GTK's need.
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)
set(ICON_PROTOCOL "${CMAKE_CURRENT_SOURCE_DIR}/xdg-toplevel-icon-v1.xml")
set(ICON_PROTOCOL_HEADER "${CMAKE_CURRENT_BINARY_DIR}/xdg-toplevel-icon-v1-client-protocol.h")
set(ICON_PROTOCOL_CODE "${CMAKE_CURRENT_BINARY_DIR}/xdg-toplevel-icon-v1-protocol.c")
add_custom_command(
  OUTPUT "${ICON_PROTOCOL_HEADER}" "${ICON_PROTOCOL_CODE}"
  COMMAND "${WAYLAND_SCANNER}" client-header "${ICON_PROTOCOL}" "${ICON_PROTOCOL_HEADER}"
  COMMAND "${WAYLAND_SCANNER}" private-code "${ICON_PROTOCOL}" "${ICON_PROTOCOL_CODE}"
  DEPENDS "${ICON_PROTOCOL}"
  VERBATIM)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "wayland_icon.cc"
  "${ICON_PROTOCOL_HEADER}"
  "${ICON_PROTOCOL_CODE}"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::WAYLAND_CLIENT ${CMAKE_DL_LIBS})

# Makes sure this function is exported, so GTK calls the one in wayland_icon.cc. Linkers also do that by themselves while GTK's libraries are linked in.
target_link_options(${BINARY_NAME} PRIVATE "LINKER:--export-dynamic-symbol=wl_proxy_add_listener")

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
