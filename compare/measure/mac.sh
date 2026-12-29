#!/bin/zsh
# mac.sh <Name.app> [start]
#
# Scrolls the list of a finished Mac app for five seconds and prints what that took. With "start" it only times how
# long the app needs until its first frame.
here=${0:a:h}; app=${1:a}; out=$(mktemp); lib=$here/build/probe.dylib
if [ ! -f $lib ] || [ $here/probe.m -nt $lib ]; then
  mkdir -p $here/build
  clang -O2 -fobjc-arc -fmodules -dynamiclib $here/probe.m -framework AppKit -framework Metal -framework QuartzCore -framework IOSurface -o $lib || exit 1
fi
set -- --env PROBE_OUT=$out --env PROBE_SECONDS=${SECS:-5} --env DYLD_INSERT_LIBRARIES=$lib ${2:+--env} ${2:+PROBE_START=1}
[ -d $app/Contents/Frameworks/FlutterMacOS.framework ] && set -- "$@" --env PROBE_DIRECT=1
open -g -n "$@" $app
for i in {1..200}; do sleep 0.1; grep -q done $out && break; done
echo "${app:t:r}: $(grep -v done $out | tr '\n' ' ')"; rm -f $out
