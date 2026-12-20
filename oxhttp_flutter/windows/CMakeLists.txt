# The Flutter tooling requires that developers have a version of Visual Studio
# installed that includes CMake 3.14 or later. You should not increase this
# version, as doing so will cause the plugin to fail to compile for some
# customers of the plugin.
cmake_minimum_required(VERSION 3.14)

project(oxhttp_flutter LANGUAGES NONE)

# There is nothing for the windows platform to build, compile or bundle.
set(oxhttp_flutter_bundled_libraries
  ""
  PARENT_SCOPE
)
