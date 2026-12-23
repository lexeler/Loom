set -eo pipefail
if [ "$RUNNER_OS" = Windows ]; then
  MSYS2_ARG_CONV_EXCL=/STACK: swift test -Xlinker /STACK:8388608 --filter LoomGLTFTests
else
  swift test --filter LoomGLTFTests
fi
