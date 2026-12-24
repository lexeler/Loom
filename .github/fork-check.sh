set -uo pipefail
if [ "$(uname -s)" = Darwin ]; then
swift build --build-tests > build.log 2>&1 || { grep -E "error:" build.log | sort -u | head -20; exit 1; }
swift test --skip-build --filter "Preview|OverrideHistoryTests" > test.log 2>&1; code=$?
grep -E "error:|Executed" test.log | sort -u | tail -20
R=Sources/LoomCompiler/Docs/recipes
swift run loomc previews $R/chat.recipe.loom '[{"theme":"both","label":"Chat"},{"width":320,"height":500,"scale":2,"label":"Narrow"}]' "$PWD/a.png" 2>run.log > a.json || tail -5 run.log
swift run loomc previews $R/profile.recipe.loom '[{"theme":"both"},{"width":300},{"scale":0.5}]' "$PWD/b.png" 2>run.log > b.json || tail -5 run.log
python3 - <<'P'
import json
for n in 'ab':
    d=json.load(open(n+'.json')); print('SHEET',d['width'],d['height'],[v['label'] for v in d['variants']],[len(v['changes']) for v in d['variants']])
P
exit $code
fi
cd Devkit/desktop; export MSYS2_ARG_CONV_EXCL=/STACK:
library=$(cd ../gpui && cargo rustc --release --locked --lib --crate-type cdylib --features capture --message-format=json-render-diagnostics | python3 ../desktop/package-library.py loom_gpui.dll) || exit 1
library=$(cygpath -m "$library"); cp "$library/loom_gpui.dll.lib" "$library/loom_gpui.lib"
export PATH="$(cygpath -u "$library"):$PATH" LOOM_HOST_LIBRARY="$library"
swift build --build-tests -Xlinker /STACK:8388608 > build.log 2>&1 || { grep -E "error|undefined" build.log | sort -u | head -30; exit 1; }
swift test --skip-build -Xlinker /STACK:8388608 --filter "LoomDesktopTests.(PreviewSheetTests|DocumentTests|OptionsTests)" > test.log 2>&1; code=$?
grep -E "error:|Fatal|Executed" test.log | sort -u | tail -20
exit $code
