export CC=/usr/bin/clang-17
v=$1; cd importbench
for t in LoomPortableSIMD LoomSIMD LoomWireBytes LoomModelPayload LoomGLTF; do ln -sfn ../../Sources/$t Sources/$t; done
swift build -c release -j 4 2>&1 | grep -E "error|Build" | tail -20
mkdir -p dist; cp .build/release/importbench dist/$v; cd dist
for m in ../models/*.glb; do ./$v $m 3 || true; ./$v $m 3 wide || true; done
