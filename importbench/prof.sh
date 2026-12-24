cd importbench/dist; v=$1; shift
for m in ${@:-BrainStem DamagedHelmet CesiumMan DragonAttenuation}; do o=cg-$v-$m
valgrind --tool=callgrind --callgrind-out-file=$o.out --toggle-collect='*importbench*stage*' ./$v ../models/$m.glb 1 $WIDE >/dev/null 2>$o.log; callgrind_annotate $o.out | swift demangle --simplified | cut -c1-210 > $o.txt; echo "== $o"; grep "PROGRAM TOTALS" $o.txt; grep -A${N:-14} "file:function" $o.txt; done
