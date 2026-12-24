set -exuo pipefail
export CARGO_PROFILE_RELEASE_LTO=off CARGO_TARGET_DIR="$PWD/out-target"
root=$PWD
[ "$(uname -s)" != Darwin ] || xcrun -f metal || xcodebuild -downloadComponent MetalToolchain
cd Devkit/gpui
case "$(uname -s)" in
  Darwin) cargo rustc --release --locked --lib --crate-type cdylib --features capture -- -C "link-arg=-Wl,-install_name,$CARGO_TARGET_DIR/release/libloom_gpui.dylib"; lib=$CARGO_TARGET_DIR/release ;;
  *) CARGO_TARGET_DIR=$(cygpath -m "$CARGO_TARGET_DIR"); export CARGO_TARGET_DIR
     cargo rustc --release --locked --lib --crate-type cdylib --features capture; lib=$CARGO_TARGET_DIR/release
     cp "$lib/loom_gpui.dll.lib" "$lib/loom_gpui.lib"; export PATH="$(cygpath -u "$lib"):$PATH" ;;
esac
export LOOM_HOST_LIBRARY="$lib"
cd ../desktop
stack=(); [ "$(uname -s)" = Darwin ] || stack=(-Xlinker /STACK:8388608)
code=0
MSYS2_ARG_CONV_EXCL=/STACK: swift test ${stack[@]+"${stack[@]}"} --filter 'DocumentShaderTests|PortableFillTests|ShaderEffectTests|ShaderFillTests|ShaderInstanceTests' || code=1
echo "CHECK LoomDesktop shader tests exit $code"
cd "$root"
if [ "$(uname -s)" = Darwin ]; then swift test --filter 'ShaderMachineParityTests' || code=1; echo "CHECK Metal parity tests exit $code"; fi
cd Devkit/gpui
cargo test --release --locked --features capture --lib -- shader_ shade:: pixels:: || code=1
echo "CHECK host tests exit $code"
exit $code
